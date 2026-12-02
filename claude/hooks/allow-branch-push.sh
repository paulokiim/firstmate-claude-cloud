#!/usr/bin/env bash
# Hook PreToolUse (Bash): aprova sem prompt só `git push [-u] origin <branch>` de uma
# branch de trabalho. Qualquer outro comando segue o fluxo normal de permissões.
# Só branches de trabalho com prefixo claude/ (HEAD, main, tags e branches alheias ficam de fora).
# Aceita exatamente um nome de branch simples: sem flags extras, refspec (:), +,
# main/master, nem encadeamento de comandos. Force, delete, mirror e afins nunca casam.
set -uo pipefail
command -v jq >/dev/null 2>&1 || exit 0
cmd=$(jq -r '.tool_input.command // empty')
if [[ "$cmd" =~ ^git\ push\ (-u\ |--set-upstream\ )?origin\ (claude/[A-Za-z0-9][A-Za-z0-9._/-]*)$ ]]; then
  branch="${BASH_REMATCH[2]}"
  case "$branch" in main|master|*/main|*/master|*..*|*//*|*/|*.lock) exit 0 ;; esac
  jq -n '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"allow",permissionDecisionReason:"push de branch de trabalho pré-autorizado (firstmate-claude-cloud)"}}'
fi
exit 0
