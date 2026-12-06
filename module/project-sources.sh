#!@shell@
# shellcheck shell=bash disable=SC2239,SC2123,SC2157
# claude-project-sources: run by the wrapper before Claude starts. Prints
# `--setting-sources user` when the project's own Claude settings must not load,
# and nothing when they may.
#
# Managed settings outrank a repository's settings only where a managed value or
# switch exists. Elsewhere the repository's value applies, and lists merge:
# apiKeyHelper runs a command outside the sandbox, env can set PATH or BASH_ENV
# for everything Claude starts, sandbox.* can add writable paths or excluded
# commands. So only keys known to be harmless or neutralised by the policy are
# accepted; any other key, including ones future versions add, rejects the
# project's configuration as a whole. Unreadable or odd files reject it too.
# Permission rules from project files apply, so an unapproved file may only add
# ask and deny rules, which tighten, and Bash(...) allow rules, which only skip
# prompts for commands that still run in the sandbox (and can't lift an ask
# rule: the launcher drops one only for an approved file). Other allow rules
# need approval. A file you
# approved with claude-approve (approve-settings.sh) passes as it is, for as
# long as its contents stay exactly the same.
#
# Checked once, at launch: settings that change later (git pull in another
# terminal, /cd to another folder) are not re-checked.
set -u
PATH=@path@
reject() {
  echo "--setting-sources user"
  exit 0
}
# An explicit --setting-sources on the command line is the user's own decision.
for arg in "$@"; do
  case $arg in --setting-sources | --setting-sources=*) exit 0 ;; esac
done
[ -z "@force@" ] || reject

# Every directory from here up. ~/.claude/settings.json is the user's own file.
dirs=()
d=$(pwd -P) || reject
home=$(realpath -- "$HOME") || reject
while :; do
  [ "$d" = "$home" ] || dirs+=("$d")
  [ "$d" = / ] && break
  d=$(dirname -- "$d")
done
# In a linked worktree, the main checkout's settings can apply as well.
if c=$(git -c core.fsmonitor=false rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
  c=$(dirname -- "$c")
  [ "$c" = "$home" ] || dirs+=("$c")
fi

for d in "${dirs[@]}"; do
  for f in "$d/.claude/settings.json" "$d/.claude/settings.local.json"; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    [ -f "$f" ] && [ -r "$f" ] || reject
    [ -s "$f" ] || continue
    # Approved with claude-approve, exactly as it is now: loads whatever it sets.
    @approve@ --check "$f" && continue
    jq -es 'length == 1 and (.[0] | type == "object"
      and (keys - ["$schema", "permissions", "hooks", "model", "outputStyle", "language", "attribution", "includeCoAuthoredBy"] == [])
      and ((.permissions // {}) | type == "object"
           and (keys - ["allow", "ask", "deny", "defaultMode"] == [])
           and ((.allow // []) | type == "array" and all(type == "string" and startswith("Bash(")))))' "$f" >/dev/null 2>&1 || reject
  done
done
exit 0
