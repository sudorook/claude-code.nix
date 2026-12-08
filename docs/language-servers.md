# Code intelligence (LSP)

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

Some linters arrive as _automatic diagnostics_, through a server's native
integration rather than an entry of their own:

| Linter       | Through                                                 |
| ------------ | ------------------------------------------------------- |
| `shellcheck` | `bash-language-server`                                  |
| `rubocop`    | `ruby-lsp`                                              |
| `clippy`     | `rust-analyzer`, with `rust-analyzer.check.command` set |
| `lintr`      | `r-languageserver`                                      |
| `clang-tidy` | `clangd`, when passed `--clang-tidy`                    |

The rest (`yamllint`, `actionlint`, `selene`, `cppcheck`, `statix`, `deadnix`)
are CLI-only, because the plugin schema can't pass a server the
`initializationOptions` that a generic linter bridge such as
`diagnostic-languageserver` needs.

**Dockerfile support is provisional.** `extensionToLanguage` keys are
_extensions_, and real Dockerfiles are named `Dockerfile` or `Containerfile` —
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

## Language-server sandbox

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

| Server             | Adjustment                                                                                                                                                                                                      |
| ------------------ | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| rust-analyzer      | Private `CARGO_HOME` in its cache; `registry` and `git` from `~/.cargo` and Claude's per-project cargo folder, merged read-only; `config.toml` read-only; `CARGO_TARGET_DIR` in the cache; `CARGO_NET_OFFLINE`. |
| ruby-lsp           | `<project>/.ruby-lsp` writable (its composed bundle); `GEM_PATH` exported so `bundle check` finds ruby-lsp itself instead of reaching for rubygems.org; `GEM_HOME` read-only.                                   |
| clangd             | `<project>/.cache/clangd` writable if it exists (background index); `~/.config/clangd` read-only.                                                                                                               |
| pyright            | `~/.local/lib/python3*` read-only (user site-packages).                                                                                                                                                         |
| R                  | `R_LIBS_USER` read-only.                                                                                                                                                                                        |
| taplo, neocmakelsp | Sandboxed only in LSP mode (`taplo lsp`, `neocmakelsp stdio`), so `taplo fmt` etc. still write files.                                                                                                           |

What you give up, all of it by design:

- **Rust**: `Cargo.lock` must exist and be current, and crates must already be
  in `~/.cargo/registry` or in the project's download cache — rust-analyzer can
  neither write the lockfile nor download. Run `cargo fetch` once, outside
  Claude or, in a project allowed `"@rust"`, inside it. It also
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
by `SANDBOX_RUNTIME` being set _and_ `max_user_namespaces` being 0, so a
missing variable can't switch the sandbox off elsewhere. Likewise a server
that re-runs itself by name from inside its sandbox (ruby-lsp does, via
`bundle exec ruby-lsp`) runs directly instead of nesting a second sandbox —
only when the `CLAUDE_LSP_SANDBOX` marker is set _and_ PID 1 is bubblewrap.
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

## Adding a language server

1. Add the server's package to the matching `programs.claude-code.toolSets`
   group (or `extraTools`) and rebuild.
2. Add an entry under `lspServers` in
   `config/marketplace/plugins/lsp-servers/.claude-plugin/plugin.json`, using
   the fields `command`, `args`, `extensionToLanguage`. Unknown keys make the
   plugin fail to load. Check that no existing server already claims the
   extensions you are adding.
3. Run `./install.sh` to copy it to `~/.claude/marketplace/`, run
   `claude plugin validate ~/.claude/marketplace`, and start a new session.

Step 1 is self-checking: `lspCommands` is derived by `importJSON` from this
`plugin.json`, and the build fails if the named `command` is not on the wrapped
`PATH`. So a typo'd binary name surfaces at `nixos-rebuild` time rather than in
`/plugin` → Errors. The exception is an _official_ plugin — its `command` lives
outside this repo, so add it to `lspCommands` by hand. That list is also what
gets sandboxed: a server whose command is missing from it runs unsandboxed.
