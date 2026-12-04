# Claude Code on NixOS

A NixOS module that installs [Claude Code](https://code.claude.com/docs) with
language servers, formatters, linters, static analyzers and debuggers on its
`PATH`, plus a user configuration for `~/.claude` (settings, theme, and a local
LSP plugin).

Covers C, C++, CMake, Rust, Python, R, Bash, Lua, Nix, HTML/CSS, JSON,
JavaScript/TypeScript, Ruby, TOML, YAML, GitHub/GitLab CI and
Dockerfile/Containerfile.

Claude Code is configured to sign in with a Claude subscription (Pro/Max).

## Layout

| Path                    | Purpose                                                                                           |
| ----------------------- | ------------------------------------------------------------------------------------------------- |
| `default.nix`           | NixOS module `programs.claude-code`                                                               |
| `managed-settings.json` | security policy; the module installs it as `/etc/claude-code/managed-settings.json`               |
| `settings.json`         | preferences and plugins; goes to `~/.claude/settings.json`                                        |
| `themes/nightfox.json`  | goes to `~/.claude/themes/nightfox.json`                                                          |
| `marketplace/`          | goes to `~/.claude/marketplace/`: local plugin marketplace `local-plugins` with the `lsp-servers` plugin |

## 1. Install the package (NixOS)

```nix
{
  imports = [ /path/to/claude-code ];
  programs.claude-code.enable = true;
}
```

Then rebuild (`sudo nixos-rebuild switch`) and check with `claude --version`.

### Unfree license

`claude-code` is unfree. When enabled, the module adds `"claude-code"` to
`nixpkgs.config.allowUnfreePackages`. That allows this one package and nothing
else. You don't need `allowUnfree = true`. The list merges with any
`allowUnfreePackages` or `allowUnfreePredicate` you set elsewhere, so there is
no conflict.

This only works when NixOS builds `pkgs` itself. If your configuration sets
`nixpkgs.pkgs` to a nixpkgs you imported yourself, allow `claude-code` at that
import instead.

### Options

| Option                  | Default                 | Description                                                                |
| ----------------------- | ----------------------- | -------------------------------------------------------------------------- |
| `enable`                | `false`                 | Install the wrapped `claude` and allow its unfree license                  |
| `package`               | `pkgs.claude-code`      | Unwrapped Claude Code package                                              |
| `finalPackage`          | read-only               | The wrapped package                                                        |
| `installSystemWide`     | `true`                  | Add `finalPackage` to `environment.systemPackages`                         |
| `toolSets`              | see `default.nix`       | Per-ecosystem tool groups, flattened into `tools`                          |
| `disabledToolSets`      | `[]`                    | Group names to leave off `PATH` (closure control)                          |
| `tools`                 | flattened `toolSets`    | Appended to `PATH`; dev-shell tools win                                    |
| `extraTools`            | `[]`                    | More packages appended to `PATH`, after `tools`                            |
| `shell`                 | `${pkgs.zsh}/bin/zsh`   | Shell for Bash commands (`CLAUDE_CODE_SHELL`); store path                  |
| `lspCommands`           | from `plugin.json`      | Binaries the build asserts are on `PATH`, and sandboxes                    |
| `managedSettings`       | `managed-settings.json` | Security policy installed in `/etc/claude-code/`; `null` installs none     |
| `ignoreProjectSettings` | `false`                 | Never load any project's settings, skills, agents or `CLAUDE.md`           |
| `lspSandbox.enable`     | `true`                  | Run each `lspCommands` server in its own bubblewrap jail                   |
| `lspSandbox.network`    | `[]`                    | LSP commands allowed network; see the warning in "Language-server sandbox" |

`toolSets` groups tooling by ecosystem so a whole language can be dropped
without replacing the entire list. Because `listOf` merges by *concatenation*,
`toolSets.ruby = []` adds nothing rather than clearing the group — use
`disabledToolSets` instead:

```nix
programs.claude-code.disabledToolSets = [ "debug" ];  # drop gdb + lldb
```

### Tool inventory

| Group       | Contents                                                                                                                |
| ----------- | ----------------------------------------------------------------------------------------------------------------------- |
| `core`      | `claude-format-hook` (dispatcher; see "Formatting on edit")                                                             |
| `c`         | `clang`, `clang-tools` (clangd, clang-format, clang-tidy), `clang-analyzer`, `cppcheck`, `include-what-you-use`, `bear` |
| `build`     | `cmake`, `gnumake`, `ninja`, `pkg-config`                                                                               |
| `cmake`     | `neocmakelsp`, `gersemi`                                                                                                |
| `debug`     | `gdb`, `lldb`                                                                                                           |
| `rust`      | `rust-analyzer`, `rustc`, `cargo`, `rustfmt`, `clippy`                                                                  |
| `python`    | `pyright`, `ruff`, `ty`                                                                                                 |
| `r`         | `air` (format + `air language-server`), `r-languageserver`, `r-lint`                                                    |
| `bash`      | `bash-language-server`, `shellcheck`, `shfmt`                                                                           |
| `lua`       | `lua-language-server`, `stylua`, `selene`                                                                               |
| `nix`       | `nixd`, `alejandra`, `statix`, `deadnix`                                                                                |
| `web`       | `vscode-langservers-extracted`, `typescript-language-server`, `typescript`, `nodejs`, `biome`, `prettier`               |
| `ruby`      | `ruby` (bundle, rake, rdbg, rbs), `ruby-lsp`, `rubocop`                                                                 |
| `yaml`      | `yaml-language-server`, `yamllint`, `yamlfmt`                                                                           |
| `toml`      | `taplo`                                                                                                                 |
| `ci`        | `actionlint`, `zizmor`                                                                                                  |
| `container` | `hadolint`, `dockerfile-language-server` (binary: `docker-langserver`)                                                  |
| `repo`      | `typos`, `gitleaks`                                                                                                     |
| `utils`     | `poppler-utils` (Claude needs it to show PDF pages), `ast-grep`, `sqlite`, `yq-go`, `valgrind`                          |

Deliberate omissions, each for a reason:

- **No global `eslint`, `stylelint` or `pytest`.** These need the project's own
  config and plugins. A global copy does not fail cleanly — it emits *wrong*
  diagnostics, which is worse than `command not found`, because Claude acts on
  them. `nodejs` and `ruby` are shipped instead so `npx eslint` and
  `bundle exec rubocop` resolve the project's own versions.
- **No Python package additions.** The system `python3` is already a
  `withPackages` env with `pytest`, `mypy` and `debugpy` importable, and it sits
  earlier on `PATH` than anything this module appends. Add Python tools there,
  one env per machine.
- **No private R environment.** The system `rWrapper` already carries
  `languageserver`, `lintr` and `styler`.
- **No `gh`/`glab`.** Bash has no network (see Sandboxing) and
  `allowUnsandboxedCommands: false` removes the escape hatch. CI coverage here
  means *file analysis*: `actionlint`, `zizmor --offline`, `yamllint`, and the
  YAML language server's schema validation.

To install it for one user only:

```nix
{ config, ... }: {
  programs.claude-code = { enable = true; installSystemWide = false; };
  users.users.alice.packages = [ config.programs.claude-code.finalPackage ];
}
```

### What the wrapper does

- Prefixes `PATH` with sandboxed wrappers for every `lspCommands` server (see
  "Language-server sandbox"), unless `lspSandbox.enable = false`.
- Sets `CLAUDE_CODE_SHELL` to `shell` (only if unset) and appends
  `/nix/var/nix/profiles/system/sw/bin` to `PATH`, because
  `/run/current-system` is invisible inside the Bash sandbox. See "Sandboxing".
- Appends `tools ++ extraTools` to `PATH` with `--suffix`, so tools from a
  project's dev shell (`nix develop`, direnv) win over the bundled ones. Note
  this also means anything earlier on `PATH` wins — including
  `~/.npm/bin`, `~/.cargo/bin` and `~/.local/share/gem/*/bin`, which sit far
  ahead of the appended tools. See Troubleshooting.
- Sets `RUST_SRC_PATH` (only if unset) so rust-analyzer finds the std sources.
- Redirects `XDG_CACHE_HOME`, `npm_config_cache` and `GEM_SPEC_CACHE` to
  `/tmp/claude-$UID/cache`. That path is both readable and writable inside the
  Bash sandbox, so tools that insist on a writable cache work without widening
  the sandbox policy. The directory is created mode 700, and `claude` refuses
  to start if `/tmp/claude-$UID` or the cache belongs to another user (`/tmp`
  is world-writable, so another account could pre-create it).
  `CARGO_HOME` is deliberately *not* redirected: the global
  cargo cache is useful precisely because it is already populated, and the
  sandbox blocks all network egress, so a fresh cache could never fill.
- Asserts at build time that every `command` named by an enabled LSP plugin
  resolves on the wrapped `PATH`, failing the rebuild with
  `LSP commands not on PATH: …` otherwise. This catches package-attribute vs
  installed-binary mismatches — `dockerfile-language-server` installs
  `docker-langserver`, for instance. `lspCommands` is derived by `importJSON`
  from `marketplace/.../plugin.json`, so adding a server there extends
  the check automatically; the two halves of this repo are coupled by design.
- Auto-update is already disabled by the nixpkgs package
  (`DISABLE_AUTOUPDATER=1`). Update Claude Code by updating nixpkgs.
- `bubblewrap` is *not* in `tools`: nixpkgs' `claude-code` already adds it with
  `--prefix`, along with `ripgrep`, `procps` and `socat`, and `--prefix` beats
  this module's `--suffix`.

## 2. Deploy the user configuration

**Rebuild first.** The permission rules are in the managed policy that
`nixos-rebuild` installs, not in `settings.json`. `settings.json` repeats only the
`sandbox` block, so that booting an older NixOS generation without the policy
file doesn't leave Claude unsandboxed. Keep the two blocks in step.

```sh
mkdir -p ~/.claude/themes
cp claude-code/settings.json ~/.claude/
cp claude-code/themes/nightfox.json ~/.claude/themes/
cp -r claude-code/marketplace ~/.claude/marketplace
```

These files are copied, not symlinked from the Nix store, because Claude Code
writes to `~/.claude/settings.json` itself (`/model`, `/config`, "don't ask
again" permission answers, plugin installs). Treat the copy in this repo as the
reference and `diff` it against `~/.claude/settings.json` to sync changes back.

If your home directory isn't `/home/alice`, edit
`extraKnownMarketplaces.local-plugins.source.path` in `settings.json`.

## 3. First run

1. Run `claude` and sign in with your Claude subscription account.
   `forceLoginMethod: "claudeai"` hides the Console/API-key login. Check the
   account with `/status`.
2. Install the LSP plugins. `enabledPlugins` in `settings.json` only declares
   them:

   ```sh
   claude plugin install clangd-lsp@claude-plugins-official
   claude plugin install pyright-lsp@claude-plugins-official
   claude plugin install rust-analyzer-lsp@claude-plugins-official
   claude plugin install lua-lsp@claude-plugins-official
   claude plugin install typescript-lsp@claude-plugins-official
   claude plugin install ruby-lsp@claude-plugins-official
   claude plugin install lsp-servers@local-plugins
   ```

   If `claude-plugins-official` is reported missing, run
   `claude plugin marketplace add anthropics/claude-plugins-official` first.

3. Start a new session and open `/plugin` and check the **Errors** tab. It
   should be empty.

## Everyday use

- **Sessions start in plan mode** (`permissions.defaultMode: "plan"`). Claude
  reads and explores but doesn't edit. It writes its plan to `.plans/` in the
  project (`plansDirectory`) and asks for approval. When you approve, you choose
  whether edits are auto-accepted or reviewed one by one. `Shift+Tab` cycles
  permission modes at any time. To start in normal mode instead:
  `claude --permission-mode default`. Since 2.1.283, Claude Code's built-in
  default is auto mode, and it asks once whether to change your default to auto.
  Decline to keep starting in plan mode.
- **Exploration** is handled by Claude Code's built-in subagents (Explore,
  Plan). There are no custom agents.
- Useful commands: `/model`, `/effort`, `/context`, `/compact`, `/permissions`,
  `/plugin`, `/theme`, `/config`, `/doctor`. You can also run `claude doctor`
  from the shell.
- Add `.plans/` to your global gitignore if you don't want plans committed.

## Permission policy (`managed-settings.json`)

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
  well (`.env.example` is meant to stay readable, see Troubleshooting), as is
  reading `~/.claude/.credentials.json` and the OpenCode `auth.json`.
- **Always asks**, even after a broad allow: `env`, `exec`, `bash -c`, `sh -c`,
  `xargs`, `rm`, `find -delete/-exec`, `git -C/-c`, discarding git changes,
  network tools (`curl`, `wget`, `ssh`, `scp`, `rsync`), `systemctl`, `docker`,
  `podman`, `home-manager`, and printing the environment.
- **Allowed**: the scratchpad root (`/tmp/claude-<uid>`) is an extra working
  directory, and edits under it don't ask. Deliberately *not* all of `/tmp`,
  so Claude can't read or write other processes' temp files.
- **Allowed**: read-only analyzers and check-mode formatters — `shellcheck`,
  `ruff check`, `ty check`, `mypy`, `clang-tidy`, `cppcheck`, `scan-build`,
  `cargo clippy`, `selene`, `statix check`, `deadnix`, `biome check`,
  `tsc --noEmit`, `rubocop`, `r-lint`, `taplo lint`, `yamllint`, `actionlint`,
  `hadolint`, `typos`, `gitleaks detect --no-git`, and the `--check`/`--diff`
  forms of `prettier`, `alejandra`, `rustfmt`, `stylua`, `shfmt`, `air` and
  `gersemi`. Without these, every lint run prompts.
- **Still asks**: *mutating* formatters (`prettier --write`, `alejandra`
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
space. Both styles are therefore present in `settings.json`.

Precedence is deny > ask > allow. Compound commands (`a && b`) are checked one
subcommand at a time. Run `/permissions` to see the rules in effect.

### Formatting on edit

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
`$HOME` hidden; see "Language-server sandbox"), feeding the file on stdin and
taking the result from stdout. The hook itself writes the file, and only if
the formatter succeeded and the output differs. A formatter, however
configured, cannot write anything. `tests/lsp-sandbox-test.sh` checks this with
a hostile `prettier.config.js`.

Formatting from stdin needs a filename hint for config lookup and language
detection (`--stdin-filepath` and friends); the hook passes it. `rustfmt`
reading stdin doesn't know the crate's edition, so the hook takes it from the
nearest `Cargo.toml`, as `cargo fmt` would.

### Sandboxing

The `sandbox` block described here is in `managed-settings.json`.

**Claude Code sandboxes only Bash.** Language servers are spawned outside its
bubblewrap sandbox; this module gives each one a sandbox of its own instead —
see "Language-server sandbox" below. Hooks are not sandboxed by either.
Everything in this section concerns Bash-invoked tools only.

Bash runs inside a bubblewrap sandbox. Note that the sandbox treats reads and
writes asymmetrically by default:

- **Writes** are default-deny with an allowlist: the working directory and
  the scratchpad root. This is on by default.
- **Reads** are default-*allow* with only a small denylist, built from the
  `Read(...)` deny rules above. `sandbox.enabled` alone does **not** confine
  reads to the project — a read-only command like `cat /etc/os-release`
  succeeds, because "read-only shell commands run without asking" is scoped
  to the *command*, not the path.

`sandbox.filesystem` inverts the read default: `denyRead: ["/"]` blocks the
whole filesystem, and `allowRead` re-opens only what's load-bearing —
`.` (the working directory), `//nix/store` (every binary and library you
execute lives there), `//nix/var/nix/profiles`, `//tmp/claude-*` (the
scratchpad root), `~/.gitconfig` and `~/.config/git`, and `//bin` plus
`//usr/bin`.

Claude Code adds `~/.claude` to the readable set on its own. That would expose
every other project's transcripts, prompt history, paste cache and backups, so
`denyRead` also lists `~/.claude/projects`, `history.jsonl`, `paste-cache`,
`backups`, `ssh`, `sessions` and `telemetry`. `shell-snapshots` and
`session-env` must stay readable: Bash sources them on startup.

The wrapper also write-protects the current project's `.git/hooks`,
`.git/config`, `config.worktree`, any in-tree `core.hooksPath` and `.envrc`.
All of these run code *outside* the sandbox later — a hook or
`core.fsmonitor` on your next `git` command, `.envrc` on `cd` (direnv's
`allow` check limits that one). `git add`/`commit` are unaffected; they only
write objects and the index.

This can't live in `settings.json`. Tested on 2.1.331, `sandbox.filesystem.denyWrite`
honours only exact absolute (`//…`) or `~/` paths: relative paths (`./.envrc`,
`.envrc`) and globs (`*`, `**`) are silently ignored. It also only protects
paths that already exist, since the sandbox enforces it by mounting the path
read-only. So `claude-sandbox-guard` computes the exact paths from `$PWD` at
launch and passes them with `--settings`. It creates an empty `.git/hooks` if
a clone lacks one, so there is something to protect. A missing `.envrc`
stays unprotected. Paths are fixed at launch: a repo Claude creates or `cd`s
into mid-session is not covered.

When launched inside a git repo, Claude Code also mounts much of `.git`
read-only itself (`hooks`, `config`, `info`, `worktrees`, …; see
`/proc/self/mountinfo` from Bash), so for a plain repo the guard overlaps it.
The guard is what covers `.envrc` (verified: Claude Code's built-in rules leave
it writable) and an in-tree `core.hooksPath`.

Shared hooks (`core.hooksPath` pointing at one hooks repo used by many):

- **Absolute path outside the project** — nothing to do. Bash can only write
  the project and the scratchpad, and the config naming the path
  (`.git/config`, `~/.gitconfig`) is not writable either.
- **Claude launched inside the shared hooks repo** — the whole repo is
  read-only to Bash, deliberately: hooks there run unsandboxed in every repo
  that uses them. Edits still work through the Edit tool, which asks.
- **In-tree symlink to the shared repo** (`.githooks -> ~/hooks`) — cannot be
  protected: the link sits in a writable directory, so Bash could replace it
  with a real directory. `claude` prints a warning at launch; set
  `core.hooksPath` to the absolute target instead.
- **In-tree path that doesn't exist yet** — created empty at launch so it can
  be protected, like `.git/hooks`.

The Nix daemon socket is deliberately not granted. On Linux the sandbox blocks
Unix-socket creation outright, so `sandbox.network.allowUnixSockets` has no
effect, and if it did, the daemon would be an escape: builds can reach the
network and write the store. `nix-instantiate --eval` works; `nix-build` and
`nix-shell` belong outside Claude.

**`/run/current-system` cannot be used inside the sandbox.** NixOS's `PATH`
finds coreutils through `/run/current-system/sw/bin`, but neither grant works:
`//run/current-system/sw` goes *through* a symlink, so bubblewrap fails every
Bash command with `Can't mount on symlink destination`; and
`//run/current-system` is accepted but leaves the path absent. Two things
replace it:

- The wrapper in `default.nix` sets `CLAUDE_CODE_SHELL` to a store path
  (option `programs.claude-code.shell`, default `${pkgs.zsh}/bin/zsh`).
  Claude otherwise runs Bash commands in `$SHELL`,
  `/run/current-system/sw/bin/zsh`, and every command fails with
  `execvp … No such file or directory`. An `env` entry in `settings.json` also
  works but only takes effect after a restart; the wrapper is set before Claude
  starts.
- The wrapper in `default.nix` appends
  `/nix/var/nix/profiles/system/sw/bin` to `PATH`. It's the same store path as
  `/run/current-system/sw/bin`, reached through `//nix/var/nix/profiles`.

`//bin` and `//usr/bin` are needed and nearly free. On NixOS both are symlinks into
`/nix/store`, which `allowRead` already grants in full, so they add no newly
reachable content — they make the existing grant *usable* by glibc's
`system()`/`popen()` and by `#!/usr/bin/env` shebangs. Without them R is
broken: `utils` loads via
`system(paste(which, shQuote(names[i])), intern = TRUE)`, so
`requireNamespace("lintr")` returns `FALSE` even though the package is
installed. `make`, `bear`, `scan-build` and `gdb`'s `run` (which defaults to
`startup-with-shell on`) fail for the same reason.

