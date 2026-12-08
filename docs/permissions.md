# Permission policy (`module/managed-settings.json`)

Edit `module/managed-settings.json` (deny and allow rules) or
`module/ask-rules.json` (ask
rules) and rebuild. The deny rules apply everywhere, and nothing can lift them.
The ask rules are passed to Claude by the launcher, so a project can drop
individual ones; see [Per-project rules](#per-project-rules).

Claude Code's defaults apply: file reads in the project and read-only shell
commands run without asking; everything else asks. On top of that:

- **Denied** (in every mode, no prompt): privilege escalation (`sudo`, `su`,
  `doas`, `pkexec`, `run0`), disk tools (`dd`, `mkfs*`, `wipefs`, `shred`,
  `zfs`, `zpool`, `cryptsetup`), git commands that publish or lose work
  (`git push`, `git reset --hard`, `git clean`), system changes
  (`nixos-rebuild`, `nix-env`, `nix profile`, `nix-channel`, garbage collection,
  `reboot`/`poweroff`/ `shutdown`/`halt`), `--privileged`, and commands that
  touch credential files or environment dumps. Reading `.env` files is denied as
  well (`.env.example` is meant to stay readable, see [Troubleshooting](troubleshooting.md)), as is
  reading `~/.claude/.credentials.json` and the OpenCode `auth.json`. Claude's
  file tools can't edit the files that grant it permissions or network sites:
  `~/.claude/settings.json`, `settings.local.json`, `approved-settings` and
  `allowed-domains.json`. Changes Claude Code makes itself (`/model`, `/theme`,
  `/config`) still work.
- **Always asks**, even after a broad allow, unless an approved project file
  allows that exact rule (see [Per-project rules](#per-project-rules)): `exec`, `bash -c`, `sh -c`,
  `xargs`, `find -delete/-exec`, `git -c`, discarding git changes,
  rewriting git history (`git filter-repo`, `git filter-branch`; filter-repo
  expires the reflog, so its result is hard to undo), network tools (`curl`, `wget`, `ssh`, `scp`, `rsync`), `systemctl`, `docker`,
  `podman`, `home-manager`, and printing the environment. `git -C <dir>` is
  treated like plain `git`: the deny and ask rules for git are repeated with
  `git -C *` in front, since `git -C . push` doesn't start with `git push`.
  `rm` doesn't ask: the sandbox already limits it to the project and
  `/tmp/claude-$UID`.
- **Allowed**: `git clone`, and git commands that only read: `status`, `log`,
  `diff`, `show`, `blame`, `grep`, `ls-files`, `rev-parse`, `describe`,
  `ls-remote`, and the listing forms of `branch`, `tag`, `remote`, `stash`,
  `worktree` and `config` (`git branch -a`, `git tag -l`, `git config --get`,
  …), along with `init`, `add` and `commit`. Flags that run another program
  still ask: `git grep -O`, and `git clone` with `--upload-pack`, `-c`,
  `--config` or `--template`. Cloning needs the forge among the project's
  sites (`"@github"`) and works only over `https://`.
- **Allowed**: the scratchpad root (`/tmp/claude-<uid>`) is an extra working
  directory, and edits under it don't ask. Deliberately _not_ all of `/tmp`,
  so Claude can't read or write other processes' temp files.
- **Allowed**: analyzers and formatters, including the ones that rewrite files —
  `shellcheck`, `ruff check`, `ruff format`, `ty check`, `mypy`, `clang-tidy`,
  `clang-format`, `cppcheck`, `scan-build`, `cargo clippy`, `cargo fmt`,
  `rustfmt`, `selene`, `stylua`, `statix check/fix`, `deadnix`, `alejandra`,
  `biome check/lint/format/ci`, `prettier`, `tsc --noEmit`, `rubocop`, `r-lint`,
  `air format`, `taplo check/lint/fmt`, `yamllint`, `yamlfmt`, `actionlint`,
  `hadolint`, `shfmt`, `gersemi`, `typos` and `gitleaks detect --no-git`. Their
  fix and write flags (`--fix`, `--write`, `-i`, `rubocop -a`) don't ask either.
  The sandbox already limits what they can write to the project, and Git shows
  what they changed.

The new rules use the `Bash(cmd:*)` prefix form rather than the older
`Bash(cmd *)` glob, because `:*` matches both the bare command and the command
with arguments, while `(cmd *)` requires at least one character after the
space. Both styles are therefore present in `managed-settings.json`.

Precedence is deny > ask > allow, across every settings file: an ask rule
anywhere beats an allow rule anywhere. Compound commands (`a && b`) are checked
one subcommand at a time. Run `/permissions` to see the rules in effect.

## Per-project rules

A project's own `.claude/settings.json` can hold permission rules, without a
rebuild:

```json
{
  "permissions": {
    "allow": [
      "Bash(curl *)",
      "WebFetch(domain:ecosphere-documents-production-public.s3.amazonaws.com)"
    ]
  }
}
```

- **Most allow rules need approval.** A project file with any other allow rule
  is rejected as a whole until you run `claude-approve` in the project (see
  [Approving a project's settings](third-party-projects.md#approving-a-projects-settings)).
  Then restart Claude.
- **`Bash(...)` allow rules don't.** They only skip prompts for commands that
  still run in the sandbox, so an unapproved file may hold them, and adding one
  to an approved file keeps its approval. The exception is a rule that matches
  an ask rule, such as `Bash(curl *)`: it lifts that prompt only once approved,
  and adding it to an approved file cancels the approval.
- **An allow rule that matches an ask rule exactly removes that ask rule** for
  the project: `Bash(curl *)` above stops `curl` from asking there, and
  nowhere else. The startup notice lists the ask rules a project dropped.
  Because ask beats allow, a broader rule such as `Bash(*)` doesn't do this.
- **Deny rules from the policy always win.** No project file lifts them.
- **Some allow rules can't be approved,** because they reach beyond the
  project: file rules (`Read`, `Edit`, `Write`, …) with an absolute, `~`, `..`
  or missing path, `WebFetch` without a single named host, and
  `defaultMode` or `additionalDirectories`.
- **Ask and deny rules need no approval.** They only add prompts or blocks.
- **A "don't ask again" answer** is saved to the project's
  `.claude/settings.local.json` as an allow rule. For an ordinary command that
  changes nothing about approval. For one that matches an ask rule, the
  project's settings are rejected at the next start until you approve the file
  again.

Network access is separate: a site must also be in the project's
`allowedDomains` (see [Allowing sites in a project](sandbox.md#allowing-sites-in-a-project)).
WebFetch runs in Claude's own process, outside the Bash sandbox, so the
`WebFetch(domain:…)` rule alone decides whether it asks.

## Formatting on edit

`toolSets.core` ships `claude-format-hook`, a dispatcher that formats one file
according to its extension — `clang-format` for `.c`, `alejandra` for `.nix`,
`ruff format` for `.py`, and so on. It is built by Nix rather than shipped as a
`hooks/` file, so there is nothing extra to copy into `~/.claude` and
nothing to keep in sync.

**It is on `PATH` but not wired up.** Enabling it means adding a `PostToolUse`
entry next to the existing `SessionStart` one in `module/managed-settings.json`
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
a real behavior change, and automation of this kind is the sort of thing this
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
