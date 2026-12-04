# Permission policy (`managed-settings.json`)

Edit `managed-settings.json` and rebuild. `allowManagedPermissionRulesOnly`
makes this the only source of permission rules: rules in user or project
settings, `--allowedTools`, and saved "don't ask again" answers have no effect.

Claude Code's defaults apply: file reads in the project and read-only shell
commands run without asking; everything else asks. On top of that:

- **Denied** (in every mode, no prompt): privilege escalation (`sudo`, `su`,
  `doas`, `pkexec`, `run0`), disk tools (`dd`, `mkfs*`, `wipefs`, `shred`,
  `zfs`, `zpool`, `cryptsetup`), history rewriting (`git push`,
  `git reset --hard`, `git clean`, `git filter-*`), system changes
  (`nixos-rebuild`, `nix-env`, `nix profile`, `nix-channel`, garbage collection,
  `reboot`/`poweroff`/ `shutdown`/`halt`), `--privileged`, and commands that
  touch credential files or environment dumps. Reading `.env` files is denied as
  well (`.env.example` is meant to stay readable, see [Troubleshooting](troubleshooting.md)), as is
  reading `~/.claude/.credentials.json` and the OpenCode `auth.json`.
- **Always asks**, even after a broad allow: `env`, `exec`, `bash -c`, `sh -c`,
  `xargs`, `rm`, `find -delete/-exec`, `git -C/-c`, discarding git changes,
  network tools (`curl`, `wget`, `ssh`, `scp`, `rsync`), `systemctl`, `docker`,
  `podman`, `home-manager`, and printing the environment.
- **Allowed**: the scratchpad root (`/tmp/claude-<uid>`) is an extra working
  directory, and edits under it don't ask. Deliberately _not_ all of `/tmp`,
  so Claude can't read or write other processes' temp files.
- **Allowed**: read-only analyzers and check-mode formatters — `shellcheck`,
  `ruff check`, `ty check`, `mypy`, `clang-tidy`, `cppcheck`, `scan-build`,
  `cargo clippy`, `selene`, `statix check`, `deadnix`, `biome check`,
  `tsc --noEmit`, `rubocop`, `r-lint`, `taplo lint`, `yamllint`, `actionlint`,
  `hadolint`, `typos`, `gitleaks detect --no-git`, and the `--check`/`--diff`
  forms of `prettier`, `alejandra`, `rustfmt`, `stylua`, `shfmt`, `air` and
  `gersemi`. Without these, every lint run prompts.
- **Still asks**: _mutating_ formatters (`prettier --write`, `alejandra`
  without `--check`, …). The sandbox already confines writes to the working
  directory, so prompting here buys **visibility**, not containment — a
  formatter silently rewriting files you were never shown is exactly what
  starting in plan mode exists to prevent.
- Several allowed analyzers have a mutating flag reachable by appending an
  argument (`ruff check --fix`, `cargo clippy --fix`, `clang-tidy --fix`,
  `biome lint --write`, `rubocop -a`). Rather than fragmenting the allow list,
  `Bash(*--fix*)`, `Bash(*--write*)`, `Bash(rubocop -a*)` and
  `Bash(rubocop -A*)` sit in **ask**, which wins on precedence.

The new rules use the `Bash(cmd:*)` prefix form rather than the older
`Bash(cmd *)` glob, because `:*` matches both the bare command and the command
with arguments, while `(cmd *)` requires at least one character after the
space. Both styles are therefore present in `managed-settings.json`.

Precedence is deny > ask > allow. Compound commands (`a && b`) are checked one
subcommand at a time. Run `/permissions` to see the rules in effect.

## Formatting on edit

`toolSets.core` ships `claude-format-hook`, a dispatcher that formats one file
according to its extension — `clang-format` for `.c`, `alejandra` for `.nix`,
`ruff format` for `.py`, and so on. It is built by Nix rather than shipped as a
`hooks/` file, so there is nothing extra to copy into `~/.claude` and
nothing to keep in sync.

**It is on `PATH` but not wired up.** Enabling it means adding a `PostToolUse`
entry next to the existing `SessionStart` one in `managed-settings.json`
(`allowManagedHooksOnly` ignores hooks defined anywhere else), then rebuilding:

```json
"hooks": {
  "SessionStart": [ … unchanged … ],
  "PostToolUse": [
    {
      "matcher": "Edit|Write|MultiEdit|NotebookEdit",
      "hooks": [{ "type": "command", "command": "claude-format-hook", "timeout": 20 }]
    }
  ]
}
```

Why it is worth considering: hooks bypass the permission system entirely, so
formatting happens with no allow rule and no prompt, scoped to exactly the
files you already approved an edit to. That is strictly narrower than allowing
`prettier --write` globally. It always exits 0, so a formatter failure never
blocks an edit.

Why it is off by default: it formats files without showing you first, which is
a real behaviour change, and automation of this kind is the sort of thing this
repo otherwise avoids.

**The formatter is sandboxed; the hook is not.** Hooks run outside Claude's
Bash sandbox, and several formatters execute project files as code —
`prettier.config.js` and its plugins, rubocop's `require:`, gersemi
extensions — which Bash can write without a prompt. So the hook runs each
formatter through the language-server sandbox (project read-only, no network,
`$HOME` hidden; see [Language-server sandbox](language-servers.md#language-server-sandbox)), feeding the file on stdin and
taking the result from stdout. The hook itself writes the file, and only if
the formatter succeeded and the output differs. A formatter, however
configured, cannot write anything. `tests/lsp-sandbox-test.sh` checks this with
a hostile `prettier.config.js`.

Formatting from stdin needs a filename hint for config lookup and language
detection (`--stdin-filepath` and friends); the hook passes it. `rustfmt`
reading stdin doesn't know the crate's edition, so the hook takes it from the
nearest `Cargo.toml`, as `cargo fmt` would.