There is still no carve-out for `/etc` — verified empty inside the sandbox, and
since all network egress is blocked, the usual TLS-certificate and DNS
carve-outs would protect capabilities that cannot be exercised anyway.

**`/proc` is a different story than this file previously claimed.** bubblewrap
mounts a fresh procfs into the namespace regardless of `sandbox.filesystem`, so
`/proc` is fully populated and `ptrace` works — `strace -c -f true` returns a
complete syscall summary. That is why `gdb` and `lldb` are shipped: they can
debug programs they spawn inside the sandbox. Two practical notes:
`coredumpctl` is useless because `/var/lib/systemd/coredump` is invisible, so
use `ulimit -c unlimited` and let the core land in the working directory; and
the `Bash(*/proc/*/environ*)` deny rule still applies to command strings, so
environment dumps remain blocked.

**Mind the leading slashes.** `sandbox.filesystem` paths follow the same
convention as permission rules: `//path` is absolute, while a single
`/path` resolves *relative to the settings file's directory* — so in
`~/.claude/settings.json`, `/nix/store` would mean
`~/.claude/nix/store`. Getting this wrong fails silently: the policy loads,
grants nothing useful, and leaves reads wide open. The docs conflict on how bare `.`
resolves (working directory at runtime vs. the settings file's directory),
but the configuration above is verified to behave correctly: the working
directory is readable and sibling projects are not, so one global config
does follow you into any project. There is no documented token for "project
root" in user-level settings.

Verify after any change here — the policy is computed at session start, so
it needs a restart, and a silent failure looks exactly like success:

```sh
cat /etc/os-release   # expect: No such file or directory
cat README.md         # expect: works (project readable)
ls /nix/store         # expect: works (toolchain intact)
command -v cat        # expect: /nix/var/nix/profiles/system/sw/bin/cat
ls ~/.claude/projects # expect: No such file or directory
touch .git/config     # in a git repo; expect: Read-only file system
/bin/sh -c 'echo ok'  # expect: ok   (proves //bin/sh landed)
ls /proc/self         # expect: works
Rscript --vanilla -e 'cat(requireNamespace("lintr", quietly=TRUE), "\n")'
                      # expect: TRUE (FALSE means //bin/sh is missing)
```

That last line is the single best signal: it returns `FALSE` without `//bin/sh`
and `TRUE` with it.

### What a repository can configure

A repository can ship its own `.claude/` settings, hooks, skills, agents,
plugins and MCP servers. Two layers limit them:

1. **The managed policy** outranks every other settings file and belongs to root.
   It blocks hooks, permission rules and skill `allowed-tools` from anywhere
   else, plugins from unknown marketplaces, and every MCP server that runs a
   local command. Only MCP servers on Anthropic's domains are allowed; add your
   own to `allowedMcpServers`.
2. **A check before launch** (`project-sources.sh`) covers what the policy
   can't override. `apiKeyHelper` and similar settings run commands outside the
   sandbox, `env` can set `PATH` or `BASH_ENV`, and `sandbox` lists merge. If a
   project sets anything except a few harmless keys, Claude starts with
   `--setting-sources user`: none of the project's settings, skills, commands,
   agents or `CLAUDE.md` load, and the session opens with a warning. To load a
   project you have reviewed anyway:
   `claude --setting-sources user,project,local`.

**This is separate from trusting a folder.** Claude Code's trust dialog asks once
per folder whether to open the project at all, and remembers the answer. The two
layers above apply to trusted folders too. `--setting-sources` lifts only the
second layer, for that one session; the managed policy always applies. To make a
project's permission rule or hook take effect, add it to
`managed-settings.json` and rebuild.

**Claude's file tools** (Read, Edit, Write) run outside the sandbox, so the policy
confines them separately: they can't read or write outside the project, in any
mode, and no allow rule lifts that. `/nix/store` is readable. To open another
folder for one session, use `/add-dir <path>`, which also allows writing there.

**Third-party code: what no sandbox here covers.**

- Anything you run yourself: `npm install`, `make`, `cargo build`, `direnv allow`,
  or opening the project in an editor with its own language servers.
- Projects unpacked from an archive that includes a `.git` folder. Its config can
  run commands whenever anything calls git. Use `git clone`, which never copies it.

Other projects load normally. The check runs only at launch, so settings that
change during a session (`git pull` elsewhere, `/cd`) are not checked again.

`tests/policy-test.sh` starts Claude in hostile repositories and checks that
nothing escapes. Run it in a normal terminal after changing the policy or
updating Claude Code. It can't cover `statusLine`, which only runs interactively.

### What cannot work in the sandbox

Writes are confined to the working directory and the scratchpad, and there is
no network at all, so these fail by design — don't retry them.

"No network" is `sandbox.network.strictAllowlist: true` with an empty
`allowedDomains`. Without `strictAllowlist`, a Bash command reaching an
unlisted host makes Claude Code *ask* you, per host; with it, the request is
refused outright — stricter and one prompt fewer. It is only honoured from
user, managed or `--settings` settings, and while it is on, `allowedDomains`
entries from a repo's `.claude/settings.json` are ignored, so a cloned project
can't open the network either. In-process tools (WebFetch, WebSearch) are not
affected. The failures look like this:

`npm install`/`ci`, `yarn`, `pnpm install`, `bundle install`, `gem install`,
`cargo fetch`/`add`/`install`/`update`, `pip install`, `uv sync`, every
`gh`/`glab` subcommand, `trivy` (vulnerability DB download),
`semgrep --config auto` (rule registry), `zizmor` without `--offline`, and
`claude plugin install` from a remote marketplace. Run those outside the
sandbox.

#### Allowing package downloads later

Network access is off on purpose. If running installs yourself becomes a
nuisance, allow only the package sites you need:

1. Add them to `sandbox.network.allowedDomains` in `managed-settings.json`, and
   to the same list in `settings.json` to keep the two in step:

   ```json
   "allowedDomains": ["registry.npmjs.org"]
   ```

   | Language | Sites                                 |
   | -------- | ------------------------------------- |
   | npm      | `registry.npmjs.org`                  |
   | Python   | `pypi.org`, `files.pythonhosted.org`  |
   | Rust     | `index.crates.io`, `static.crates.io` |
   | Ruby     | `rubygems.org`, `index.rubygems.org`  |
   | Go       | `proxy.golang.org`, `sum.golang.org`  |

   Leave `strictAllowlist` on, so every other site stays blocked.

2. Run `nixos-rebuild switch`, copy `settings.json` to `~/.claude/`, and restart
   Claude.
3. Ask Claude to install a small package to check it. This setup hasn't been
   tested with any site allowed.

Install into the project (`node_modules`, `.venv`). Bash's home folder is
temporary, so anything saved in `~/.cargo`, `~/go` or similar is gone by the next
command; for those, use `cargo vendor` or `go mod vendor`.

The tradeoff: every project's Bash commands can then reach those sites, and
malicious code could use one to send project contents out. Avoid general-purpose
sites such as `github.com`, where that is easier. To undo it, empty both lists,
then repeat step 2.

#### Not bugs

Two behaviours that look like bugs but aren't:

- **Blocked paths report `No such file or directory`, not a permission
  error.** Unlisted paths simply aren't mounted into the namespace, so they
  appear absent. `ls` of a parent directory still succeeds but shows only
  the mount points leading to the working directory — `~` lists a handful of
  entries and `~/Projects` shows only the current project, with sibling
  projects invisible rather than merely unreadable.
- **Dotfiles appear in the working directory that aren't on disk.**
  `ls -A` may list `.bashrc`, `.zshrc`, `.gitconfig`, `.mcp.json`,
  `.vscode`, `.idea` and similar. These are zero-byte, unreadable
  placeholders the sandbox binds over names that could leak config or
  secrets. They are not real files — the `Read` tool, which runs in-process
  and bypasses the sandbox, correctly reports them as nonexistent. The
  practical consequence: if this repo ever gains a real `.mcp.json` or
  `.vscode/`, Bash won't be able to read it, though `Read` will.

Globs are supported, which is why the scratchpad grant is `//tmp/claude-*`
rather than a hardcoded uid — the real root is uid-suffixed
(`/tmp/claude-1000`). Beneath it each session gets its own directory:
`/tmp/claude-<uid>/<sanitized-project-path>/<session-id>/scratchpad`, so
concurrent sessions are already project- and session-isolated. The grant
has to sit at the root because session ids are generated per run, so
sessions *can* read each other's scratchpads; nothing outside that root is
readable. Note `/tmp` here is on-disk and swept by `systemd-tmpfiles` on
the default ~10-day schedule, not a tmpfs — scratchpad contents outlive a
reboot.

`allowUnsandboxedCommands: false` disables the per-call
`dangerouslyDisableSandbox` escape hatch. `failIfUnavailable: true` makes
Claude Code fail loudly rather than silently running unsandboxed if `bwrap`
can't start (e.g. unprivileged user namespaces disabled — check
`sysctl kernel.unprivileged_userns_clone`).

