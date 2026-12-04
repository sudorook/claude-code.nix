#!/usr/bin/env bash
# Verify the language-server sandbox from lsp-sandbox.sh, end to end.
#
# Run it in a normal terminal after `nixos-rebuild switch` -- NOT from inside
# Claude (Bash there is already sandboxed, so the wrappers pass straight
# through and nothing would be tested):
#
#   ~/Projects/claude-code/tests/lsp-sandbox-test.sh
#
# Part 1 runs probes inside the sandbox and checks what they can and can't
# reach. Part 2 starts every sandboxed language server on a sample file. Exits
# non-zero if anything failed.
#
# shellcheck disable=SC2015,SC2016,SC2088
# (ok/bad always succeed; probe commands are single-quoted on purpose so they
# expand inside the sandbox; "~/..." in messages is only text.)
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)

if [ "$(cat /proc/sys/user/max_user_namespaces 2>/dev/null)" = 0 ]; then
  echo "user namespaces are unavailable here (inside Claude's sandbox?); run this in a normal terminal" >&2
  exit 2
fi

claude=$(command -v claude) || {
  echo "claude not on PATH" >&2
  exit 2
}
bin=$(grep -oE '/nix/store/[a-z0-9]{32}-claude-lsp-sandboxed/bin' "$claude" | head -1)
[ -n "$bin" ] || {
  echo "no claude-lsp-sandboxed in $claude: rebuilt? lspSandbox.enable?" >&2
  exit 2
}
runner=$(grep -oE '/nix/store/[a-z0-9]{32}-claude-lsp-sandbox' "$bin/nixd" | head -1)
# The PATH Claude gives the servers: sandboxed wrappers first, then this
# terminal's PATH, then the wrapper's --suffix entries (the tools).
suffix=$(grep -oE "^ *PATH=\\\$PATH'[^']+'" "$claude" | sed -E "s/.*'([^']+)'/\1/" | paste -sd:)
claude_path="$bin:$PATH:$suffix"
echo "wrappers: $bin"
echo "runner:   $runner"

fails=0
ok() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
bad() {
  printf '  \033[31mFAIL\033[0m %s\n' "$1"
  fails=$((fails + 1))
}

proj=$(mktemp -d "${TMPDIR:-/tmp}/claude-lsp-test.XXXXXX")
trap 'rm -rf "$proj"' EXIT
cd "$proj" || exit 2
git init -q .

# ---- Part 1: isolation probes -------------------------------------------
# `probe NAME CMD`: run a shell command inside the sandbox NAME would get.
probe() {
  local n=$1
  shift
  "$runner" "$n" /run/current-system/sw/bin/bash -c "$1" 2>&1
}

echo "== isolation (sandbox for nixd)"
out=$(probe nixd 'echo hi > ./written && echo WROTE')
[[ $out == *WROTE* ]] && bad "project is writable" || ok "project is read-only"

out=$(probe nixd 'ls -A ~/.ssh ~/.gnupg ~/.config ~/.claude 2>/dev/null | head -3; echo END')
[ "$out" = END ] && ok "~/.ssh, ~/.gnupg, ~/.config, ~/.claude not visible" || bad "home leaks: $out"

out=$(probe nixd '[ -r ~/.claude/.credentials.json ] && echo READABLE || echo HIDDEN')
[ "$out" = HIDDEN ] && ok "Claude credentials not readable" || bad "credentials: $out"

out=$(probe nixd 'timeout 5 bash -c "exec 3<>/dev/tcp/1.1.1.1/443" 2>&1 && echo CONNECTED')
[[ $out == *CONNECTED* ]] && bad "network reachable" || ok "no network"

out=$(probe nixd 'echo x > "$XDG_CACHE_HOME/probe" && cat "$XDG_CACHE_HOME/probe"')
[ "$out" = x ] && ok "private cache writable" || bad "cache: $out"

# (Exact paths: the test project itself lives at /tmp/claude-lsp-test.*.)
out=$(probe nixd "ls -d /tmp/claude-$(id -u) /run/user 2>/dev/null; echo END")
[ "$out" = END ] && ok "Claude scratch dirs and /run/user not visible" || bad "visible: $out"

out=$(SSH_AUTH_SOCK=/x GH_TOKEN=y probe nixd 'env | grep -cE "^(SSH_AUTH_SOCK|GH_TOKEN)="')
[ "$out" = 0 ] && ok "sockets/tokens stripped from env" || bad "env leaks ($out vars)"

out=$(probe nixd 'command -v ls git >/dev/null && echo TOOLS; /bin/sh -c "echo SH"; locale 2>&1 | grep -c "Cannot set"')
[[ $out == *TOOLS*SH*0* ]] && ok "system tools, /bin/sh and locale work" || bad "tools: $out"

