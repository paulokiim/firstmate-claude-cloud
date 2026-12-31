#!/usr/bin/env bash
# Roda o setup.sh num $HOME temporário e confere o resultado.
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail() { echo "FALHOU: $*" >&2; exit 1; }

tmpdirs=()
cleanup() { [ "${#tmpdirs[@]}" -eq 0 ] || rm -rf "${tmpdirs[@]}"; }
trap cleanup EXIT
mk() { tmpdirs+=("$(mktemp -d)"); }
mk; home="${tmpdirs[-1]}"
# Sem rede: npm e codex são substituídos por scripts que anotam as chamadas. O `codex` só responde
# depois que o `npm` o "instala". A instalação real é coberta por codex_e2e_test.sh.
mk; export STUB="${tmpdirs[-1]}"
mkdir -p "$STUB/bin"
cat > "$STUB/bin/npm" <<'SH'
#!/bin/sh
echo "npm $*" >> "$STUB/log"
[ -f "$STUB/npm.fail" ] && exit 1
touch "$STUB/codex.ok"
SH
cat > "$STUB/bin/codex" <<'SH'
#!/bin/sh
[ -f "$STUB/codex.ok" ] || exit 127
SH
chmod +x "$STUB/bin/"*
PATH="$STUB/bin:$PATH"
hook="$home/.claude/hooks/require-no-mistakes.sh"
settings="$home/.claude/settings.json"

# settings.json com conteúdo do usuário e um CLAUDE.md pessoal já existentes.
mkdir -p "$home/.claude"
echo '{"model":"x","permissions":{"allow":["Bash(ls:*)"],"deny":["Bash(rm -rf:*)"]},"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"/outro.sh"}]}]}}' > "$settings"
echo "pessoal" > "$home/.claude/CLAUDE.md"
# Um Explore pessoal (mesmo nome de um agente do repo) e um agente só do usuário.
mkdir -p "$home/.claude/agents"
echo "explore pessoal" > "$home/.claude/agents/Explore.md"
echo "meu agente" > "$home/.claude/agents/meu.md"

HOME="$home" bash "$repo_dir/setup.sh" >/dev/null
HOME="$home" bash "$repo_dir/setup.sh" >/dev/null

# Codex CLI instalado uma vez só nas duas rodadas.
[ "$(cat "$STUB/log")" = "npm install -g --no-audit --no-fund @openai/codex" ] || fail "Codex CLI não foi instalado exatamente uma vez"
# O plugin vem da conta claude.ai: o setup não instala uma segunda cópia.
! grep -q codex "$settings" || fail "setup mexeu em plugin do Codex no settings.json"

cmp -s "$repo_dir/claude/CLAUDE.md" "$home/.claude/CLAUDE.md" || fail "CLAUDE.md não foi instalado"
[ "$(cat "$home/.claude/CLAUDE.md.bak")" = "pessoal" ] || fail "CLAUDE.md anterior não foi preservado"
# Roteamento de modelos: cada agente instalado com o modelo da tabela do Paulo.
model_of() { sed -n '2,/^---$/s/^model: *//p' "$1"; }
for pair in ui-designer:fable architect:opus implementer:sonnet Explore:sonnet; do
  name="${pair%%:*}" want="${pair#*:}"
  f="$home/.claude/agents/$name.md"
  [ -f "$f" ] || fail "agente $name não instalado"
  [ "$(sed -n '2,/^---$/s/^name: *//p' "$f")" = "$name" ] || fail "agente $name com name errado no frontmatter"
  [ "$(model_of "$f")" = "$want" ] || fail "agente $name com modelo '$(model_of "$f")', esperado $want"
done
[ "$(find "$home/.claude/agents" -name '*.md' | wc -l)" = 5 ] || fail "agentes instalados a mais ou a menos"
[ "$(cat "$home/.claude/agents/Explore.md.bak")" = "explore pessoal" ] || fail "Explore anterior não foi preservado"
[ "$(cat "$home/.claude/agents/meu.md")" = "meu agente" ] || fail "agente do usuário foi alterado"
explore_tools="$(sed -n '2,/^---$/s/^tools: *//p' "$home/.claude/agents/Explore.md")"
case ", $explore_tools," in *", Edit,"*|*", Write,"*|*", NotebookEdit,"*) fail "Explore não é só leitura: $explore_tools" ;; esac
[ -n "$explore_tools" ] || fail "Explore sem lista de ferramentas herdaria as de escrita"

