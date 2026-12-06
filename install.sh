#!/usr/bin/env bash
# Copy this repository's user configuration into ~/.claude.
#
#   ./install.sh             install or update. Changes nothing the repo doesn't ship.
#   ./install.sh --reset     also make ~/.claude's configuration match the repo
#                            exactly: config the repo doesn't ship is moved out.
#   --dry-run                only show what would change
#   -y, --yes                don't ask before a reset
#
# Nothing is deleted. Every file that is replaced or removed is moved to
# ~/.claude-backups/<date-time>/ first, under the same relative path.
#
# Run it in your own terminal, not from inside Claude: Claude's Bash can't write
# to ~/.claude. Restart Claude afterwards.
#
# Never touched: credentials, transcripts and memory (projects/), history,
# sessions, todos, plugin caches (plugins/), skills synced from your claude.ai
# account (skills/synced/), hidden files such as skills/.trash,
# ~/.claude/approved-settings, ~/.claude/allowed-domains.json, and anything
# else not listed below.
set -euo pipefail

# What the repo ships. A folder is managed file by file: install adds and
# updates files in it, and --reset moves out files the repo doesn't have.
# CLAUDE.md comes from user/CLAUDE.md (a CLAUDE.md at the repo root would be
# this project's own instructions).
managed=(settings.json CLAUDE.md themes marketplace skills)
# Configuration the repo doesn't ship; --reset moves these out.
extra=(settings.local.json keybindings.json commands agents hooks
  output-styles rules workflows routines)

reset=0 dry=0 yes=0
for a in "$@"; do
  case $a in
  --reset) reset=1 ;;
  --dry-run) dry=1 ;;
  -y | --yes) yes=1 ;;
  *) echo "usage: $0 [--reset] [--dry-run] [--yes]" >&2 && exit 2 ;;
  esac
done

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
dest=${CLAUDE_CONFIG_DIR:-$HOME/.claude}
backup="$HOME/.claude-backups/$(date +%Y%m%d-%H%M%S)"

# Stage the files as they should be in ~/.claude.
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
jq --arg m "$dest/marketplace" '.extraKnownMarketplaces.local-plugins.source.path = $m' \
  "$repo/settings.json" >"$stage/settings.json"
cp -- "$repo/user/CLAUDE.md" "$stage/CLAUDE.md"
for d in themes marketplace skills; do
  if [ -d "$repo/$d" ]; then
    cp -R -- "$repo/$d" "$stage/$d"
  else
    echo "note: the repo has no $d/; leaving ~/.claude/$d as it is" >&2
  fi
done

# Plan: "copy <path>" (new or changed) and "move <path>" (to the backup).
plan=()
while IFS= read -r -d '' f; do
  f=${f#./}
  cmp -s -- "$stage/$f" "$dest/$f" || plan+=("copy $f")
done < <(cd "$stage" && find . -type f -print0 | sort -z)
if [ "$reset" = 1 ]; then
  for m in "${managed[@]}"; do
    [ -d "$stage/$m" ] && [ -d "$dest/$m" ] || continue
    while IFS= read -r -d '' f; do
      f=${f#./}
      [ -e "$stage/$m/$f" ] || plan+=("move $m/$f")
    # Hidden entries (skills/.trash) and synced/ (skills from your claude.ai
    # account) belong to Claude Code itself, not to this configuration.
    done < <(cd "$dest/$m" && find . -mindepth 1 \( -name '.*' -o -path ./synced \) -prune -o \
      \( -type f -o -type l \) -print0 | sort -z)
  done
  for e in "${extra[@]}"; do
    [ -e "$dest/$e" ] || [ -L "$dest/$e" ] && plan+=("move $e")
  done
fi

if [ "${#plan[@]}" -eq 0 ]; then
  echo "$dest already matches the repo."
  exit 0
fi
for p in "${plan[@]}"; do
  case $p in
  copy*) [ -e "$dest/${p#copy }" ] && echo "  update  ${p#copy }" || echo "  add     ${p#copy }" ;;
  move*) echo "  remove  ${p#move }   (to the backup)" ;;
  esac
done
[ "$dry" = 0 ] || exit 0
if [ "$reset" = 1 ] && [ "$yes" = 0 ]; then
  printf 'Apply these changes to %s? [y/N] ' "$dest"
  read -r answer </dev/tty || answer=
  case $answer in y | Y | yes) ;; *) echo "Nothing changed." && exit 1 ;; esac
fi

save() { # move ~/.claude/$1 into the backup
  mkdir -p -- "$backup/$(dirname -- "$1")"
  mv -- "$dest/$1" "$backup/$1"
}
mkdir -p -- "$dest"
for p in "${plan[@]}"; do
  f=${p#* }
  case $p in
  copy*)
    if [ -e "$dest/$f" ] || [ -L "$dest/$f" ]; then save "$f"; fi
    mkdir -p -- "$dest/$(dirname -- "$f")"
    cp -- "$stage/$f" "$dest/$f"
    ;;
  move*) save "$f" ;;
  esac
done
# Folders a reset emptied.
if [ "$reset" = 1 ]; then
  for m in "${managed[@]}"; do
    [ -d "$dest/$m" ] && find "$dest/$m" -mindepth 1 -type d -empty -delete
  done
fi
[ -d "$backup" ] && echo "Replaced and removed files are in $backup"
echo "Done. Restart Claude to load the changes."