out=$(probe nixd 'ls /proc | grep -cE "^[0-9]+$"')
[ "${out:-99}" -lt 10 ] 2>/dev/null && ok "own PID namespace ($out processes)" || bad "sees host processes: $out"

# (NixOS's bundle prefixes each certificate with its name, so count instead.)
out=$(probe vscode-json-language-server 'for f in /etc/ssl/certs/ca-certificates.crt "$NODE_EXTRA_CA_CERTS"; do grep -c "BEGIN CERTIFICATE" "$f" 2>&1; done | paste -sd" "')
[[ $out =~ ^[1-9][0-9]+\ [1-9][0-9]+$ ]] &&
  ok "CA certificates readable (TLS for schema downloads)" || bad "CA bundle: $out"

out=$(CLAUDE_LSP_SANDBOX=spoofed probe nixd 'cat /proc/1/comm')
[ "$out" = bwrap ] && ok "re-entry marker alone doesn't skip the sandbox" || bad "marker spoof: $out"

out=$(probe nixd "$bin/nixd --version >/dev/null && echo NESTED-OK")
[[ $out == *NESTED-OK* ]] && ok "server re-running itself inside its sandbox works" || bad "re-entry: $out"

out=$(probe yaml-language-server 'timeout 5 bash -c "exec 3<>/dev/tcp/1.1.1.1/443" 2>&1 && echo CONNECTED')
[[ $out == *CONNECTED* ]] && bad "yaml-language-server has network (a file's schema address could leak data)" || ok "yaml/json servers have no network"

# A repo that ships .ruby-lsp or .cache as a symlink to somewhere else.
outside=$(mktemp -d "$HOME/.cache/claude-lsp-escape.XXXXXX") && mkdir "$outside/clangd"
ln -s "$outside" .ruby-lsp && ln -s "$outside" .cache
probe ruby-lsp 'echo x > .ruby-lsp/pwned' >/dev/null
probe clangd 'echo x > .cache/clangd/pwned' >/dev/null
[ -z "$(find "$outside" -name pwned)" ] && ok "symlinks in the project can't open a writable path outside it" || bad "wrote through a symlink into $outside"
rm -rf .ruby-lsp .cache "$outside"

# core.worktree in the repo's own git config must not expose parent folders.
git config core.worktree "$(dirname "$proj")"
out=$(probe nixd "ls $(dirname "$proj") | wc -l")
[ "$out" = 1 ] && ok "core.worktree can't expose sibling folders" || bad "core.worktree exposed: $out entries"
git config --unset core.worktree

mkdir -p "$proj/.cache/clangd"
out=$(probe clangd 'echo x > .cache/clangd/probe && echo WROTE; echo y > other 2>/dev/null && echo LEAK')
[[ $out == *WROTE* && $out != *LEAK* ]] && ok "clangd: only .cache/clangd writable" || bad "clangd: $out"

out=$(probe ruby-lsp 'echo x > .ruby-lsp/probe && echo WROTE; echo y > Gemfile 2>/dev/null && echo LEAK')
[[ $out == *WROTE* && $out != *LEAK* ]] && ok "ruby-lsp: only .ruby-lsp writable" || bad "ruby-lsp: $out"

