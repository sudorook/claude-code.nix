#!@shell@
# shellcheck shell=bash disable=SC2239
# claude-format-hook: PostToolUse hook that formats the file Claude just edited.
#
# Hooks run outside Claude's Bash sandbox, and several formatters execute
# project files as code (prettier.config.js and plugins, rubocop `require:`,
# gersemi extensions). So the formatter runs in the same per-tool sandbox as
# the language servers (nix/lsp-sandbox.sh): project read-only, no network,
# $HOME hidden. It reads the file on stdin and writes the result to stdout;
# this script -- not the formatter -- writes the file, and only when the
# formatter succeeded and produced something different. A formatter, however
# configured, can't write anything at all.
#
# Bare tool names resolve from the inherited PATH, so a project dev shell
# still wins. Always exits 0: a formatter failure must never block an edit.
set -u
file=$(@jq@ -r '.tool_input.file_path // empty' 2>/dev/null) || exit 0
[ -n "$file" ] && [ -f "$file" ] || exit 0
file=$(realpath -- "$file") || exit 0
base=${file##*/}
cd -- "${file%/*}" || exit 0

ok=0 # highest exit code that still means "formatted output on stdout"
case "$base" in
*.c | *.h | *.cc | *.cpp | *.hpp | *.hh) cmd=(clang-format "--assume-filename=$base") ;;
*.rs)
  # rustfmt reading stdin doesn't know the crate's edition: take it from the
  # nearest Cargo.toml (cargo fmt would pass it the same way).
  edition=2021 d=$PWD
  while :; do
    if [ -f "$d/Cargo.toml" ]; then
      e=$(grep -m1 -oE '^[[:space:]]*edition[[:space:]]*=[[:space:]]*"[0-9]{4}"' "$d/Cargo.toml" | grep -oE '[0-9]{4}')
      [ -n "$e" ] && edition=$e
      break
    fi
    [ "$d" = / ] && break
    d=${d%/*} d=${d:-/}
  done
  cmd=(rustfmt --edition "$edition" --emit stdout)
  ;;
*.py) cmd=(ruff format --stdin-filename "$base" -) ;;
*.lua) cmd=(stylua --stdin-filepath "$base" -) ;;
*.nix) cmd=(alejandra -q -) ;;
*.sh | *.bash) cmd=(shfmt --filename "$base") ;;
*.toml) cmd=(taplo fmt --stdin-filepath "$base" -) ;;
*.R | *.r) cmd=(air format --stdin-file-path "$base") ;;
# rubocop exits 1 when offenses remain after autocorrection; the corrected
# source is still on stdout (--stderr sends everything else to stderr).
*.rb) cmd=(rubocop -a --stdin "$base" --stderr -f quiet) ok=1 ;;
*.ts | *.tsx | *.js | *.jsx | *.mjs | *.cjs | *.json) cmd=(biome format "--stdin-file-path=$base") ;;
*.yaml | *.yml | *.html | *.css | *.scss | *.md) cmd=(prettier --stdin-filepath "$base" --log-level warn) ;;
*.cmake | CMakeLists.txt) cmd=(gersemi -) ;;
*) exit 0 ;;
esac

exe=$(command -v "${cmd[0]}") || exit 0
tmp=$(mktemp) || exit 0
trap 'rm -f "$tmp"' EXIT
@runner@ claude-format-hook "$exe" "${cmd[@]:1}" <"$file" >"$tmp" 2>/dev/null
rc=$?
if [ "$rc" -le "$ok" ] && [ -s "$tmp" ] && ! cmp -s "$tmp" "$file"; then
  cat "$tmp" >"$file" # in place: keeps the file's inode, mode and owner
fi
exit 0