Because the sandbox policy is computed at session start, changes here need a
restart. If a tool breaks after a change, add the narrowest `allowRead` path
that fixes it rather than widening to a parent directory.

## Code intelligence (LSP)

After each edit, Claude gets diagnostics from the language server, and it can
use the `LSP` tool for definitions and references.

| Languages                                                              | Plugin                                      | Server binary (from `tools`)                                                                                                                                      |
| ---------------------------------------------------------------------- | ------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| C/C++                                                                  | `clangd-lsp@claude-plugins-official`        | `clangd`                                                                                                                                                          |
| Python                                                                 | `pyright-lsp@claude-plugins-official`       | `pyright-langserver`                                                                                                                                              |
| Rust                                                                   | `rust-analyzer-lsp@claude-plugins-official` | `rust-analyzer`                                                                                                                                                   |
| Lua                                                                    | `lua-lsp@claude-plugins-official`           | `lua-language-server`                                                                                                                                             |
| JavaScript/TypeScript                                                  | `typescript-lsp@claude-plugins-official`    | `typescript-language-server`                                                                                                                                      |
| Ruby (`.rb`, `.rake`, `.erb`, `.ru`)                                   | `ruby-lsp@claude-plugins-official`          | `ruby-lsp`                                                                                                                                                        |
| Bash, Nix, YAML, CMake, TOML, HTML, CSS/SCSS/Less, JSON, R, Dockerfile | `lsp-servers@local-plugins`                        | `bash-language-server`, `nixd`, `yaml-language-server`, `neocmakelsp`, `taplo`, `vscode-{html,css,json}-language-server`, `r-languageserver`, `docker-langserver` |