[ -x "$hook" ] || fail "hook não instalado ou sem permissão de execução"
cmp -s "$repo_dir/claude/hooks/require-no-mistakes.sh" "$hook" || fail "hook diferente do repositório"

[ "$(jq -r .model "$settings")" = "x" ] || fail "settings.json perdeu campos existentes"
[ "$(jq '[.hooks.PreToolUse[].hooks[] | select(.command == "/outro.sh")] | length' "$settings")" = 1 ] || fail "hook existente foi removido"
n="$(jq --arg c "$hook" '[.hooks.PreToolUse[] | select(.matcher == "Bash|mcp__github__create_pull_request") | .hooks[] | select(.command == $c)] | length' "$settings")"
[ "$n" = 1 ] || fail "hook do no-mistakes registrado $n vezes, esperado 1"

# Commit e push de branch de trabalho liberados, sem duplicar nem apagar permissões do usuário.
jq -e '.permissions.allow | index("Bash(git commit:*)") and index("Bash(git add:*)")' "$settings" >/dev/null || fail "allow de commit/push ausente"
[ "$(jq '[.permissions.allow[] | select(. == "Bash(git commit:*)")] | length' "$settings")" = 1 ] || fail "allow duplicado após rodar duas vezes"
jq -e '.permissions.allow[0] == "Bash(ls:*)" and (.permissions.deny | index("Bash(rm -rf:*)"))' "$settings" >/dev/null || fail "permissões do usuário não preservadas"
pushhook="$home/.claude/hooks/allow-branch-push.sh"
[ -x "$pushhook" ] || fail "hook de push não instalado"
[ "$(jq --arg c "$pushhook" '[.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[] | select(.command == $c)] | length' "$settings")" = 1 ] || fail "hook de push registrado errado"
# Comportamento real: com remote.origin.push apontando para main e uma tag de mesmo nome,
# o comando que o hook devolve ainda empurra só a branch claude/x para claude/x.
mk; pr="${tmpdirs[-1]}"
git init -q --bare "$pr/remote.git"
git init -q -b claude/x "$pr/work"
git -C "$pr/work" -c user.name=t -c user.email=t@t commit -q --allow-empty -m a
git -C "$pr/work" tag claude/x
git -C "$pr/work" remote add origin "$pr/remote.git"
git -C "$pr/work" config push.followTags true
git -C "$pr/work" tag -a v9 -m v9
git -C "$pr/work" config remote.origin.push '+refs/heads/claude/x:refs/heads/main'
rewritten="$(jq -n '{tool_input:{command:"git push -u origin claude/x"}}' | bash "$pushhook" | jq -r '.hookSpecificOutput.updatedInput.command')"
(cd "$pr/work" && bash -c "$rewritten" >/dev/null 2>&1) || fail "push reescrito falhou: $rewritten"
git -C "$pr/remote.git" rev-parse -q --verify refs/heads/claude/x >/dev/null || fail "branch não chegou ao remoto"
! git -C "$pr/remote.git" rev-parse -q --verify refs/heads/main >/dev/null || fail "push foi parar em main"
! git -C "$pr/remote.git" rev-parse -q --verify refs/tags/claude/x >/dev/null || fail "tag foi publicada"
! git -C "$pr/remote.git" rev-parse -q --verify refs/tags/v9 >/dev/null || fail "followTags publicou tag"
# Comportamento do hook: só push simples de branch de trabalho é aprovado.
push_decision() { jq -n --arg c "$1" '{tool_input:{command:$c}}' | bash "$pushhook" | jq -rs "(.[0].hookSpecificOutput.permissionDecision) // \"nenhuma\""; }
for ok in "git push origin claude/x" "git push -u origin claude/x" "git push --set-upstream origin claude/feat-a_b.1.2"; do
  [ "$(push_decision "$ok")" = allow ] || fail "push legítimo não aprovado: $ok"
done
# shellcheck disable=SC2016
for bad in "git push origin claude/x:main" "git push origin claude/x:claude/outra" "git push origin claude/x --force" "git push -f origin claude/x" \
  "git push origin claude/x --delete" "git push origin claude/x --mirror" "git push origin claude/x --all" "git push origin claude/x --prune" \
  "git push origin +claude/x" "git push origin main" "git push origin master" "git push origin HEAD" "git push -u origin HEAD" "git push origin colega/feature" "git push origin v1.0" "git push origin claude/main" "git push origin claude/x main" \
  "git push origin claude/x && rm -rf /" "git push origin claude/x; ls" 'git push origin $(echo main)' "git push origin" "git push upstream claude/x" "git push origin -d claude/x" "git status"; do
  [ "$(push_decision "$bad")" = nenhuma ] || fail "push perigoso aprovado: $bad"
