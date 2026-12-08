# Permission policy (`module/managed-settings.json`)

Edit `module/managed-settings.json` (deny and allow rules) or
`module/ask-rules.json` (ask rules) and
rebuild. The deny rules apply everywhere, and nothing can lift them.
The ask rules are passed to Claude by the launcher, so a project can drop
individual ones; see [Per-project rules](#per-project-rules).

Claude Code's defaults apply: file reads in the project and read-only shell
commands run without asking; everything else asks. On top of that, three lists.
Precedence is deny > ask > allow, across every settings file.

## Denied

In every mode, with no prompt. Nothing can lift these.

| Kind                      | Rules                                                                                                                                                                                                                                                                       |
| ------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Privilege escalation      | `sudo`, `su`, `doas`, `pkexec`, `run0`                                                                                                                                                                                                                                      |
| Disk tools                | `dd`, `mkfs*`, `wipefs`, `shred`, `zfs`, `zpool`, `cryptsetup`                                                                                                                                                                                                              |
| Git: publish or lose work | `git push`, `git reset --hard`, `git clean`                                                                                                                                                                                                                                 |
| System changes            | `nixos-rebuild`, `nix-env`, `nix profile`, `nix-channel`, `nix-collect-garbage`, `nix store gc/delete`, `reboot`, `poweroff`, `shutdown`, `halt`                                                                                                                            |
| Containers                | any command with `--privileged`                                                                                                                                                                                                                                             |
| Credentials               | commands that name `.credentials.json`, `auth.json`, `OPENROUTER_API_KEY`, `/proc/*/environ` or OpenCode's data folder                                                                                                                                                      |
| Reading                   | `.env` and `.env.*` (not `.env.example`, see [Troubleshooting](troubleshooting.md)), `~/.claude/.credentials.json`, OpenCode's `auth.json`, `~/.ssh`, `~/.gnupg`, `~/.aws`, `~/.kube`, `~/.docker`, `~/.password-store`, browser profiles, `gh` and `sops` config, keyrings |
| Editing (file tools)      | the files that grant permissions or sites: `~/.claude/settings.json`, `settings.local.json`, `approved-settings`, `allowed-domains.json`, and the launcher's settings file                                                                                                  |
| Running                   | `claude-approve`                                                                                                                                                                                                                                                            |

Changes Claude Code makes to its own settings (`/model`, `/theme`, `/config`)
still work.

## Always asks

Even after a broad allow rule, unless an approved project file allows that
exact rule (see [Per-project rules](#per-project-rules)).

| Kind                         | Rules                                                                                                                                          |
| ---------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------- |
| Running other code           | `exec`, `bash -c`, `sh -c`, `xargs`, `find -exec`, `find -delete`                                                                              |
| Git config overrides         | `git -c`                                                                                                                                       |
| Discarding git work          | `git checkout --`, `git restore`, `git stash drop/clear`, `git branch -D`, `git worktree remove`                                               |
| Rewriting git history        | `git filter-repo`, `git filter-branch` (filter-repo expires the reflog, so its result is hard to undo)                                         |
| Git flags that run a program | `git grep -O`/`--open-files-in-pager`; `git clone` with `--upload-pack`, `-u`, `-c`, `--config` or `--template`; `git ls-remote --upload-pack` |
| Network tools                | `curl`, `wget`, `ssh`, `scp`, `rsync`                                                                                                          |
| System and containers        | `systemctl`, `home-manager`, `docker`, `podman`                                                                                                |
| Printing the environment     | `printenv`, `export -p`, `declare`                                                                                                             |

`git -C <dir>` counts as plain `git`: the git deny and ask rules are repeated
with `git -C *` in front, since `git -C . push` doesn't start with `git push`.

`rm` doesn't ask: the sandbox already limits it to the project and
`/tmp/claude-$UID`.

## Allowed

Run without asking.

| Kind                | Rules                                                                                                                                                                                                                                                           |
| ------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Git: changes        | `init`, `add`, `commit`, `clone`                                                                                                                                                                                                                                |
| Git: reading        | `status`, `log`, `diff`, `show`, `blame`, `shortlog`, `describe`, `grep`, `rev-parse`, `rev-list`, `ls-files`, `ls-tree`, `ls-remote`, `cat-file`, `merge-base`, `name-rev`, `for-each-ref`, `check-ignore`, `range-diff`, `count-objects`, `version`, `reflog` |
| Git: listing forms  | `branch` (bare, `-a`, `-r`, `-v`, `-vv`, `--list`, `--show-current`), `tag` (bare, `-l`, `--list`, `--contains`), `remote` (bare, `-v`, `get-url`, `show`), `stash list/show`, `worktree list`, `submodule status`, `config --get/--get-regexp/--list/-l`       |
| Python              | `ruff check`, `ruff format`, `ty check`, `mypy`, `pyright`                                                                                                                                                                                                      |
| C and C++           | `clang-tidy`, `clang-format`, `cppcheck`, `include-what-you-use`, `scan-build`                                                                                                                                                                                  |
| Rust                | `cargo check`, `cargo clippy`, `cargo fmt`, `cargo tree`, `rustfmt`                                                                                                                                                                                             |
| Shell               | `shellcheck`, `shfmt`                                                                                                                                                                                                                                           |
| Lua                 | `selene`, `stylua`                                                                                                                                                                                                                                              |
| Nix                 | `nix-instantiate`, `statix check/fix`, `deadnix`, `alejandra`                                                                                                                                                                                                   |
| Web                 | `biome check/lint/format/ci`, `prettier`, `tsc --noEmit`                                                                                                                                                                                                        |
| Ruby                | `rubocop`, `rbs`, `typeprof`                                                                                                                                                                                                                                    |
| R                   | `r-lint`, `air format`                                                                                                                                                                                                                                          |
| Config files and CI | `taplo check/lint/fmt`, `yamllint`, `yamlfmt`, `actionlint`, `zizmor --offline`, `hadolint`, `gersemi`                                                                                                                                                          |
| Repository checks   | `typos`, `gitleaks detect --no-git`                                                                                                                                                                                                                             |
| Editor              | `nvim --headless`                                                                                                                                                                                                                                               |
| Reading files       | anything under `/nix/store`                                                                                                                                                                                                                                     |

Notes on the allowed list:

- **Git flags that run another program still ask** (see the table above), even
  though the command is allowed.
- **Cloning needs the forge among the project's sites** (`"@github"`) and works
  only over `https://`.
- **Formatters' fix and write flags don't ask either** (`--fix`, `--write`,
  `-i`, `rubocop -a`). The sandbox limits what they can write to the project,
  and Git shows what they changed.
- **The scratchpad root** (`/tmp/claude-<uid>`) is an extra working directory,
  and edits under it don't ask. Deliberately _not_ all of `/tmp`, so Claude
  can't read or write other processes' temp files.

## How the rules match

The new rules use the `Bash(cmd:*)` prefix form rather than the older
`Bash(cmd *)` glob, because `:*` matches both the bare command and the command
with arguments, while `(cmd *)` requires at least one character after the
space. Both styles are therefore present in `managed-settings.json`.

An ask rule anywhere beats an allow rule anywhere. Compound commands (`a && b`) are checked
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
