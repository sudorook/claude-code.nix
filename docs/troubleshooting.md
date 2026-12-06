# Troubleshooting

- **`claude-code` has an unfree license … refusing to evaluate**: your system
  sets `nixpkgs.pkgs` itself, so the module's `allowUnfreePackages` isn't used.
  See [Unfree license](configuration.md#unfree-license).
- **`claude: the ask rules (…) are missing or not a list of strings; refusing to
start`**: the launcher couldn't read `ask-rules.json` from the Nix store, so
  it won't run Claude with no ask rules at all. Rebuild; if it persists, check
  that `module/ask-rules.json` is valid JSON and tracked by git (a flake can't see
  untracked files).
- **A project's settings are suddenly rejected**: an approved
  `.claude/settings*.json` changed — a `git pull`, your edit, or a "don't ask
  again" answer for a command that has an ask rule (such as `curl`), which
  Claude Code saves there as an allow rule. Run
  `claude-approve` in the project again, in your own terminal.
- **`claude-approve: no terminal to ask on`**: it was run as a `!` command in
  Claude, which has no terminal. Run it in your own terminal; that's
  deliberate, so Claude can never answer it.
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
  crate metadata): check the "What you give up" list under [Language-server sandbox](language-servers.md#language-server-sandbox) — lockfile missing, gems or crates not installed.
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
/nix/store/…`**: an `allowRead` entry goes _through_ a symlink, typically
  `//run/current-system/sw`. Remove it from `module/managed-settings.json` and `config/settings.json` (see
  [Sandboxing](sandbox.md)), rebuild, run `./install.sh`, and restart Claude.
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
  network egress, so cargo can't fetch crates. Allow `"@rust"` for the project
  (see [Package registries](sandbox.md#package-registries)), use `--offline`
  if the crates are vendored, or run it outside Claude. rust-analyzer stays
  offline either way; it works whenever the crates are in `~/.cargo/registry`
  or were downloaded by Claude's cargo for that project.
- **clangd reports `'stdio.h' file not found`**: on NixOS the system include
  paths come from the cc-wrapper's `NIX_CFLAGS_COMPILE`, which clangd never
  sees. `clang` is on `PATH` so simple files compile, but real projects need a
  `compile_commands.json` — either `cmake -DCMAKE_EXPORT_COMPILE_COMMANDS=ON`,
  or `bear -- make`, or a two-line `compile_flags.txt` for small projects.
- **`gh`/`glab` are absent on purpose**: Bash has no network, and even in a
  project allowed `@github` they couldn't sign in, because the sandbox hides
  your tokens. See [What cannot work in the sandbox](sandbox.md#what-cannot-work-in-the-sandbox).
- Before Claude Code 2.1.280, background subagents can't use the `LSP` tool. The
  main conversation can.