**One server per extension.** `extensionToLanguage` is how a server claims a
file type, and two servers claiming the same extension risks duplicate or
conflicting diagnostics. That rule is why several otherwise appealing entries
are absent: `vscode-eslint-language-server` would collide with `typescript-lsp`
on `.ts`/`.js`, `ruff server` with `pyright-lsp` on `.py`, and
`biome lsp-proxy` with the JSON server on `.json`. All three remain available
as CLI tools. If you verify that Claude Code tolerates multiple servers per
extension, `ruff server` is the first one worth adding back.

Linters that arrive as *automatic diagnostics* do so through a server's native
integration rather than their own entry: `bash-language-server` shells out to
`shellcheck`, `ruby-lsp` integrates `rubocop`, `rust-analyzer` can run `clippy`
(set `rust-analyzer.check.command`), `r-languageserver` uses `lintr`, and
`clangd` runs `clang-tidy` when passed `--clang-tidy`. The rest — `yamllint`,
`actionlint`, `selene`, `cppcheck`, `statix`, `deadnix` — are CLI-only, because
the plugin schema cannot pass a server the `initializationOptions` that a
generic linter bridge such as `diagnostic-languageserver` needs.

**Dockerfile support is provisional.** `extensionToLanguage` keys are
*extensions*, and real Dockerfiles are named `Dockerfile` or `Containerfile` —
no extension at all. Whether Claude Code falls back to basename matching is
unverified. If `/plugin` → Errors is clean but editing a `Dockerfile` never
produces diagnostics, delete the `docker` entry and drop
`dockerfile-language-server` from `toolSets.container`; `hadolint` via Bash is
the reliable path.

