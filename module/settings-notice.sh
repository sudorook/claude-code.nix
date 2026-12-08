#!@shell@
# shellcheck shell=bash disable=SC2239,SC2123,SC2088
# claude-settings-notice: SessionStart hook that reports a project's own
# Claude settings, so nothing a repository configures goes unnoticed.
#
# The wrapper decides before launch (project-sources.sh). If the project sets
# anything the managed policy can't neutralize, its configuration is rejected as
# a whole (CLAUDE_IGNORE_PROJECT_SETTINGS=1) and listed here. Otherwise it loads,
# and this reports which keys the policy overrides. Keys that turn up in effect
# although they should have been rejected are flagged loudest.
#
# Shows a warning in the session (systemMessage) and tells Claude
# (additionalContext). Reads key names only, reduced to a safe character set:
# nothing from the files runs or reaches the terminal verbatim. Exits 0.
set -u
PATH=@path@
ignoring=${CLAUDE_IGNORE_PROJECT_SETTINGS:-}

dirs=("$PWD")
if top=$(git -c core.fsmonitor=false rev-parse --show-toplevel 2>/dev/null) && [ "$top" != "$PWD" ]; then
  dirs+=("$top")
fi
short() { case $1 in "$HOME"/*) printf '~/%s' "${1#"$HOME"/}" ;; *) printf '%s' "$1" ;; esac }
clean() { tr -cd '[:alnum:] ._()\n-'; }

# Neutralized by the managed policy.
overridden=" sandbox.enabled sandbox.allowUnsandboxedCommands sandbox.failIfUnavailable
  sandbox.network.strictAllowlist hooks permissions.defaultMode "
# Not neutralized: should have been rejected at launch.
dangerous=" env apiKeyHelper statusLine subagentStatusLine otelHeadersHelper awsAuthRefresh
  awsCredentialExport gcpAuthRefresh fileSuggestion sandbox permissions.additionalDirectories
  enabledMcpjsonServers enableAllProjectMcpServers "

over=() live=() danger=() ignored=() approved=()
for d in "${dirs[@]}"; do
  for f in "$d/.claude/settings.json" "$d/.claude/settings.local.json"; do
    [ -f "$f" ] && [ -s "$f" ] || continue
    keys=$(jq -r 'if type != "object" then "(not-a-JSON-object)" else
        [paths(type != "object") | map(select(type == "string"))
          | if (.[0] == "sandbox" or .[0] == "permissions") then .[0:3] else .[0:1] end
          | map(tostring) | join(".")] | unique | .[] end' "$f" 2>/dev/null || echo "(unparseable)")
    keys=$(printf '%s\n' "$keys" | clean | tr ' ' '\n' | sed '/^$/d' | sort -u)
    src=$(short "$f")
    ok=
    if @approve@ --check "$f"; then ok=1 && approved+=("$src"); fi
    if [ -n "$ignoring" ]; then
      ignored+=("$src: $(echo "$keys" | paste -sd' ')")
      continue
    fi
    while IFS= read -r k; do
      [ -n "$k" ] || continue
      top=${k%%.*}
      case "$overridden" in *[[:space:]]"$k"[[:space:]]* | *[[:space:]]"$top"[[:space:]]*)
        over+=("$k") && continue
        ;;
      esac
      case "$dangerous" in *[[:space:]]"$k"[[:space:]]* | *[[:space:]]"$top"[[:space:]]*)
        [ -n "$ok" ] || { danger+=("$k ($src)") && continue; }
        ;;
      esac
      live+=("$k")
    done <<<"$keys"
  done
  # Content gated on the project source: loads in the default design.
  for k in skills commands agents; do
    [ -d "$d/.claude/$k" ] || continue
    names=$(find "$d/.claude/$k" -mindepth 1 -maxdepth 1 \( -type d -o -name '*.md' \) -printf '%f\n' 2>/dev/null |
      sed 's/\.md$//' | sort | head -20 | tr '\n' ' ' | clean)
    [ -n "${names// /}" ] || continue
    [ -n "$ignoring" ] && ignored+=("$(short "$d")/.claude/$k: $names")
  done
done

uniq_join() { printf '%s\n' "$@" | sort -u | paste -sd'|' | sed 's/|/, /g'; }
msg="" ctx=""
if [ -n "$ignoring" ] && [ "${#ignored[@]}" -gt 0 ]; then
  list=$(printf '  - %s\n' "${ignored[@]}")
  what="settings"
  case "$list" in *sandbox*) what="settings, including SANDBOX settings" ;; esac
  msg="⚠⚠ REJECTED this project's Claude $what:
$list
None of it is in effect, and the project's skills, commands, agents and CLAUDE.md didn't load either.
To use them: run   claude-approve   in this folder in your own terminal (not in Claude), review the files
it shows, approve them, and restart Claude. Any later change to a file cancels its approval.
For this one session only, without approving:   claude --setting-sources user,project,local
Trusting the folder is separate: it lets Claude Code open the project, but doesn't lift this check."
  ctx="Project Claude configuration exists but was NOT loaded (Claude Code started with --setting-sources user by the user's NixOS configuration):
$list
If the user expects any of it to be in effect, tell them it was ignored and why."
elif [ -z "$ignoring" ] && { [ "${#over[@]}" -gt 0 ] || [ "${#danger[@]}" -gt 0 ] || [ "${#live[@]}" -gt 0 ]; }; then
  if [ "${#danger[@]}" -gt 0 ]; then
    msg="⚠⚠ This project's settings set values the managed policy CANNOT override, now IN EFFECT: $(uniq_join "${danger[@]}"). They loaded because Claude was started with --setting-sources, or because the files changed after launch. Such settings can run commands outside the sandbox: review .claude/settings*.json before continuing."
  fi
  if [ "${#over[@]}" -gt 0 ]; then
    msg="${msg:+$msg
}⚠ Project settings overridden by the managed policy (not in effect): $(uniq_join "${over[@]}").
To use one, add it to managed-settings.json in your Claude Code NixOS module and rebuild. Trusting the folder doesn't make it apply."
  fi
  if [ "${#live[@]}" -gt 0 ]; then
    msg="${msg:+$msg
}Project settings in effect: $(uniq_join "${live[@]}")."
  fi
  if [ "${#approved[@]}" -gt 0 ]; then
    msg="${msg:+$msg
}Approved with claude-approve: $(uniq_join "${approved[@]}")."
  fi
  ctx="This project has its own .claude/settings*.json. /etc/claude-code/managed-settings.json (the user's NixOS policy) outranks it.
$msg
If the user expects an overridden project setting (a hook, a sandbox change) to apply, tell them the managed policy overrides it. The project's permission rules do apply, but never against the policy's deny rules."
fi

# Network sites the launcher allowed, from ~/.claude/allowed-domains.json and
# approved project settings.
sites=$(printf '%s' "${CLAUDE_ALLOWED_DOMAINS:-}" | tr -cd '[:alnum:] .*:-' | tr -s ' ')
sites=${sites# } sites=${sites% }
if [ "$sites" = "*" ]; then
  msg="${msg:+$msg
}⚠ Network OPEN in this project: Bash may reach any public site (through the local proxy), and WebFetch and WebSearch don't ask."
  ctx="${ctx:+$ctx
}Bash commands may reach any public site over HTTP(S), through a local proxy that blocks private and local addresses. WebFetch and WebSearch are allowed without asking. The user opened this project with \"*\" in ~/.claude/allowed-domains.json or in approved project settings."
elif [ -n "$sites" ]; then
  msg="${msg:+$msg
}Network allowed in this project: ${sites// /, }"
  ctx="${ctx:+$ctx
}Bash commands may reach these sites and no others: ${sites// /, }. They come from ~/.claude/allowed-domains.json or from project settings the user approved with claude-approve; to change them, the user edits one of those and restarts Claude."
fi

# Ask rules the launcher dropped because an approved project file allows them.
skipped=$(printf '%s' "${CLAUDE_ASK_SKIPPED:-}" | tr -cd '[:print:]')
if [ -n "$skipped" ]; then
  msg="${msg:+$msg
}Allowed in this project without asking: $skipped"
  ctx="${ctx:+$ctx
}The user's approved project settings allow these without a prompt, although they ask everywhere else: $skipped."
fi
[ -n "$msg" ] || exit 0

jq -n --arg m "$msg" --arg c "$ctx" \
  '{systemMessage: $m, hookSpecificOutput: {hookEventName: "SessionStart", additionalContext: $c}}'
exit 0
