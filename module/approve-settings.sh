#!@shell@
# shellcheck shell=bash disable=SC2239,SC2123
# claude-approve: approve a project's own Claude settings files, like `direnv allow`.
#
#   claude-approve             show this project's .claude/settings*.json, then approve them
#   claude-approve --revoke    remove the approvals for this project's files
#   claude-approve --check F   exit 0 if file F is approved exactly as it is now
#                              (used by the launcher and the startup notice)
#
# An approval covers one whole file: its path and a SHA-256 of its settings go in
# ~/.claude/approved-settings. Any change to the settings, such as a git pull or
# an edit, cancels the approval until you run this again; reformatting and added
# Bash(...) allow rules that match no ask rule don't (see sum below). There is no
# approving single settings.
#
# Claude can't approve anything: its Bash commands can't write to ~/.claude, and
# the managed policy denies its file tools that file and this command.
#
# A few keys can't be approved at all, because they run commands outside the
# sandbox or weaken it. A file containing one is refused (see `never` below).
#
# An approved file's permission rules apply. An allow rule that matches one of
# the ask rules exactly also removes that ask rule for the project (the launcher
# does this; see sandbox-guard.sh). Rules that would reach beyond the project are
# refused: defaultMode, additionalDirectories, file rules (Read, Edit, Write,
# MultiEdit, NotebookEdit) without a project-relative path, and WebFetch other
# than for one named host. Deny rules from the managed policy always apply.
# Hooks still have no effect: the managed policy accepts those only from itself.
set -u
PATH=@path@
store="$HOME/.claude/approved-settings"

never='["env", "apiKeyHelper", "statusLine", "subagentStatusLine", "otelHeadersHelper",
  "awsAuthRefresh", "awsCredentialExport", "gcpAuthRefresh", "fileSuggestion"]'
