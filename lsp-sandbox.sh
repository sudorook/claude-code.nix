#!@shell@
# shellcheck shell=bash disable=SC2239
# claude-lsp-sandbox NAME REAL_EXE [ARGS...]
#
# Runs one language server inside its own bubblewrap sandbox. Claude Code
# spawns language servers *outside* its Bash sandbox, and several execute
# project code: rust-analyzer runs build.rs and proc macros, ruby-lsp evaluates
# the Gemfile, tsserver/eslint load project plugins and configs, pyright runs
# the project venv's python (.pth files). Bash can write those files without a
# prompt, so an unsandboxed server turns a sandboxed write into code running
# with full user rights and network.
#
# The server gets: no network (unless listed in lspSandbox.network), the project
# read-only, $HOME hidden apart from a private cache, the Nix store and system
# profile read-only, and an environment without sockets or credentials.
# Fails closed: if bwrap can't start, neither does the server.
#
# The at-sign placeholders are filled in by default.nix (replaceVarsWith).
set -euo pipefail
name=$1 real=$2
shift 2

# Inside Claude's own Bash sandbox (e.g. `clangd --version` run as a Bash
# command) user namespaces are disabled, so bwrap cannot nest -- and that
# sandbox is stricter than this one anyway. Only then run the binary bare.
if [ -n "${SANDBOX_RUNTIME:-}" ] &&
  [ "$(</proc/sys/user/max_user_namespaces)" = 0 ]; then
  exec "$real" "$@"
fi
# Already inside one of these sandboxes: a server re-running itself by name
# (ruby-lsp does, via `bundle exec ruby-lsp`) finds this wrapper first on
# PATH. Requires both the marker and being under bwrap's own PID 1, so the
# marker alone can't switch the sandbox off anywhere else.
if [ -n "${CLAUDE_LSP_SANDBOX:-}" ] && [ "$(</proc/1/comm)" = bwrap ]; then
  exec "$real" "$@"
fi

# Dual-use binaries: only the language-server mode is sandboxed, so CLI use
# (e.g. `taplo fmt` from the format hook) still writes where it's asked to.
case "$name" in
taplo) [ "${1:-}" = lsp ] || exec "$real" "$@" ;;
neocmakelsp) [ "${1:-}" = stdio ] || exec "$real" "$@" ;;
esac

# Helpers for this script only; the server gets the caller's PATH unchanged.
orig_path=$PATH
PATH="@helperPath@:$PATH"
home=$HOME
# The nearest folder with a .git, else the cwd. Not `git rev-parse`: a repo's own
# .git/config can set core.worktree to a parent folder and expose its siblings.
root=$(pwd -P)
d=$root
while [ "$d" != / ] && [ "$d" != "$home" ]; do
  if [ -e "$d/.git" ]; then root=$d && break; fi
  d=$(dirname -- "$d")
done
# One cache per project, so one project's build scripts can't plant files that
# another project's server then uses.
cache="$home/.cache/claude-lsp/$name/$(printf %s "$root" | sha256sum | cut -c1-16)"
# A path in the project may only be mounted writable if no part of it is a
# symlink: .ruby-lsp -> ~/.ssh would otherwise make that folder writable.
plain_dir() { [ -d "$1" ] && [ "$(realpath -- "$1")" = "$1" ]; }
(umask 077 && mkdir -p "$cache/xdg")

a=(
  --unshare-all --unshare-user --disable-userns --die-with-parent --new-session
  --ro-bind /nix/store /nix/store
  --ro-bind-try /nix/var/nix/profiles /nix/var/nix/profiles
  --ro-bind-try /etc/profiles /etc/profiles
  --proc /proc --dev /dev --tmpfs /tmp
  --bind "$cache" "$cache"
  --setenv PATH "$orig_path"
  --setenv HOME "$home"
  --setenv XDG_CACHE_HOME "$cache/xdg"
  --setenv TMPDIR /tmp
  --setenv CLAUDE_LSP_SANDBOX "$name"
)

# NixOS symlinks: recreate them pointing into the read-only store. (Binding a
# path *through* a symlink is what broke Claude's own sandbox.)
# /etc/static matters because most of /etc links through it -- including every
# file in /etc/ssl/certs, so without it TLS fails with "unable to get local
# issuer certificate".
for l in /run/current-system /etc/static /bin/sh /usr/bin/env; do
  if t=$(readlink -e "$l"); then a+=(--symlink "$t" "$l"); fi
done
for f in passwd group nsswitch.conf localtime hosts resolv.conf ssl/certs; do
  a+=(--ro-bind-try "/etc/$f" "/etc/$f")
done
# And name the CA bundle by its store path, for runtimes that only look at
# these variables (node reads NODE_EXTRA_CA_CERTS; OpenSSL, the others).
if ca=$(readlink -e /etc/ssl/certs/ca-certificates.crt); then
  a+=(--setenv SSL_CERT_FILE "$ca" --setenv NIX_SSL_CERT_FILE "$ca" --setenv NODE_EXTRA_CA_CERTS "$ca")
fi

# The project, read-only: the git top level, else the physical cwd. Never $HOME
# itself or anything above it -- a server started from ~ would otherwise see
# ~/.ssh and the rest. If Claude was started through a symlinked path, its file
# URIs use that path, so the cwd is exposed under its logical name too.
bound=0
covers_home=0
if [ "$root" = / ]; then
  covers_home=1