Check that it works: after Claude edits a file, the transcript shows
`Found N new diagnostic issues …` (press `Ctrl+O` to expand). If nothing shows
up, look in `/plugin` → **Errors** for `Executable not found in $PATH`.

If the "LSP plugin recommendation" dialog appears, choose **Disable all LSP
recommendations**. The servers are managed here.

### Language-server sandbox

Claude Code starts language servers outside its Bash sandbox, with your full
user rights and network — and several of them execute project code:
rust-analyzer runs `build.rs` and proc macros, ruby-lsp evaluates the
`Gemfile`, tsserver loads project plugins, pyright runs the project venv's
python (`.pth` files). Bash can write all of those files without a prompt, so
an unsandboxed server turns any sandboxed write into code running unsandboxed.

So every command in `lspCommands` is replaced on Claude's `PATH` by a wrapper
of the same name (`--prefix`, so it wins over any other copy) that starts the
real server through `lsp-sandbox.sh`. Each server gets:

- **No network.** The JSON and YAML servers fetch whatever address a file names
  as its schema, so with network access a file Claude was tricked into writing
  could send data out. The cost is no schema checks from SchemaStore.
- **The project read-only**: the nearest folder with a `.git`, or the working directory.
  Never `$HOME` or anything above it — a server started from `~` sees no
  project at all.
