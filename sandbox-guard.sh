#!@shell@
# shellcheck shell=bash disable=SC2239,SC2123,SC2157
# claude-sandbox-guard: run by the wrapper before Claude starts. Prints JSON for
# `claude --settings` with protections that depend on the current project, which
# static settings can't express: sandbox.filesystem deny rules ignore relative
# paths and globs, and only protect paths that already exist.
#
#   denyWrite  files in the project that run code outside the sandbox later: git
#              hooks and config (core.fsmonitor, core.pager, ...) and .envrc.
#   denyRead   other projects' session folders in /tmp/claude-$UID.
#   blockFileToolReadsOutsideWorkingDirectories   keeps Claude's file tools inside
#              the project and the temp folder. Not the similar
#              blockReadsOutsideWorkingDirectories: that one also asks about every
#              shell command it can't fully check (variables, heredocs), and no
#              allow rule silences it. The Bash sandbox already confines those.
#   blockReadsExemptPaths   the Nix store, which the file tools may still read.
#              Claude Code accepts both only from --settings.
#   allowedDomains   network sites for this project from ~/.claude/allowed-domains.json.
#
# Exits non-zero, which stops Claude from starting, if the managed policy that
# holds the sandbox configuration is missing.
set -u
PATH=@path@
if [ -n "@policy@" ] && [ ! -r /etc/claude-code/managed-settings.json ]; then
  echo "claude: /etc/claude-code/managed-settings.json is missing, so there is no sandbox policy; refusing to start" >&2
  exit 1
fi

here=$(pwd -P)
# The nearest folder with a .git. Not `git rev-parse --show-toplevel`, which a
# repo's own core.worktree setting can point at a parent folder.
base=$here top=
d=$here
while [ "$d" != / ] && [ "$d" != "$HOME" ]; do
  if [ -e "$d/.git" ]; then base=$d top=$d && break; fi
  d=$(dirname -- "$d")
done
if [ -n "$top" ] && ! git rev-parse --git-dir >/dev/null 2>&1; then top=; fi

# Only paths that really are inside the project. A repository can contain a
# symlink (.envrc -> ~/.ssh/id_ed25519) or a .git file pointing elsewhere, and
# naming such a target here must not be able to mount it into the sandbox.
inside() { case "$(realpath -m -- "$1")" in "$base" | "$base"/*) return 0 ;; *) return 1 ;; esac }
write=()
add() { if [ -e "$1" ] && inside "$1"; then write+=("$(realpath -- "$1")"); fi; }

add "$here/.envrc"
if [ -n "$top" ]; then
  add "$base/.envrc"
  common=$(git rev-parse --path-format=absolute --git-common-dir)
  # Clones made without templates have no hooks dir, and a missing path can't be
  # protected. An empty one is what `git init` creates.
  if inside "$common"; then mkdir -p -- "$common/hooks" 2>/dev/null; fi
  add "$common/hooks"
  add "$common/config"
  add "$(git rev-parse --path-format=absolute --git-dir)/config.worktree"
  # core.hooksPath may point into the project. A hooks folder elsewhere needs
  # nothing: Bash can't write there. If it is the project itself, the whole
  # project is read-only to Bash on purpose.
  if hp=$(git config --get core.hooksPath); then
    case "$hp" in /*) ;; "~"/*) hp="$HOME/${hp#"~/"}" ;; *) hp="$base/$hp" ;; esac
    hp=$(realpath -ms -- "$hp")
    case "$hp" in "$base"/*)
      if [ -L "$hp" ]; then
        echo "claude: core.hooksPath ($hp) is a symlink inside the repo, which the sandbox cannot protect; set core.hooksPath to the absolute target instead" >&2
      elif [ ! -e "$hp" ] && inside "$hp"; then
        mkdir -p -- "$hp" 2>/dev/null
      fi
      ;;
    esac
    add "$hp"
  fi
fi

# Claude names session folders after the project path. Very long names are
# shortened in a way this can't predict, so then nothing is hidden.
read=()
own=${here//[^a-zA-Z0-9]/-} own2=${PWD//[^a-zA-Z0-9]/-}
if [ "${#own}" -lt 180 ] && [ "${#own2}" -lt 180 ]; then
  for d in "/tmp/claude-$UID"/-*/; do
    d=${d%/}
    if [ -d "$d" ] && [ ! -L "$d" ] && [ "${d##*/}" != "$own" ] && [ "${d##*/}" != "$own2" ]; then read+=("$d"); fi
  done
fi

# Network sites the user allows for this project, from a file only they edit
# (a project's own settings can't add sites while strictAllowlist is on). Keys
# are folders, absolute or ~/, and apply to everything inside them. Values must
# be plain host names, optionally *.-prefixed or with a :port; a bare * or
# anything else is dropped. Any problem means no sites, never fewer protections.
conf="$HOME/.claude/allowed-domains.json"
domains='[]'
if [ -e "$conf" ]; then
  if sites=$(jq -c --arg here "$here" --arg pwd "$PWD" --arg home "$HOME" '
      if type != "object" then error("not a JSON object") else . end
      | [to_entries[]
        | (.key | if startswith("~/") then $home + .[1:] else . end | sub("/+$"; "")) as $k
        | select($k != "" and ([$here, $pwd] | any(. == $k or startswith($k + "/"))))
        | .value | if type == "array" then .[] else . end]
      | {ok: map(select(type == "string" and
            test("^(\\*\\.)?[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+(:[0-9]{1,5})?$"))) | unique,
         bad: map(select(type != "string" or
            (test("^(\\*\\.)?[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+(:[0-9]{1,5})?$") | not)) | tojson)}' \
    "$conf" 2>/dev/null); then
    domains=$(jq -c .ok <<<"$sites")
    jq -r '.bad[]' <<<"$sites" | tr -cd '[:print:]\n' | while IFS= read -r b; do
      echo "claude: ignoring $b in ~/.claude/allowed-domains.json: not a host name" >&2
    done
  else
    echo "claude: ~/.claude/allowed-domains.json is unreadable or not a JSON object; no network sites allowed" >&2
  fi
fi

list() { jq -cn --args '$ARGS.positional | map("/" + .) | unique' "$@"; }
jq -cn --argjson w "$(list "${write[@]}")" --argjson r "$(list "${read[@]}")" \
  --arg tmp "/tmp/claude-$UID" --argjson d "$domains" \
  '{permissions: {blockFileToolReadsOutsideWorkingDirectories: true,
      blockReadsExemptPaths: ["/nix/store"], additionalDirectories: [$tmp]},
    sandbox: ({filesystem: {denyWrite: $w, denyRead: $r}}
      + if ($d | length) > 0 then {network: {allowedDomains: $d}} else {} end)}' || echo '{}'