done
grep -q "pre-authorized, permanently" "$home/.claude/CLAUDE.md" || fail "CLAUDE.md sem a autorização de commit/push"
grep -q "however many rounds" "$home/.claude/CLAUDE.md" || fail "CLAUDE.md sem a regra de rodar o no-mistakes de novo"
grep -q "report the others as follow-ups" "$home/.claude/CLAUDE.md" || fail "CLAUDE.md sem o limite de corrigir só o que a mudança toca"

# Sem settings.json prévio também funciona.
mk; home2="${tmpdirs[-1]}"
HOME="$home2" bash "$repo_dir/setup.sh" >/dev/null
[ "$(jq '.hooks.PreToolUse | length' "$home2/.claude/settings.json")" = 2 ] || fail "settings.json novo incorreto"

# Outro hook do usuário na mesma entrada do hook do no-mistakes continua lá.
mk; home3="${tmpdirs[-1]}"
mkdir -p "$home3/.claude"
hook3="$home3/.claude/hooks/require-no-mistakes.sh"
jq -n --arg h "$hook3" '{hooks:{PreToolUse:[{matcher:"mcp__github__create_pull_request",hooks:[{type:"command",command:"/meu.sh"},{type:"command",command:$h}]}]}}' > "$home3/.claude/settings.json"
HOME="$home3" bash "$repo_dir/setup.sh" >/dev/null
s3="$home3/.claude/settings.json"
[ "$(jq '[.hooks.PreToolUse[].hooks[] | select(.command == "/meu.sh")] | length' "$s3")" = 1 ] || fail "hook do usuário na mesma entrada foi apagado"
[ "$(jq --arg c "$hook3" '[.hooks.PreToolUse[].hooks[] | select(.command == $c)] | length' "$s3")" = 1 ] || fail "hook do no-mistakes duplicado na entrada compartilhada"

# settings.json inválido para com mensagem clara e não deixa temporário.
mk; home4="${tmpdirs[-1]}"
mkdir -p "$home4/.claude"
echo '{quebrado' > "$home4/.claude/settings.json"
if err="$(HOME="$home4" bash "$repo_dir/setup.sh" 2>&1 >/dev/null)"; then fail "setup.sh aceitou settings.json inválido"; fi
case "$err" in *"não é um objeto JSON válido"*) ;; *) fail "mensagem de erro sem citar o settings.json: $err" ;; esac
[ -z "$(find "$home4/.claude" -maxdepth 1 -name 'settings.json.*')" ] || fail "arquivo temporário ficou para trás"

# Entrada PreToolUse sem .hooks não quebra o setup e é preservada.
mk; home5="${tmpdirs[-1]}"
mkdir -p "$home5/.claude"
echo '{"hooks":{"PreToolUse":[{"matcher":"Bash"}]}}' > "$home5/.claude/settings.json"
HOME="$home5" bash "$repo_dir/setup.sh" >/dev/null || fail "entrada sem .hooks quebrou o setup"
[ "$(jq '.hooks.PreToolUse | length' "$home5/.claude/settings.json")" = 3 ] || fail "entrada sem .hooks não foi preservada"

# Falha ao instalar o Codex só avisa: o setup termina bem e o resto fica instalado.
mk; home6="${tmpdirs[-1]}"
rm "$STUB/codex.ok"; touch "$STUB/npm.fail"
out="$(HOME="$home6" bash "$repo_dir/setup.sh" 2>&1)" || fail "falha no Codex derrubou o setup: $out"
case "$out" in *"aviso: não instalei o Codex CLI"*) ;; *) fail "sem aviso da falha do Codex CLI: $out" ;; esac
[ "$(jq '.hooks.PreToolUse | length' "$home6/.claude/settings.json")" = 2 ] || fail "falha no Codex perdeu os hooks"

# O CLAUDE.md global ensina o login do Codex na nuvem.
grep -q "codex login --device-auth" "$home/.claude/CLAUDE.md" || fail "CLAUDE.md sem o login do Codex"

echo "ok: setup.sh"