- **`$HOME` hidden**, apart from a private, persistent cache at
  `~/.cache/claude-lsp/<server>` (also its `XDG_CACHE_HOME`). The Nix store,
  system profile and a few `/etc` files (passwd, hosts, certs, …) are
  read-only.
- **No sockets or secrets in the environment**: anything named like a token,
  key, password, proxy, `SSH_*`, `DBUS_*`, display or `CLAUDE_CODE_*` is
  removed. Its own PID, IPC and network namespaces.

Per-server adjustments, each needed to keep the server working:

| Server             | Adjustment                                                                                                                                                                    |
| ------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| rust-analyzer      | Private `CARGO_HOME` in its cache; `~/.cargo/registry`, `git` and `config.toml` read-only; `CARGO_TARGET_DIR` in the cache; `CARGO_NET_OFFLINE`.                              |
| ruby-lsp           | `<project>/.ruby-lsp` writable (its composed bundle); `GEM_PATH` exported so `bundle check` finds ruby-lsp itself instead of reaching for rubygems.org; `GEM_HOME` read-only. |
| clangd             | `<project>/.cache/clangd` writable if it exists (background index); `~/.config/clangd` read-only.                                                                             |
| pyright            | `~/.local/lib/python3*` read-only (user site-packages).                                                                                                                       |
| R                  | `R_LIBS_USER` read-only.                                                                                                                                                      |
| taplo, neocmakelsp | Sandboxed only in LSP mode (`taplo lsp`, `neocmakelsp stdio`), so `taplo fmt` etc. still write files.                                                                         |

