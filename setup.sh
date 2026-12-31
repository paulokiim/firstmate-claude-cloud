#!/usr/bin/env bash
# Instala o setup de usuário do Claude Code: regras globais (~/.claude/CLAUDE.md),
# permissões de git add/commit e o hook que aprova push de branch claude/*,
# os subagentes do roteamento de modelos (~/.claude/agents/) e o hook que recusa
# PR (pelo conector ou por `gh api` no Bash) sem veredito aprovado do no-mistakes.
# Instala também o Codex CLI; o login fica para cada sessão.
# Pode rodar várias vezes; o resultado é sempre o mesmo.
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
claude_dir="$HOME/.claude"
hook="$claude_dir/hooks/require-no-mistakes.sh"
settings="$claude_dir/settings.json"

command -v jq >/dev/null || { echo "setup.sh: jq não encontrado; instale jq e rode de novo" >&2; exit 1; }

mkdir -p "$claude_dir/hooks" "$claude_dir/agents"

# Instala um arquivo do repositório. Um arquivo diferente que já exista no destino
# (ex.: num computador pessoal) fica salvo ao lado como .bak.
install_file() {
  local src="$1" dest="$2"
  if [ -f "$dest" ] && ! cmp -s "$src" "$dest"; then
    cp "$dest" "$dest.bak"
  fi
  install -m 644 "$src" "$dest"
}

install_file "$repo_dir/claude/CLAUDE.md" "$claude_dir/CLAUDE.md"
# Só os agentes com estes nomes; outros agentes do usuário ficam como estão.
for agent in "$repo_dir"/claude/agents/*.md; do
  install_file "$agent" "$claude_dir/agents/$(basename "$agent")"
done
install -m 755 "$repo_dir/claude/hooks/require-no-mistakes.sh" "$hook"

# Commit e push de branch de trabalho liberados sem prompt. `git add` e `git commit` entram como
# allow; o push passa por um hook que aprova só `git push [-u] origin <branch>` exato (um `*` no
# allow deixaria passar --force, --delete, --mirror, refspec para main etc.). Merge, deploy e
# qualquer outro push seguem o fluxo normal de permissões.
allow_rules='["Bash(git add:*)","Bash(git commit:*)"]'
push_hook="$claude_dir/hooks/allow-branch-push.sh"
install -m 755 "$repo_dir/claude/hooks/allow-branch-push.sh" "$push_hook"

[ -s "$settings" ] || echo '{}' > "$settings"
jq -e 'type == "object"' "$settings" >/dev/null 2>&1 \
  || { echo "setup.sh: $settings não é um objeto JSON válido; corrija ou apague o arquivo e rode de novo" >&2; exit 1; }
tmp="$(mktemp "$settings.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
# Registra cada hook uma vez só, preservando o resto do settings.json:
# tira só o comando do hook de onde ele estiver e acrescenta uma entrada nova.
if ! jq --arg cmd "$hook" --arg pushcmd "$push_hook" --argjson allow "$allow_rules" '
  def register($cmd; $matcher):
    .hooks.PreToolUse = (
      ((.hooks.PreToolUse // [])
        | map(if (.hooks | type) == "array" and any(.hooks[]; .command == $cmd)
              then (.hooks |= map(select(.command != $cmd))) | select(.hooks | length > 0)
              else . end))
      + [{matcher: $matcher, hooks: [{type: "command", command: $cmd}]}]);
  .permissions = (.permissions // {})
  | .permissions.allow = ((.permissions.allow // []) + ($allow - (.permissions.allow // [])))
  | .hooks = (.hooks // {})
  | register($cmd; "Bash|mcp__github__create_pull_request")
  | register($pushcmd; "Bash")' \
  "$settings" > "$tmp"; then
  echo "setup.sh: não consegui registrar os hooks em $settings (formato inesperado em hooks.PreToolUse)" >&2
  exit 1
fi
mv "$tmp" "$settings"

echo "setup.sh: CLAUDE.md, agentes e hook do no-mistakes e hook de push de branch claude/* instalados em $claude_dir"

# Codex CLI, usado pelo plugin openai/codex-plugin-cc e direto pelo shell. O plugin não é instalado
# aqui: ele vem da conta claude.ai, e uma segunda cópia esconderia a da conta. O login fica para
# cada sessão. Uma falha só avisa (a sessão precisa subir mesmo sem o Codex), e o tempo é limitado
# para o setup caber nos ~5 minutos da nuvem.
limited() {
  local secs="$1"
  shift
  if command -v timeout >/dev/null; then timeout -k 10 "$secs" "$@" </dev/null; else "$@" </dev/null; fi
}
# `codex --version` e não `command -v`: uma instalação interrompida deixa o comando quebrado.
if limited 20 codex --version >/dev/null 2>&1; then
  echo "setup.sh: Codex CLI já instalado"
elif limited 180 npm install -g --no-audit --no-fund @openai/codex; then
  echo "setup.sh: Codex CLI instalado"
else
  echo "setup.sh: aviso: não instalei o Codex CLI; na sessão, rode: npm install -g @openai/codex" >&2
fi