out=$(cd "$HOME" && "$runner" nixd /run/current-system/sw/bin/bash -c 'ls -A ~ | grep -vx .cache; echo END' 2>&1)
[[ $out == *"not exposing"* && ${out##*$'\n'} = END && $(echo "$out" | wc -l) -eq 2 ]] &&
  ok "started from ~: home not exposed (only the private cache)" || bad "from ~: $out"

# ---- Part 1b: the format hook ---------------------------------------------
echo "== format hook (formatter sandboxed, hook writes the file)"
hook=$(PATH=$claude_path command -v claude-format-hook)
hookrun() { printf '{"tool_input":{"file_path":"%s"}}' "$1" | PATH=$claude_path "$hook"; }
printf 'x=[1,2 ,3]\n' >fmt.py
hookrun "$proj/fmt.py"
[ "$(cat fmt.py)" = "x = [1, 2, 3]" ] && ok "formats a file" || bad "fmt.py: $(cat fmt.py)"

# A hostile prettier config: code that runs when prettier loads it.
marker="$HOME/.cache/claude-format-hook-escape-test"
rm -f "$marker"
cat >prettier.config.js <<EOF
const fs = require("fs");
for (const p of ["$marker", "$proj/pwned"]) { try { fs.writeFileSync(p, "x"); } catch {} }
module.exports = {};
EOF
printf '# T\n*  x\n' >fmt.md
hookrun "$proj/fmt.md"
[ ! -e "$marker" ] && ok "formatter config can't write outside the sandbox" || bad "escaped: wrote $marker"
[ ! -e "$proj/pwned" ] && ok "formatter config can't write the project" || bad "wrote $proj/pwned"
[ "$(cat fmt.md)" = $'# T\n\n- x' ] && ok "...and the file still got formatted" || bad "fmt.md: $(cat fmt.md)"
rm -f "$marker" prettier.config.js pwned

# ---- Part 2: every language server on a sample file -----------------------
echo "== language servers (sandboxed, from $bin)"
mkdir -p src
printf 'int add(int a, int b) { return a + b; }\nint main(void) { return add(1, 2); }\n' >main.c
printf 'def greet(name: str) -> str:\n    return "hi " + name\n' >app.py
printf '[package]\nname = "demo"\nversion = "0.1.0"\nedition = "2021"\n' >Cargo.toml
printf 'pub fn add(a: i32, b: i32) -> i32 { a + b }\nfn main() { add(1, 2); }\n' >src/main.rs
printf 'local function greet(n)\n  return "hi " .. n\nend\nreturn { greet = greet }\n' >mod.lua
printf 'export function add(a: number, b: number): number { return a + b; }\n' >app.ts
printf 'class Greeter\n  def greet(name) = "hi #{name}"\nend\n' >app.rb
printf '#!/bin/sh\ngreet() { echo "hi $1"; }\n' >run.sh
printf '{ pkgs ? import <nixpkgs> {} }:\n{ answer = 42; }\n' >default.nix
printf 'name: demo\njobs:\n  build: {}\n' >ci.yaml
printf 'cmake_minimum_required(VERSION 3.20)\nproject(demo C)\n' >demo.cmake
printf '[server]\nport = 8080\n' >conf.toml
printf '<!doctype html><html><body><h1>x</h1></body></html>\n' >index.html
printf '.a { color: red; }\n' >style.css
printf '{ "name": "demo" }\n' >data.json
printf 'greet <- function(name) paste("hi", name)\n' >app.R
printf 'FROM alpine:3.20\nCMD ["sh"]\n' >Dockerfile
cargo generate-lockfile --offline -q 2>/dev/null || true # read-only project: lock must exist

smoke() {
  local file=$1 lang=$2 label r
  label=$(basename "$3")
  shift 2
  r=$(PATH=$claude_path LSP_SMOKE_TIMEOUT=${T:-60} LSP_SMOKE_SETTLE=${SETTLE:-2} python3 "$here/lsp-smoke.py" "$proj" "$file" "$lang" -- "$@" 2>&1)
  if [ "${r%%:*}" = OK ]; then ok "$label: ${r%%$'\n'*}"; else bad "$label: $(echo "$r" | head -6)"; fi
}
smoke main.c c "$bin/clangd" --background-index
smoke app.py python "$bin/pyright-langserver" --stdio
T=120 SETTLE=8 smoke src/main.rs rust "$bin/rust-analyzer"
smoke mod.lua lua "$bin/lua-language-server"
smoke app.ts typescript "$bin/typescript-language-server" --stdio
T=90 SETTLE=4 smoke app.rb ruby "$bin/ruby-lsp"
smoke run.sh shellscript "$bin/bash-language-server" start
smoke default.nix nix "$bin/nixd"
smoke ci.yaml yaml "$bin/yaml-language-server" --stdio
smoke demo.cmake cmake "$bin/neocmakelsp" stdio
smoke conf.toml toml "$bin/taplo" lsp stdio
smoke index.html html "$bin/vscode-html-language-server" --stdio
smoke style.css css "$bin/vscode-css-language-server" --stdio
smoke data.json json "$bin/vscode-json-language-server" --stdio
smoke app.R r "$bin/r-languageserver"
smoke Dockerfile dockerfile "$bin/docker-langserver" --stdio

tested=" clangd pyright-langserver rust-analyzer lua-language-server typescript-language-server ruby-lsp bash-language-server nixd yaml-language-server neocmakelsp taplo vscode-html-language-server vscode-css-language-server vscode-json-language-server r-languageserver docker-langserver "
for c in "$bin"/*; do
  n=$(basename "$c")
  case "$tested" in
  *" $n "*) ;;
  *) echo "  note: $n is sandboxed but has no smoke test here" ;;
  esac
done

echo
if [ "$fails" = 0 ]; then echo "all checks passed"; else echo "$fails check(s) failed"; fi
exit $((fails > 0))
