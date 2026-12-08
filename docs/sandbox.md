# Sandboxing

The `sandbox` block described here is in `module/managed-settings.json`.

**Claude Code sandboxes only Bash.** Language servers are spawned outside its
bubblewrap sandbox; this module gives each one a sandbox of its own instead —
see [Language-server sandbox](language-servers.md#language-server-sandbox). Hooks are not sandboxed by either.
Everything in this section concerns Bash-invoked tools only.

Bash runs inside a bubblewrap sandbox. Note that the sandbox treats reads and
writes asymmetrically by default:

- **Writes** are default-deny with an allowlist: the working directory and
  the scratchpad root. This is on by default.
- **Reads** are default-_allow_ with only a small denylist, built from the
  `Read(...)` deny rules in the [permission policy](permissions.md). `sandbox.enabled` alone does **not** confine
  reads to the project — a read-only command like `cat /etc/os-release`
  succeeds, because "read-only shell commands run without asking" is scoped
  to the _command_, not the path.

`sandbox.filesystem` inverts the read default: `denyRead: ["/"]` blocks the
whole filesystem, and `allowRead` re-opens only what's load-bearing:

| `allowRead` path                     | Why                                                                   |
| ------------------------------------ | --------------------------------------------------------------------- |
| `.`                                  | the working directory                                                 |
| `//nix/store`                        | every binary and library you run lives there                          |
| `//nix/var/nix/profiles`             | the system profile, in place of `/run/current-system` (see below)     |
| `//tmp/claude-*`                     | the scratchpad root                                                   |
| `~/.gitconfig`, `~/.config/git`      | your git identity and settings                                        |
| `//bin`, `//usr/bin`                 | `/bin/sh` and `/usr/bin/env`, for `system()` and shebangs (see below) |
| `//etc/hosts`, `//etc/nsswitch.conf` | resolving `localhost` (see below)                                     |

Claude Code adds `~/.claude` to the readable set on its own. That would expose
every other project's transcripts, prompt history, paste cache and backups, so
`denyRead` hides these again:

- `~/.claude/projects`
- `~/.claude/history.jsonl`
- `~/.claude/paste-cache`
- `~/.claude/backups`
- `~/.claude/ssh`
- `~/.claude/sessions`
- `~/.claude/telemetry`

`shell-snapshots` and `session-env` must stay readable: Bash sources them on
startup.

The wrapper also write-protects these paths in the current project, because
each one runs code _outside_ the sandbox later:

| Path                             | Runs code when                                         |
| -------------------------------- | ------------------------------------------------------ |
| `.git/hooks`                     | your next `git` command                                |
| `.git/config`, `config.worktree` | your next `git` command (`core.fsmonitor`, aliases, …) |
| an in-tree `core.hooksPath`      | your next `git` command                                |
| `.envrc`                         | you `cd` in (direnv's `allow` check limits this one)   |

`git add` and `git commit` are unaffected; they only write objects and the
index.

Claude Code's sandbox protects a fixed set of paths in the working directory
the same way, by mounting `/dev/null` over them: shell startup files
(`.bashrc`, `.zshrc`, `.profile`, …), `.gitconfig`, `.gitmodules`,
`.ripgreprc`, `.mcp.json`, `.idea`, `.vscode` and entries in `.claude/`. Where
one doesn't exist, an empty placeholder appears in the project while commands
run. They're harmless; `config/CLAUDE.md` tells Claude to leave them alone and
not commit them.

This can't live in `settings.json`. Tested on 2.1.331, `sandbox.filesystem.denyWrite`
honors only exact absolute (`//…`) or `~/` paths: relative paths (`./.envrc`,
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
`//run/current-system/sw` goes _through_ a symlink, so bubblewrap fails every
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
reachable content — they make the existing grant _usable_ by glibc's
`system()`/`popen()` and by `#!/usr/bin/env` shebangs. Without them R is
broken: `utils` loads via
`system(paste(which, shQuote(names[i])), intern = TRUE)`, so
`requireNamespace("lintr")` returns `FALSE` even though the package is
installed. `make`, `bear`, `scan-build` and `gdb`'s `run` (which defaults to
`startup-with-shell on`) fail for the same reason.

From `/etc`, only `hosts` and `nsswitch.conf` are visible. Both are symlinks
into `/nix/store`, so they add nothing newly readable. In a project opened with
`"*"`, Claude Code sets `HTTP_PROXY=http://localhost:<port>`, and programs that
resolve names through glibc (Python, pip, R) need those two files to find
`localhost`. curl resolves it on its own, so it works either way.
For allowed sites, the wrapper points `SSL_CERT_FILE` at the certificate bundle
in the Nix store instead, and the sandbox's proxy does the DNS lookups.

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
`/path` resolves _relative to the settings file's directory_ — so in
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

## What cannot work in the sandbox

Writes are confined to the working directory and the scratchpad, and unless a
project is allowed sites, there is no network at all, so the commands below
fail by design. Don't retry them.

"No network" is `sandbox.network.strictAllowlist: true` with an empty
`allowedDomains`. Without `strictAllowlist`, a Bash command reaching an
unlisted host makes Claude Code _ask_ you, per host; with it, the request is
refused outright — stricter and one prompt fewer. It is only honored from
user, managed or `--settings` settings, and while it is on, `allowedDomains`
entries from a repo's `.claude/settings.json` are ignored, so a cloned project
can't open the network either (see [Allowing sites in a
project](#allowing-sites-in-a-project)). In-process tools (WebFetch, WebSearch) are not
affected.

| Fails                                                                                                                                   | Fix                                                                                 |
| --------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------- |
| `npm install`/`ci`, `yarn`, `pnpm install`, `bundle install`, `gem install`, `cargo fetch/add/install/update`, `pip install`, `uv sync` | allow the registry for the project (see [Package registries](#package-registries))  |
| `trivy` (vulnerability DB), `semgrep --config auto` (rule registry), `zizmor` without `--offline`                                       | allow their sites, or run them outside Claude                                       |
| `claude plugin install` from a remote marketplace                                                                                       | run it outside Claude                                                               |
| every `gh` and `glab` subcommand                                                                                                        | run them outside Claude: even with the forge allowed, the sandbox hides your tokens |
| `nix build`, `nix develop`, `nix shell`, `nix flake`, `nix-build`                                                                       | enter the dev shell before starting Claude (see below)                              |

No site list fixes the Nix commands. The sandbox hides the Nix daemon's socket and
`/etc/nix/nix.conf`, so the store is read-only and flakes look disabled
(`experimental Nix feature 'nix-command' is disabled`). `nix-instantiate
--eval` and `--parse` still work. Don't expose the daemon to the sandbox: it
builds and downloads on Claude's behalf, outside the network allowlist, and a
fixed-output derivation can fetch any URL. Enter the dev shell before starting
Claude instead; its tools are then on `PATH`.

### Allowing sites in a project

Network access is off on purpose. To let Bash reach particular sites in
particular projects, list them in `~/.claude/allowed-domains.json`, keyed by
project folder:

```json
{
  "~/Projects/beachams": ["ecos.fws.gov", "*.wikimedia.org"],
  "~/Projects/webapp": ["registry.npmjs.org"]
}
```

Then restart Claude in that project. No rebuild is needed. The session opens
with a line listing the allowed sites.

- A folder covers itself and everything inside it. Keys are absolute paths or
  start with `~/`.
- Entries are host names, optionally with a leading `*.` (`*.wikimedia.org`) or
  a port (`example.org:8443`). A bare `*` opens the project to every site (see
  [Opening a project to every site](#opening-a-project-to-every-site)).
  Anything else, such as `*.org` or a URL with a path, is ignored with a
  warning when Claude starts. A broken file allows nothing.
- Every other site stays blocked (`strictAllowlist`), and unlisted projects
  keep no network.
- Only you can change the list. Bash can't write to `~/.claude`, and the policy
  denies Claude's file tools access to the file.

Alternatively, keep the sites in the project, under
`sandbox.network.allowedDomains` in its `.claude/settings.json`. They apply only
after you approve that file with `claude-approve`, and stop applying when the
file changes (see [Approving a project's
settings](third-party-projects.md#approving-a-projects-settings)). Unapproved,
a project's own sites are ignored.

The launcher (`sandbox-guard.sh`) collects the sites from both places at startup
and passes them to Claude Code with `--settings`, so changes take effect on the
next start.

#### Package registries

Instead of listing a registry's hosts, name a preset with `@`:

```json
{
  "~/Projects/mytool": ["@rust"],
  "~/Projects/webapp": ["@npm", "@python"]
}
```

| Preset       | Sites                                                                                                                                                       |
| ------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `@rust`      | `crates.io`, `index.crates.io`, `static.crates.io`                                                                                                          |
| `@python`    | `pypi.org`, `files.pythonhosted.org`                                                                                                                        |
| `@npm`       | `registry.npmjs.org`, `registry.yarnpkg.com`                                                                                                                |
| `@lua`       | `luarocks.org`                                                                                                                                              |
| `@ruby`      | `rubygems.org`, `index.rubygems.org`                                                                                                                        |
| `@go`        | `proxy.golang.org`, `sum.golang.org`                                                                                                                        |
| `@r`         | `cloud.r-project.org`                                                                                                                                       |
| `@github`    | `github.com`, `api.github.com`, `codeload.github.com`, `raw.githubusercontent.com`, `objects.githubusercontent.com`, `release-assets.githubusercontent.com` |
| `@gitlab`    | `gitlab.com`                                                                                                                                                |
| `@codeberg`  | `codeberg.org`                                                                                                                                              |
| `@sourcehut` | `git.sr.ht`                                                                                                                                                 |
| `@bitbucket` | `bitbucket.org`, `api.bitbucket.org`                                                                                                                        |

Presets work in `allowed-domains.json` and in approved project files. Add or
change them with the module's `networkPresets` option (a rebuild); an unknown
name is ignored with a warning. Some packages fetch more than their registry:
a LuaRocks rock or a Go module may download its source from GitHub, and a
Python package may build from a source tarball. Add those hosts for that
project only if you need them, or add a forge preset such as `@github`.

The forge presets cover cloning, fetching, release downloads and raw files over
HTTPS. Pushing doesn't work: the sandbox hides `~/.ssh` and your credential
helpers, and SSH (`git@github.com:…`) doesn't go through the sandbox's proxy at
all. Use `https://` URLs for Git dependencies (for example in `Cargo.toml` or
`go.mod`). A forge serves anyone's content, so a project allowed one can fetch
code or instructions from any repository on it.

Downloads persist in Claude's own folder for the project, not in `~/.cargo`
and the like (see [Configuration](configuration.md)), so they aren't
fetched again on every command. Install project packages into the project
(`node_modules`, `.venv`, `lua_modules`).

The tradeoff: that project's Bash commands can reach those sites, and malicious
code in it could use one to send project contents out. Avoid general-purpose
sites such as `github.com`, where that is easier.

#### Opening a project to every site

For data gathering, where a project needs more sites than anyone would list,
give it `"*"`:

```json
{
  "~/Projects/eda": ["*"]
}
```

Restart Claude in the project; the session opens with "Network OPEN in this
project". Then:

- **Bash reaches any public site over HTTP(S)** (curl, wget, Python, R, git
  over `https://`). Its traffic goes through a local proxy that the module runs
  (`claude-code-proxy`, squid on `127.0.0.1:3128`) instead of Claude Code's
  allowlist, which can't express "every site". `curl` and `wget` still ask
  each time, as everywhere; approve a `Bash(curl *)` allow rule in the project
  to stop that (see [Per-project rules](permissions.md#per-project-rules)).
- **WebFetch and WebSearch stop asking** in the project.
- **The proxy refuses this machine and private networks**: loopback, `10.x`,
  `172.16–31.x`, `192.168.x`, link-local (including cloud metadata at
  `169.254.169.254`), and their IPv6 counterparts. It checks the address a name
  resolves to, so a public name pointing at `127.0.0.1` is refused too. HTTPS
  goes only to port 443, plain HTTP to 80, 443 and ports above 1024.
- **Other traffic still has no network.** SSH, raw TCP and UDP don't go
  through an HTTP proxy, so `git@github.com:` URLs, `ssh` and database
  clients fail as before.
- **The filesystem sandbox is unchanged.** Bash still reads only the project
  (and the Nix store and the like) and writes only there.
- `/var/log/claude-code-proxy/access.log` lists every request (readable by
  root), for review.

The risk is the project's own files: code in the project, or instructions on a
page Claude reads, can send them anywhere. Open only projects whose contents
you wouldn't mind leaking, and don't keep credentials in them.

`"*"` works in `~/.claude/allowed-domains.json` and in an approved project file
(`claude-approve` points it out). An unapproved file can't open itself. Set
`openNetwork.enable = false` in the module to turn the proxy off; `"*"` is then
ignored with a warning.

### Not bugs

Two behaviors that look like bugs but aren't:

- **Blocked paths report `No such file or directory`, not a permission
  error.** Unlisted paths simply aren't mounted into the namespace, so they
  appear absent. `ls` of a parent directory still succeeds but shows only
  the mount points leading to the working directory — `~` lists a handful of
  entries and `~/Projects` shows only the current project, with sibling
  projects invisible rather than merely unreadable.
- **Empty dotfiles appear in the project**: `.bashrc`, `.zshrc`, `.gitconfig`,
  `.mcp.json`, `.vscode`, `.idea` and similar. The sandbox blocks these names so
  that a command can't plant a file another program later runs. Where one doesn't
  exist, it creates an empty file to block, and removes it when the command ends.
  An interrupted command can leave them behind. With no Claude session open in the
  project, delete them from its folder with
  `find . -maxdepth 1 -type f -name '.*' -empty -perm 444 -delete`.

Globs are supported, which is why the scratchpad grant is `//tmp/claude-*`
rather than a hardcoded uid — the real root is uid-suffixed
(`/tmp/claude-1000`). Beneath it each session gets its own directory:
`/tmp/claude-<uid>/<sanitized-project-path>/<session-id>/scratchpad`, so
concurrent sessions are already project- and session-isolated. The grant
has to sit at the root because session ids are generated per run, so
sessions _can_ read each other's scratchpads; nothing outside that root is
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