What you give up, all of it by design:

- **Rust**: `Cargo.lock` must exist and be current, and crates must already be
  in `~/.cargo/registry` — rust-analyzer can neither write the lockfile nor
  download. Run `cargo build` (or `cargo fetch`) outside Claude once. It also
  builds into its own target directory, so the first check compiles
  dependencies again.
- **Ruby**: a project's gems must already be installed (`bundle install`
  outside Claude); ruby-lsp can't fetch missing ones.
- **TypeScript**: automatic type acquisition (downloading `@types/*` from npm)
  is off; types in `node_modules` work as usual.
- **clangd** keeps its index in memory unless `.cache/clangd` already exists.

Inside Claude's own Bash sandbox (e.g. `clangd --version` as a Bash command)
the wrappers run the binary directly: user namespaces are disabled there, so
bubblewrap can't nest, and that sandbox is the stricter one. They detect this
by `SANDBOX_RUNTIME` being set *and* `max_user_namespaces` being 0, so a
missing variable can't switch the sandbox off elsewhere. Likewise a server
that re-runs itself by name from inside its sandbox (ruby-lsp does, via
`bundle exec ruby-lsp`) runs directly instead of nesting a second sandbox —
only when the `CLAUDE_LSP_SANDBOX` marker is set *and* PID 1 is bubblewrap.
Outside Claude the wrappers fail closed: if bubblewrap can't start, neither
does the server.

**Verify after a rebuild**, in a normal terminal (not from inside Claude, whose
Bash is already sandboxed):

```sh
~/Projects/claude-code/tests/lsp-sandbox-test.sh
```

It probes the sandbox (project read-only, `~/.ssh` and Claude's credentials
invisible, no network, tokens stripped, own PID namespace, the per-server
writable spots) and then starts every server on a sample file through its
real sandbox. It needs no restart of Claude: it uses the wrappers of the
`claude` currently on `PATH`.

### Adding a language server

1. Add the server's package to the matching `programs.claude-code.toolSets`
   group (or `extraTools`) and rebuild.