# Prints each key in $1 that can't be approved; "(unreadable)" if it isn't a JSON object.
forbidden() {
  jq -r --argjson never "$never" '
    def path_rule: test("^(Read|Edit|Write|MultiEdit|NotebookEdit)($|\\()");
    def arg: capture("^[^(]*(\\((?<a>.*)\\))?$").a // "";
    def outside: arg | . == "" or test("^[*]+$") or startswith("/") or startswith("~")
      or startswith("$") or test("(^|/)[.][.](/|$)");
    def wide_fetch: test("^WebFetch($|\\()") and (arg
      | test("^domain:[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$") | not);
    if type != "object" then "(not a JSON object)" else
      ((keys - (keys - $never))[]),
      ((.sandbox // {}) | if type != "object" then "sandbox" else
        ((keys - (keys - ["excludedCommands", "enableWeakerNestedSandbox"]))[] | "sandbox." + .),
        ((.network // {}) | if type != "object" then "sandbox.network" else
          (keys - ["allowedDomains"])[] | "sandbox.network." + . end)
      end),
      ((.permissions // {}) | if type != "object" then "permissions" else
        ((keys - (keys - ["defaultMode", "additionalDirectories"]))[] | "permissions." + .),
        ((.allow // []) | if type != "array" then "permissions.allow" else
          .[] | select(type != "string" or ((path_rule and outside) or wide_fetch))
          | "permissions.allow " + tojson end)
      end)
    end' "$1" 2>/dev/null || echo "(unreadable)"
}
# What an approval covers: the file's settings, minus Bash(...) allow rules that
# match no ask rule. Those only skip prompts for commands that still run in the
# sandbox, and Claude Code writes them here on every "don't ask again", so they
# shouldn't cancel the approval. An allow rule that matches an ask rule (which
# the launcher then drops) still counts. Unparseable files get no hash.
sum() {
  jq -cS --slurpfile a "@ask@" '
    if (.permissions | type) == "object" and (.permissions.allow | type) == "array" then
      .permissions.allow |= map(select(type == "string" and startswith("Bash(")
        and (. as $r | $a[0] | index($r)) == null | not))
      | if .permissions.allow == [] then del(.permissions.allow) else . end
      | if .permissions == {} then del(.permissions) else . end
    else . end' "$1" 2>/dev/null | sha256sum | cut -d' ' -f1
  [ "${PIPESTATUS[0]}" -eq 0 ]
}
approved() {
  local h
  [ -f "$1" ] && [ -r "$store" ] && [ -z "$(forbidden "$1")" ] && h=$(sum "$1") &&
    grep -qxF "$h  $1" "$store"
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
# paths: every settings file the launcher would look at, present or not, so
# approvals of deleted files can be dropped too. files: the ones to show.
paths=() files=()
for d in "${dirs[@]}"; do
  for f in "$d/.claude/settings.json" "$d/.claude/settings.local.json"; do
    case $f in *$'\n'*) echo "claude-approve: skipping a path with a newline in it" >&2 && continue ;; esac
    case " ${paths[*]-} " in *" $f "*) continue ;; esac
    paths+=("$f")
    [ -f "$f" ] && [ -s "$f" ] && files+=("$f")
  done
done

# Rewrites the list without this project's paths; with -a, adds its files as they are now.
save() {
  mkdir -p -- "$HOME/.claude" || exit 1
  tmp=$(mktemp "$store.XXXXXX") || exit 1
  {
    # Lines are "<64 hex digits>  <path>", so the path starts at column 67.
    if [ -r "$store" ]; then
      LIST=$(printf '%s\n' "${paths[@]}") awk '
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
  gone=()
  if [ -r "$store" ]; then
    for f in "${paths[@]}"; do
      if awk -v p="$f" 'substr($0, 67) == p { found = 1 } END { exit !found }' "$store"; then gone+=("$f"); fi
    done
  fi
  if [ "${#gone[@]}" -eq 0 ]; then
    echo "No approvals for this project."
    exit 0
  fi
  save
  printf 'Revoked: %s\n' "${gone[@]}"
  echo "Restart Claude for this to take effect."
  exit 0
fi
[ $# -eq 0 ] || {
  echo "usage: claude-approve [--revoke | --check FILE]" >&2
  exit 2
}
[ "${#files[@]}" -gt 0 ] || {
  echo "No .claude/settings.json or settings.local.json here or in the folders above."
  exit 0
}

# The answer is read from the terminal, so nothing piped in (and no `!` command
# in Claude, which has no terminal) can approve.
if ! { : </dev/tty; } 2>/dev/null; then
  echo "claude-approve: no terminal to ask on. Run it in your own terminal, not as a ! command in Claude." >&2
  exit 1
fi
# Joins lines with ", ".
commas() { awk 'NR > 1 { printf ", " } { printf "%s", $0 } END { if (NR) print "" }'; }

# Each file is copied once; what's shown, checked and recorded is that copy, so
# a change in the meantime can't slip into the approval.
snap=$(mktemp -d) || exit 1
trap 'rm -rf -- "$snap"' EXIT
bad=0 sums=()
for i in "${!files[@]}"; do
  f=${files[$i]}
  cp -- "$f" "$snap/$i" || exit 1
  sums[i]=$(sum "$snap/$i") || { echo "claude-approve: $f isn't valid JSON" >&2 && exit 1; }
  echo "=== $f$(approved "$f" && echo '  (already approved)')"
  # cat -v: a hostile file can't send escape sequences to your terminal.
  cat -v -- "$snap/$i"
  echo
  k=$(forbidden "$snap/$i")
  if [ -n "$k" ]; then
    echo "!!! Can't be approved, because it sets: $(echo "$k" | tr -cd '[:alnum:]._()*/:~" \n-' | commas)"
    bad=1
  fi
  skip=$(jq -r --slurpfile a "@ask@" '[.permissions.allow // [] | .[]? | strings] as $al
    | $a[0] - ($a[0] - $al) | .[]' "$snap/$i" 2>/dev/null | tr -cd '[:print:]\n' | commas)
  [ -z "$skip" ] || echo ">>> Claude stops asking before: $skip"
  if jq -e '.sandbox.network.allowedDomains | if type == "array" then any(. == "*") else . == "*" end' \
    "$snap/$i" >/dev/null 2>&1; then
    echo '>>> "*": Bash, WebFetch and WebSearch may reach ANY site from this project.'
  fi
done
if [ "$bad" = 1 ]; then
  echo "Nothing approved. Those settings run commands outside the sandbox, weaken it, or reach beyond the project; remove them first."
  exit 1
fi
echo "Their permission rules will apply. Hooks stay without effect, and the managed deny rules always apply."
printf 'Approve %s file(s) exactly as shown? [y/N] ' "${#files[@]}"
read -r answer </dev/tty || answer=
case $answer in
  y | Y | yes)
    save -a
    echo "Approved. Restart Claude in this project to load them. Any change to a file cancels its approval."
    ;;
  *) echo "Nothing approved." ;;
esac
