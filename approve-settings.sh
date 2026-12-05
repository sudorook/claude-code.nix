#!@shell@
# shellcheck shell=bash disable=SC2239,SC2123
# claude-approve: approve a project's own Claude settings files, like `direnv allow`.
#
#   claude-approve             show this project's .claude/settings*.json, then approve them
#   claude-approve --revoke    remove the approvals for this project's files
#   claude-approve --check F   exit 0 if file F is approved exactly as it is now
#                              (used by the launcher and the startup notice)
#
# An approval covers one whole file with its exact contents: its path and SHA-256
# go in ~/.claude/approved-settings. Any change to the file, such as a git pull or
# an edit, cancels the approval until you run this again. There is no approving
# single settings.
#
# Claude can't approve anything: its Bash commands can't write to ~/.claude, and
# the managed policy denies its file tools that file and this command.
#
# A few keys can't be approved at all, because they run commands outside the
# sandbox or weaken it. A file containing one is refused (see `never` below).
# Permission rules and hooks in an approved file still have no effect: the
# managed policy accepts those only from itself.
set -u
PATH=@path@
store="$HOME/.claude/approved-settings"

never='["env", "apiKeyHelper", "statusLine", "subagentStatusLine", "otelHeadersHelper",
  "awsAuthRefresh", "awsCredentialExport", "gcpAuthRefresh", "fileSuggestion"]'
# Prints each key in $1 that can't be approved; "(unreadable)" if it isn't a JSON object.
forbidden() {
  jq -r --argjson never "$never" '
    if type != "object" then "(not a JSON object)" else
      ((keys - (keys - $never))[]),
      ((.sandbox // {}) | if type != "object" then "sandbox" else
        ((keys - (keys - ["excludedCommands", "enableWeakerNestedSandbox"]))[] | "sandbox." + .),
        ((.network // {}) | if type != "object" then "sandbox.network" else
          (keys - ["allowedDomains"])[] | "sandbox.network." + . end)
      end)
    end' "$1" 2>/dev/null || echo "(unreadable)"
}
sum() { sha256sum <"$1" | cut -d' ' -f1; }
approved() {
  [ -f "$1" ] && [ -r "$store" ] && [ -z "$(forbidden "$1")" ] &&
    grep -qxF "$(sum "$1")  $1" "$store"
}

if [ "${1:-}" = --check ]; then
  [ $# -eq 2 ] && approved "$2"
  exit
fi

# The files the launcher looks at: every folder from here up, stopping below
# your home folder, plus the main checkout of a linked worktree.
dirs=()
d=$(pwd -P) || exit 1
home=$(realpath -- "$HOME") || exit 1
while :; do
  [ "$d" = "$home" ] || dirs+=("$d")
  [ "$d" = / ] && break
  d=$(dirname -- "$d")
done
if c=$(git -c core.fsmonitor=false rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
  c=$(dirname -- "$c")
  [ "$c" = "$home" ] || dirs+=("$c")
fi
files=()
for d in "${dirs[@]}"; do
  for f in "$d/.claude/settings.json" "$d/.claude/settings.local.json"; do
    [ -f "$f" ] && [ -s "$f" ] || continue
    case $f in *$'\n'*) echo "claude-approve: skipping a path with a newline in it" >&2 && continue ;; esac
    case " ${files[*]-} " in *" $f "*) continue ;; esac
    files+=("$f")
  done
done
[ "${#files[@]}" -gt 0 ] || {
  echo "No .claude/settings.json or settings.local.json here or in the folders above."
  exit 0
}

# Rewrites the list without this project's files; with -a, adds them as they are now.
save() {
  mkdir -p -- "$HOME/.claude" || exit 1
  tmp=$(mktemp "$store.XXXXXX") || exit 1
  {
    # Lines are "<64 hex digits>  <path>", so the path starts at column 67.
    if [ -r "$store" ]; then
      LIST=$(printf '%s\n' "${files[@]}") awk '
        BEGIN { n = split(ENVIRON["LIST"], f, "\n"); for (i = 1; i <= n; i++) skip[f[i]] = 1 }
        !(substr($0, 67) in skip)' "$store"
    fi
    if [ "${1:-}" = -a ]; then
      for i in "${!files[@]}"; do printf '%s  %s\n' "${sums[$i]}" "${files[$i]}"; done
    fi
  } >"$tmp"
  chmod 600 "$tmp" && mv -f -- "$tmp" "$store"
}

if [ "${1:-}" = --revoke ]; then
  save
  printf 'Revoked: %s\n' "${files[@]}"
  echo "Restart Claude for this to take effect."
  exit 0
fi
[ $# -eq 0 ] || {
  echo "usage: claude-approve [--revoke | --check FILE]" >&2
  exit 2
}

# Each file is copied once; what's shown, checked and recorded is that copy, so
# a change in the meantime can't slip into the approval.
snap=$(mktemp -d) || exit 1
trap 'rm -rf -- "$snap"' EXIT
bad=0 sums=()
for i in "${!files[@]}"; do
  f=${files[$i]}
  cp -- "$f" "$snap/$i" || exit 1
  sums[i]=$(sum "$snap/$i")
  echo "=== $f$(approved "$f" && echo '  (already approved)')"
  # cat -v: a hostile file can't send escape sequences to your terminal.
  cat -v -- "$snap/$i"
  echo
  k=$(forbidden "$snap/$i")
  if [ -n "$k" ]; then
    echo "!!! Can't be approved, because it sets: $(echo "$k" | tr -cd '[:alnum:]._() \n-' | paste -sd' ')"
    bad=1
  fi
done
if [ "$bad" = 1 ]; then
  echo "Nothing approved. Those keys run commands outside the sandbox or weaken it; remove them first."
  exit 1
fi
echo "Permission rules and hooks in these files stay without effect; the managed policy overrides them."
printf 'Approve %s file(s) exactly as shown? [y/N] ' "${#files[@]}"
read -r answer </dev/tty || answer=
case $answer in
  y | Y | yes)
    save -a
    echo "Approved. Restart Claude in this project to load them. Any change to a file cancels its approval."
    ;;
  *) echo "Nothing approved." ;;
esac