else
  case "$home/" in "$root"/*) covers_home=1 ;; esac
fi
if [ "$covers_home" = 1 ]; then
  echo "claude-lsp-sandbox: $name: not exposing $root (it contains \$HOME)" >&2
  a+=(--chdir /tmp)
else
  bound=1
  a+=(--ro-bind "$root" "$root")
  phys=$(pwd -P)
  if [ "$PWD" != "$phys" ]; then a+=(--ro-bind "$phys" "$PWD"); fi
  a+=(--chdir "$PWD")
fi

# shellcheck disable=SC2194 # constant until Nix substitutes the list
case " @networkServers@ " in
*" $name "*) a+=(--share-net) ;;
esac

# Sockets and credentials. Unreachable anyway without network or /run, but a
# server that has network must not be handed a token.
# (env -0, not `compgen -e`: the non-interactive bash Nix builds scripts with
# has no completion builtins.)
while IFS= read -r -d '' kv; do
  v=${kv%%=*}
  case "$v" in
  *TOKEN* | *SECRET* | *PASSWORD* | *PASSWD* | *API_KEY* | *APIKEY* | *CREDENTIAL* | \
    *_AUTH* | ANTHROPIC_* | CLAUDE_CODE_* | AWS_* | GH_* | GITHUB_* | SSH_* | GPG_* | \
    DBUS_* | *_SOCK | *_SOCKET | DISPLAY | WAYLAND_* | XAUTHORITY | *PROXY* | *proxy*)
    a+=(--unsetenv "$v")
    ;;
  esac
done < <(env -0)

case "$name" in
rust-analyzer)
  # cargo's home is private and writable (locks, index caches), and the user
  # config is visible. Build output goes to the cache, never into the project.
  # Downloaded crates come from two places, merged read-only: ~/.cargo (your
  # own cargo runs) and the project's CARGO_HOME under /tmp/claude-$UID
  # (Claude's cargo, in a project allowed to reach crates.io).
  ch="$cache/cargo-home"
  mkdir -p "$ch/registry" "$ch/git" "$cache/target"
  for sub in registry git; do
    lower=()
    for r in "$home/.cargo/$sub" "${CARGO_HOME:+$CARGO_HOME/$sub}"; do
      [ -n "$r" ] && [ -d "$r" ] && [ ! -L "$r" ] && [ "$r" != "${lower[0]:-}" ] && lower+=("$r")
    done
    case ${#lower[@]} in
      1) a+=(--ro-bind "${lower[0]}" "$ch/$sub") ;;
      2) a+=(--overlay-src "${lower[0]}" --overlay-src "${lower[1]}" --ro-overlay "$ch/$sub") ;;
    esac
  done
  a+=(
    --ro-bind-try "$home/.cargo/config.toml" "$ch/config.toml"
    --setenv CARGO_HOME "$ch"
    --setenv CARGO_TARGET_DIR "$cache/target"
    --setenv CARGO_NET_OFFLINE true
  )
  ;;
ruby-lsp)
  # ruby-lsp writes its composed bundle to <root>/.ruby-lsp. Its Nix wrapper
  # sets GEM_PATH only in-process, so the `bundle check` it spawns can't see
  # ruby-lsp itself and falls back to `bundle install` (network): export it.
  if [ "$bound" = 1 ]; then
    [ -L "$root/.ruby-lsp" ] || mkdir -p "$root/.ruby-lsp" || true
    if plain_dir "$root/.ruby-lsp"; then a+=(--bind "$root/.ruby-lsp" "$root/.ruby-lsp"); fi
  fi
  gp=$(grep -IoE '"/nix/store/[^"]+/lib/ruby/gems/[^"]+"' "$real" | tr -d '"' | paste -sd: || true)
  a+=(--setenv GEM_PATH "${GEM_PATH:+$GEM_PATH:}$gp")
  if [ -n "${GEM_HOME:-}" ]; then a+=(--ro-bind-try "$GEM_HOME" "$GEM_HOME"); fi
  ;;
clangd)
  # The background index lives in <root>/.cache/clangd; keep it writable where
  # it already exists. Otherwise clangd indexes in memory only.
  if [ "$bound" = 1 ] && plain_dir "$root/.cache/clangd"; then
    a+=(--bind "$root/.cache/clangd" "$root/.cache/clangd")
  fi
  a+=(--ro-bind-try "$home/.config/clangd" "$home/.config/clangd")
  ;;
pyright-langserver)
  for d in "$home"/.local/lib/python3*; do
    if [ -d "$d" ]; then a+=(--ro-bind "$d" "$d"); fi
  done
  ;;
r-languageserver)
  if [ -n "${R_LIBS_USER:-}" ]; then a+=(--ro-bind-try "$R_LIBS_USER" "$R_LIBS_USER"); fi
  ;;
esac

if [ -n "${CLAUDE_LSP_SANDBOX_DRYRUN:-}" ]; then
  printf '%s\n' "${a[@]}" -- "$real" "$@"
  exit 0
fi
exec @bwrap@ "${a[@]}" -- "$real" "$@"
