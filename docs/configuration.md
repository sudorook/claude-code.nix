# Configuration

## Unfree license

`claude-code` is unfree. When enabled, the module adds `"claude-code"` to
`nixpkgs.config.allowUnfreePackages`. That allows this one package and nothing
else. You don't need `allowUnfree = true`. The list merges with any
`allowUnfreePackages` or `allowUnfreePredicate` you set elsewhere, so there is
no conflict.

This only works when NixOS builds `pkgs` itself. If your configuration sets
`nixpkgs.pkgs` to a nixpkgs you imported yourself, allow `claude-code` at that
import instead.

## Options

| Option                  | Default                        | Description                                                                                                             |
| ----------------------- | ------------------------------ | ----------------------------------------------------------------------------------------------------------------------- |
| `enable`                | `false`                        | Install the wrapped `claude` and allow its unfree license                                                               |
| `package`               | `pkgs.claude-code`             | Unwrapped Claude Code package                                                                                           |
| `finalPackage`          | read-only                      | The wrapped package                                                                                                     |
| `installSystemWide`     | `true`                         | Add `finalPackage` to `environment.systemPackages`                                                                      |
| `toolSets`              | see `default.nix`              | Per-ecosystem tool groups, flattened into `tools`                                                                       |
| `disabledToolSets`      | `[]`                           | Group names to leave off `PATH` (closure control)                                                                       |
| `tools`                 | flattened `toolSets`           | Appended to `PATH`; dev-shell tools win                                                                                 |
| `extraTools`            | `[]`                           | More packages appended to `PATH`, after `tools`                                                                         |
| `shell`                 | `${pkgs.zsh}/bin/zsh`          | Shell for Bash commands (`CLAUDE_CODE_SHELL`); store path                                                               |
| `lspCommands`           | from `plugin.json`             | Binaries the build asserts are on `PATH`, and sandboxes                                                                 |
| `managedSettings`       | `module/managed-settings.json` | Security policy installed in `/etc/claude-code/`; `null` installs none                                                  |
| `ignoreProjectSettings` | `false`                        | Never load any project's settings, skills, agents or `CLAUDE.md`                                                        |
| `networkPresets`        | registries, see below          | Named site groups (`"@rust"`) for [per-project network](sandbox.md#allowing-sites-in-a-project); add your own           |
| `openNetwork.enable`    | `true`                         | Run the local proxy that lets a project with `"*"` [reach every site](sandbox.md#opening-a-project-to-every-site)       |
| `openNetwork.port`      | `3128`                         | Its port on `127.0.0.1`                                                                                                 |
| `lspSandbox.enable`     | `true`                         | Run each `lspCommands` server in its own bubblewrap jail                                                                |
| `lspSandbox.network`    | `[]`                           | LSP commands allowed network; see the warning in [Language-server sandbox](language-servers.md#language-server-sandbox) |

`toolSets` groups tooling by ecosystem so a whole language can be dropped
without replacing the entire list. Because `listOf` merges by _concatenation_,
`toolSets.ruby = []` adds nothing rather than clearing the group — use
`disabledToolSets` instead:

```nix
programs.claude-code.disabledToolSets = [ "debug" ];  # drop gdb + lldb
```

## Tool inventory

| Group       | Contents                                                                                                                |
| ----------- | ----------------------------------------------------------------------------------------------------------------------- |
| `core`      | `claude-format-hook` (dispatcher; see [Formatting on edit](permissions.md#formatting-on-edit))                          |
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
  config and plugins. A global copy does not fail cleanly — it emits _wrong_
  diagnostics, which is worse than `command not found`, because Claude acts on
  them. `nodejs` and `ruby` are shipped instead so `npx eslint` and
  `bundle exec rubocop` resolve the project's own versions.
- **No Python package additions.** The system `python3` is already a
  `withPackages` env with `pytest`, `mypy` and `debugpy` importable, and it sits
  earlier on `PATH` than anything this module appends. Add Python tools there,
  one env per machine.
- **No private R environment.** The system `rWrapper` already carries
  `languageserver`, `lintr` and `styler`.
- **No `gh`/`glab`.** Bash has no network unless a project is allowed sites (see
  [Sandboxing](sandbox.md)), and even with `@github` allowed they couldn't sign
  in: the sandbox hides `~/.config/gh` and your tokens, and
  `allowUnsandboxedCommands: false` removes the escape hatch. CI coverage here
  means _file analysis_: `actionlint`, `zizmor --offline`, `yamllint`, and the
  YAML language server's schema validation.

To install it for one user only:

```nix
{ config, ... }: {
  programs.claude-code = { enable = true; installSystemWide = false; };
  users.users.alice.packages = [ config.programs.claude-code.finalPackage ];
}
```

## What the wrapper does

Before Claude starts, for the project in the current folder:

- `sandbox-guard.sh` builds the `--settings` Claude gets: write protection for
  the project's git hooks, git config and `.envrc`; the other projects' session
  folders hidden; the file tools kept inside the project; the ask rules from
  `ask-rules.json`, minus any an approved project file allows exactly; and the
  network sites from `~/.claude/allowed-domains.json`, approved project files
  and presets. It refuses to start Claude if the policy or the ask rules are
  missing.
- `project-sources.sh` adds `--setting-sources user` when the project's own
  settings may not load: they set something unsafe and aren't approved with
  `claude-approve`. See [Third-party projects](third-party-projects.md).
- A SessionStart hook (`settings-notice.sh`) reports what happened: rejected or
  approved project settings, allowed sites, and ask rules a project dropped.
- `claude-approve` is installed next to `claude`.

The wrapper also:

- Prefixes `PATH` with sandboxed wrappers for every `lspCommands` server (see
  [Language-server sandbox](language-servers.md#language-server-sandbox)), unless `lspSandbox.enable = false`.
- Sets `CLAUDE_CODE_SHELL` to `shell` (only if unset) and appends
  `/nix/var/nix/profiles/system/sw/bin` to `PATH`, because
  `/run/current-system` is invisible inside the Bash sandbox. See [Sandboxing](sandbox.md).
- Appends `tools ++ extraTools` to `PATH` with `--suffix`, so tools from a
  project's dev shell (`nix develop`, direnv) win over the bundled ones. Note
  this also means anything earlier on `PATH` wins — including
  `~/.npm/bin`, `~/.cargo/bin` and `~/.local/share/gem/*/bin`, which sit far
  ahead of the appended tools. See [Troubleshooting](troubleshooting.md).
- Sets the environment variables in the table below.
- Asserts at build time that every `command` named by an enabled LSP plugin
  resolves on the wrapped `PATH`, failing the rebuild with
  `LSP commands not on PATH: …` otherwise. This catches package-attribute vs
  installed-binary mismatches — `dockerfile-language-server` installs
  `docker-langserver`, for instance. `lspCommands` is derived by `importJSON`
  from `config/marketplace/.../plugin.json`, so adding a server there extends
  the check automatically; the two halves of this repo are coupled by design.
- Auto-update is already disabled by the nixpkgs package
  (`DISABLE_AUTOUPDATER=1`). Update Claude Code by updating nixpkgs.
- `bubblewrap` is _not_ in `tools`: nixpkgs' `claude-code` already adds it with
  `--prefix`, along with `ripgrep`, `procps` and `socat`, and `--prefix` beats
  this module's `--suffix`.

### Environment variables

The sandbox hides `/etc` and your home folder, so the wrapper points tools at
paths Bash can use:

| Variable                                                                        | Set to                                                              | Why                                                                                                                     |
| ------------------------------------------------------------------------------- | ------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------- |
| `CLAUDE_CODE_SHELL` (if unset)                                                  | the `shell` option                                                  | `$SHELL` is under `/run/current-system`, which the sandbox can't show                                                   |
| `RUST_SRC_PATH` (if unset)                                                      | the Rust std sources                                                | rust-analyzer needs them                                                                                                |
| `SSL_CERT_FILE`, `NIX_SSL_CERT_FILE`                                            | the system's certificate bundle in the Nix store (or `pkgs.cacert`) | `/etc/ssl` is hidden, so HTTPS to [allowed sites](sandbox.md#allowing-sites-in-a-project) would fail certificate checks |
| `TZ` (if unset), `TZDIR`                                                        | your zone from `/etc/localtime`; timezone data in the store         | otherwise commits are in UTC                                                                                            |
| `XDG_CACHE_HOME`, `GEM_SPEC_CACHE`                                              | `/tmp/claude-$UID/cache`                                            | tools that insist on a writable cache work without widening the sandbox                                                 |
| `CARGO_HOME`, `GOMODCACHE`, `PIP_CACHE_DIR`, `UV_CACHE_DIR`, `npm_config_cache` | `/tmp/claude-$UID/<project path with dashes>`                       | downloads are kept per project, so one project's build scripts can't tamper with packages another uses                  |

Notes:

- `/tmp/claude-$UID` and the cache are created mode 700, and `claude` refuses
  to start if either belongs to another user (`/tmp` is world-writable, so
  another account could pre-create them).
- The launcher hides other projects' download folders from Bash. Bash can't
  read `~/.cargo` and the like anyway. rust-analyzer sees the per-project
  crates as well as `~/.cargo`'s.

## Theme

`theme: "custom:nightfox"` loads `~/.claude/themes/nightfox.json`, a port of the
Nightfox palette. Use `/theme` to switch or edit it.

## Not carried over from OpenCode

Claude Code's own workflow replaces these: custom plan/build/researcher agents,
`/implement` and `/verify`, the model catalog and roles, context profiles, and
OpenRouter/ZDR settings.

The `check.sh` LSP smoke test was not dropped so much as moved: the same
check now runs inside the Nix build (see [What the wrapper does](#what-the-wrapper-does)), where it
cannot be forgotten and needs no file to deploy.