2. Add an entry under `lspServers` in
   `marketplace/plugins/lsp-servers/.claude-plugin/plugin.json`, using
   the fields `command`, `args`, `extensionToLanguage`. Unknown keys make the
   plugin fail to load. Check that no existing server already claims the
   extensions you are adding.
3. Copy the file to `~/.claude/marketplace/plugins/lsp-servers/.claude-plugin/`,
   run `claude plugin validate ~/.claude/marketplace`, and start a new session.

Step 1 is self-checking: `lspCommands` is derived by `importJSON` from this
`plugin.json`, and the build fails if the named `command` is not on the wrapped
`PATH`. So a typo'd binary name surfaces at `nixos-rebuild` time rather than in
`/plugin` → Errors. The exception is an *official* plugin — its `command` lives
outside this repo, so add it to `lspCommands` by hand. That list is also what
gets sandboxed: a server whose command is missing from it runs unsandboxed.

## Theme

`theme: "custom:nightfox"` loads `~/.claude/themes/nightfox.json`, a port of the
Nightfox palette. Use `/theme` to switch or edit it.

## Not carried over from OpenCode

Claude Code's own workflow replaces these: custom plan/build/researcher agents,
`/implement` and `/verify`, the model catalog and roles, context profiles, and
OpenRouter/ZDR settings.

The `check.sh` LSP smoke test was not dropped so much as moved: the same
check now runs inside the Nix build (see "What the wrapper does"), where it
cannot be forgotten and needs no file to deploy.

## Troubleshooting

- **`claude-code` has an unfree license … refusing to evaluate**: your system
  sets `nixpkgs.pkgs` itself, so the module's `allowUnfreePackages` isn't used.
  See "Unfree license" above.
- **`Read(!*.env.example)` reported as an invalid rule**: delete that line from
  `~/.claude/settings.json` (and from the copy in this repo). `.env.example` is
  then unreadable, like other `.env.*` files.
- **A language server doesn't start**: run `tests/lsp-sandbox-test.sh` in a
  normal terminal; its output names the failing server and shows its stderr.
  `/plugin` → Errors shows the same from inside Claude. To tell a sandbox
  problem from a server problem, set `lspSandbox.enable = false`, rebuild, and
  compare. The sandboxed wrappers are prefixed to `PATH`, so a dev shell no
  longer shadows the bundled servers.
- **A language server is missing project context** (unresolved imports, no
  crate metadata): check the "What you give up" list under "Language-server
  sandbox" — lockfile missing, gems or crates not installed.
- **`nixos-rebuild` fails with `LSP commands not on PATH: …`**: a `command` in
  `plugin.json` names a binary no package in `tools` installs. Usually the
  package attribute and the binary differ — `dockerfile-language-server`
  installs `docker-langserver`, for one. Check with
  `ls $(nix-build '<nixpkgs>' -A <attr> --no-out-link)/bin`.
- **The wrong version of a tool runs**: `tools` is appended with `--suffix`, so
  anything earlier on `PATH` wins — and your login `PATH` puts `~/.npm/bin`,
  `~/.cargo/bin` and `~/.local/share/gem/*/bin` far ahead of it. A
  `gem install --user`'d `rubocop` or an `npm -g` tool will shadow the Nix one.
  `!command -v <tool>` tells you which; anything outside `/nix/store` is being
  shadowed, not mispackaged.
- **Every Bash command fails with `bwrap: Can't mount on symlink destination
  /nix/store/…`**: an `allowRead` entry goes *through* a symlink, typically
  `//run/current-system/sw`. Remove it (see "Sandboxing"), copy the settings
  into `~/.claude`, and restart Claude.
- **Bash fails with `execvp /run/current-system/sw/bin/zsh: No such file or
  directory`**: the running `claude` predates the wrapper's `CLAUDE_CODE_SHELL`.
  Rebuild and restart.
- **Bash runs but `ls`, `cat` or `head` are `command not found`**: the running
  `claude` predates the wrapper's `/nix/var/nix/profiles/system/sw/bin` `PATH`
  entry. Rebuild and restart.
- **R: `.onLoad failed in loadNamespace() for 'utils'`**: `//bin/sh` is missing
  from `sandbox.filesystem.allowRead`. R's `utils` loads via `system()`. The
  language server is unaffected: its own sandbox provides `/bin/sh`.
- **`cargo clippy` fails on a project with dependencies**: the sandbox blocks
  network egress and confines writes to the working directory, so cargo can
  neither fetch nor lock its registry cache. Use `--offline` if the crates are
  already vendored, otherwise run it in `nix develop` outside Claude.
  rust-analyzer is offline too, but has its own writable cargo home, so it
  works whenever the crates are already in `~/.cargo/registry`.
- **clangd reports `'stdio.h' file not found`**: on NixOS the system include
  paths come from the cc-wrapper's `NIX_CFLAGS_COMPILE`, which clangd never
  sees. `clang` is on `PATH` so simple files compile, but real projects need a
  `compile_commands.json` — either `cmake -DCMAKE_EXPORT_COMPILE_COMMANDS=ON`,
  or `bear -- make`, or a two-line `compile_flags.txt` for small projects.
- **`gh`/`glab` are absent on purpose**: Bash has no network, so they could
  only fail. See "What cannot work in the sandbox".
- Before Claude Code 2.1.280, background subagents can't use the `LSP` tool. The
  main conversation can.
