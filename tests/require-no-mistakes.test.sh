#!/usr/bin/env bash
# Testa o hook require-no-mistakes contra um repositório git real, com um
# remoto local no lugar do GitHub. Roda como gate do .no-mistakes.yaml.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/claude/hooks/require-no-mistakes.sh"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail=0

export GIT_CONFIG_GLOBAL="$tmp/gitconfig" GIT_CONFIG_NOSYSTEM=1
git config --global user.email t@example.com
git config --global user.name teste
git config --global init.defaultBranch main
git config --global url."$tmp/remote.git".insteadOf https://github.com/acme/app

git init -q --bare "$tmp/remote.git"
git init -q "$tmp/app"
cd "$tmp/app" || exit 1
git remote add origin https://github.com/acme/app
echo antigo > antigo.test.sh && echo removido > removido.test.sh && git add -A && git commit -q -m base && git push -q origin main
git checkout -q -b feat
mkdir -p e2e && echo codigo > app.txt && echo teste > e2e/feat.test.sh
git rm -q removido.test.sh
git add -A && git commit -q -m feat
sha=$(git rev-parse HEAD)
verdicts="$(git rev-parse --path-format=absolute --git-common-dir)/no-mistakes"

run_hook() { # run_hook <cwd> <json de entrada> -> allow | deny | erro
  local out
  out=$(printf '%s' "$2" | (cd "$1" && env -u CLAUDE_PROJECT_DIR "$hook")) || { echo "erro"; return; }
  if [ -z "$out" ]; then echo allow
  else jq -r '.hookSpecificOutput.permissionDecision' <<<"$out"; fi
}
decide() { # decide <cwd> <head> [corpo da PR] -> allow | deny (chamada do conector do GitHub)
  run_hook "$1" "$(jq -nc --arg h "$2" --arg b "${3:-}" \
    '{tool_name:"mcp__github__create_pull_request",tool_input:{owner:"acme",repo:"app",head:$h,base:"main",body:$b}}')"
}
check() { # check <nome> <esperado> <obtido>
  if [ "$3" = "$2" ]; then echo "ok   $1"; else echo "FALHA $1: esperado $2, veio $3"; fail=1; fi
}
expect() { # expect <nome> <esperado> <cwd> <head> [corpo da PR]
  check "$1" "$2" "$(decide "$3" "$4" "${5:-}")"
}
bash_cmd() { # bash_cmd <nome> <esperado> <comando>: o mesmo hook, registrado para Bash
  check "$1" "$2" "$(run_hook "$tmp/app" "$(jq -nc --arg c "$3" '{tool_name:"Bash",tool_input:{command:$c}}')")"
}
# verdict <sha> <status> [etapa e2e em JSON]; o padrão aponta o teste e2e do branch.
verdict() {
  mkdir -p "$verdicts"
  jq -n --arg sha "$1" --arg st "$2" --argjson e2e "${3:-$e2e_ok}" --argjson ev "${4:-null}" \
    '{sha: $sha, base: "origin/main", status: $st, etapas: ({e2e: $e2e} + (if $ev then {evidencia: $ev} else {} end))}' > "$verdicts/$1.json"
}
e2e_ok='{"resultado":"passou","tipo":["funcao"],"testes":["e2e/feat.test.sh"]}'

expect "sem push nega" deny "$tmp/app" feat
git push -q origin feat
expect "sem veredito nega" deny "$tmp/app" feat
verdict "$sha" reprovado
expect "veredito reprovado nega" deny "$tmp/app" feat
verdict "$sha" aprovado
expect "veredito aprovado permite" allow "$tmp/app" feat
expect "head owner:branch permite" allow "$tmp/app" acme:feat
expect "head de fork nega" deny "$tmp/app" outrofork:feat
expect "sessão no diretório pai permite" allow "$tmp" feat
verdict "$sha" dispensado
expect "dispensado permite" allow "$tmp/app" feat

# Teste e2e atrelado à mudança.
printf '{"sha":"%s","status":"aprovado"}' "$sha" > "$verdicts/$sha.json"
expect "aprovado sem etapa e2e nega" deny "$tmp/app" feat
verdict "$sha" aprovado '{"resultado":"passou","testes":[]}'
expect "e2e sem testes listados nega" deny "$tmp/app" feat
verdict "$sha" aprovado '{"resultado":"passou","testes":["e2e/velho.test.sh"]}'
expect "e2e que não está no commit nega" deny "$tmp/app" feat
verdict "$sha" aprovado '{"resultado":"passou","testes":["app.txt","e2e/feat.test.sh"]}'
expect "todos os testes listados mudaram no branch permite" allow "$tmp/app" feat
verdict "$sha" aprovado '{"resultado":"passou","testes":["e2e/feat.test.sh","antigo.test.sh"]}'
expect "um teste listado que não mudou no branch nega" deny "$tmp/app" feat
verdict "$sha" aprovado '{"resultado":"passou","testes":["removido.test.sh"]}'
expect "teste listado apagado no branch nega" deny "$tmp/app" feat
verdict "$sha" aprovado '{"resultado":"falhou","testes":["e2e/feat.test.sh"]}'
expect "e2e falhou nega" deny "$tmp/app" feat
verdict "$sha" aprovado '{"resultado":"nao-aplicavel"}'
expect "e2e não aplicável sem motivo nega" deny "$tmp/app" feat
verdict "$sha" aprovado '{"resultado":"nao-aplicavel","detalhe":"só documentação"}'
expect "e2e não aplicável com motivo permite" allow "$tmp/app" feat
jq -n --arg sha "$sha" '{sha: $sha, base: "origin/nada", status: "aprovado", etapas: {e2e: {resultado: "passou", testes: ["e2e/feat.test.sh"]}}}' > "$verdicts/$sha.json"
expect "base inexistente nega" deny "$tmp/app" feat
printf '{"sha":"outro","status":"aprovado"}' > "$verdicts/$sha.json"
expect "veredito de outro sha nega" deny "$tmp/app" feat
# Evidência visual em mudança de UI/UX.
e2e_ui='{"resultado":"passou","tipos":["ui","funcao"],"testes":["e2e/feat.test.sh"]}'
evdir="$verdicts/evidencias/$sha"
mkdir -p "$evdir"
echo png > "$evdir/depois.png"; echo gif > "$evdir/anima.gif"; echo mp4 > "$evdir/fluxo.mp4"
corpo=$'Resumo com `código` e $(exemplo)\n\n## Visual evidence\n\n![depois](https://github.com/acme/app/blob/abc/depois.png?raw=true)\n![anima](https://github.com/acme/app/blob/abc/anima.gif?raw=true)\n'
ev_ok='{"resultado":"passou","arquivos":["depois.png","anima.gif"]}'
verdict "$sha" aprovado "$e2e_ui"
expect "UI sem etapa de evidência nega" deny "$tmp/app" feat "$corpo"
verdict "$sha" aprovado "$e2e_ui" '{"resultado":"falhou","arquivos":["depois.png"]}'
expect "evidência reprovada nega" deny "$tmp/app" feat "$corpo"
verdict "$sha" aprovado "$e2e_ui" "$ev_ok"
expect "UI com evidência no veredito e na PR permite" allow "$tmp/app" feat "$corpo"
expect "corpo da PR sem a seção de evidências nega" deny "$tmp/app" feat "${corpo/Visual evidence/Evidências}"
expect "corpo da PR sem uma das imagens nega" deny "$tmp/app" feat "${corpo/anima.gif/outra.gif}"
expect "imagem citada fora da seção nega" deny "$tmp/app" feat "anima.gif"$'\n'"${corpo/anima.gif/outra.gif}"
expect "nome que só casa como sufixo de outro arquivo nega" deny "$tmp/app" feat "${corpo/anima.gif/nova-anima.gif}"
expect "conector sem corpo nega" deny "$tmp/app" feat
verdict "$sha" aprovado "$e2e_ui" '{"resultado":"passou","arquivos":[]}'
expect "evidência sem arquivos nega" deny "$tmp/app" feat "$corpo"
verdict "$sha" aprovado "$e2e_ui" '{"resultado":"passou","arquivos":["sumiu.png"]}'
expect "evidência que não existe na pasta nega" deny "$tmp/app" feat "$corpo /sumiu.png"
verdict "$sha" aprovado "$e2e_ui" '{"resultado":"passou","arquivos":["fluxo.mp4"]}'
expect "só vídeo, sem screenshot, nega" deny "$tmp/app" feat "$corpo /fluxo.mp4"
verdict "$sha" aprovado "$e2e_ui" '{"resultado":"passou","arquivos":["../../../../app.txt"]}'
expect "evidência fora da pasta nega" deny "$tmp/app" feat "$corpo ../../../../app.txt"
echo txt > "$evdir/notas.txt"
verdict "$sha" aprovado "$e2e_ui" '{"resultado":"passou","arquivos":["depois.png","notas.txt"]}'
expect "evidência que não é imagem nem vídeo nega" deny "$tmp/app" feat "$corpo /notas.txt"
: > "$evdir/vazio.png"
verdict "$sha" aprovado "$e2e_ui" '{"resultado":"passou","arquivos":["vazio.png"]}'
expect "evidência vazia nega" deny "$tmp/app" feat "$corpo /vazio.png"
verdict "$sha" aprovado '{"resultado":"passou","tipos":["ux"],"testes":["e2e/feat.test.sh"]}' '{"resultado":"passou","arquivos":["depois.png","fluxo.mp4"]}'
expect "UX com screenshot e vídeo permite" allow "$tmp/app" feat "${corpo}[vídeo](https://github.com/acme/app/blob/abc/fluxo.mp4)"
verdict "$sha" aprovado '{"resultado":"passou","tipos":["backend"],"testes":["e2e/feat.test.sh"]}'
expect "backend não exige evidência" allow "$tmp/app" feat

# A mesma barreira para PR aberta por `gh api` no Bash.
bash_cmd "Bash sem relação com PR passa" allow "git status"
bash_cmd "gh api de leitura de PRs passa" allow "gh api repos/acme/app/pulls --jq '.[].number'"
bash_cmd "gh api em comentário de PR passa" allow "gh api -X POST repos/acme/app/pulls/3/comments -f body=oi"
bash_cmd "gh api que atualiza PR passa" allow "gh api -X PATCH repos/acme/app/pulls/3 -f title=x"
bash_cmd "gh api cria PR com veredito aprovado permite" allow "gh api repos/acme/app/pulls -f title=t -f head=feat -f base=main"
bash_cmd "gh api com --method=POST e cd antes permite" allow "cd $tmp/app && gh api --method=POST /repos/acme/app/pulls -f head=feat -f base=main"
printf '{"title":"t","head":"feat","base":"main"}' > "$tmp/pr.json"
bash_cmd "gh api --input arquivo permite" allow "gh api repos/acme/app/pulls --input $tmp/pr.json"
bash_cmd "gh api --input stdin nega" deny "echo '{}' | gh api repos/acme/app/pulls --input -"
bash_cmd "gh api com {owner}/{repo} nega" deny "gh api repos/{owner}/{repo}/pulls -f head=feat"
bash_cmd "gh api com body de arquivo que não existe nega" deny "gh api repos/acme/app/pulls -f head=feat -F body=@$tmp/nada.md"
bash_cmd "duas PRs num comando nega" deny "gh api repos/acme/app/pulls -f head=feat; gh api repos/acme/app/pulls -f head=feat"
bash_cmd "duas PRs em linhas separadas nega" deny "gh api repos/acme/app/pulls -f head=nada"$'\n'"gh api repos/acme/app/pulls -f head=feat"
bash_cmd "gh pr create nega" deny "gh pr create --head feat --title t --body x"
bash_cmd "heredoc que cita gh pr create passa" allow "cat > $tmp/b.md <<'EOF'"$'\n'"Não use gh pr create aqui."$'\n'"EOF"
bash_cmd "heredoc com apóstrofo e gh api pulls passa" allow "cat > $tmp/b.md <<-EOF"$'\n'"It's gh api repos/acme/app/pulls"$'\n\t'"EOF"
bash_cmd "gh api depois de heredoc ainda é conferido" deny "cat > $tmp/b.md <<EOF"$'\n'"x"$'\n'"EOF"$'\n'"gh api repos/acme/app/pulls -f head=nada"
bash_cmd "gh pr create com continuação de linha nega" deny "gh pr \\"$'\n'"  create --head feat"
bash_cmd "gh pr create com tab nega" deny "gh pr"$'\t'"create --head feat"
bash_cmd "GraphQL createPullRequest nega" deny "gh api graphql -f query='mutation { createPullRequest(input: {}) { clientMutationId } }'"
bash_cmd "grep por gh pr create passa" allow "grep -n 'gh pr create' README.md"
bash_cmd "commit que cita gh pr create passa" allow "git commit -m 'usa gh pr create no doc'"
bash_cmd "grep por createPullRequest passa" allow "grep -rn createPullRequest src/graphql"
bash_cmd "gh api com continuação de linha permite" allow "gh api repos/acme/app/pulls -X POST \\"$'\n'"  -f head=feat -f base=main"
bash_cmd "gh api cria PR de branch sem veredito nega" deny "gh api repos/acme/app/pulls -f head=nada -f base=main"
bash_cmd "gh api cria PR de fork nega" deny "gh api https://api.github.com/repos/acme/app/pulls -f head=outro:feat"
verdict "$sha" aprovado "$e2e_ui" "$ev_ok"
bash_cmd "gh api de UI sem corpo nega" deny "gh api repos/acme/app/pulls -f head=feat -f base=main"
bash_cmd "gh api de UI com corpo inline de várias linhas permite" allow "gh api repos/acme/app/pulls -f head=feat -f base=main -f body=\"${corpo/ e \$(exemplo)/}\""
bash_cmd "gh api de UI com corpo em \$(cat heredoc) nega" deny "gh api repos/acme/app/pulls -f head=feat -f base=main -f body=\"\$(cat <<'EOF'"$'\n'"$corpo"$'\n'"EOF"$'\n'")\""
printf '%s' "$corpo" > "$tmp/corpo.md"
bash_cmd "corpo reescrito no mesmo comando nega" deny "printf x > $tmp/corpo.md && gh api repos/acme/app/pulls -f head=feat -F body=@$tmp/corpo.md"
bash_cmd "corpo com caminho relativo nega" deny "cd $tmp && gh api repos/acme/app/pulls -f head=feat -F body=@corpo.md"
bash_cmd "--input com caminho relativo nega" deny "gh api repos/acme/app/pulls --input pr.json"
bash_cmd "gh api de UI com corpo de arquivo e evidências permite" allow "gh api repos/acme/app/pulls -f head=feat -f base=main -F body=@$tmp/corpo.md"
# Sem jq no PATH, comandos Bash comuns não podem quebrar.
mkdir -p "$tmp/bin" && ln -s "$(command -v cat)" "$tmp/bin/cat"
out=$(printf '{"tool_name":"Bash","tool_input":{"command":"ls"}}' | PATH="$tmp/bin" "$BASH" "$hook"; echo "exit=$?")
check "Bash comum sem jq passa" "exit=0" "$out"

verdict "$sha" aprovado
git commit -q --allow-empty -m depois
expect "commit local novo sem veredito nega" deny "$tmp/app" feat
git reset -q --hard "$sha"
git clone -q https://github.com/acme/app "$tmp/outro" && (cd "$tmp/outro" && git checkout -q feat \
  && git commit -q --allow-empty -m remoto && git push -q origin feat)
expect "remoto à frente do local nega, mesmo com origin/feat velho" deny "$tmp/app" feat
expect "branch inexistente nega" deny "$tmp/app" nada

# Diff com arquivo de tela, veredito sem tipo ui/ux: o hook não confia só no rótulo.
git checkout -q -b feat-ui feat
mkdir -p src && echo tela > src/Tela.tsx && echo teste > src/Tela.test.tsx
git add -A && git commit -q -m tela && git push -q origin feat-ui
sha=$(git rev-parse HEAD); evdir="$verdicts/evidencias/$sha"
mkdir -p "$evdir" && echo png > "$evdir/depois.png"
verdict "$sha" aprovado '{"resultado":"passou","tipos":["backend"],"testes":["e2e/feat.test.sh"]}'
expect "diff com .tsx e veredito sem tipo ui nega" deny "$tmp/app" feat-ui
verdict "$sha" aprovado '{"resultado":"nao-aplicavel","detalhe":"só docs"}'
expect "diff com .tsx e e2e não aplicável nega" deny "$tmp/app" feat-ui
verdict "$sha" aprovado "$e2e_ui" '{"resultado":"passou","arquivos":["depois.png"]}'
expect "diff com .tsx e veredito ui com evidência permite" allow "$tmp/app" feat-ui "$corpo"
git rm -q src/Tela.tsx && git commit -q -m "só teste de tela" && git push -q origin feat-ui
sha=$(git rev-parse HEAD)
verdict "$sha" aprovado '{"resultado":"passou","tipos":["funcao"],"testes":["e2e/feat.test.sh"]}'
expect "diff só com .test.tsx não conta como tela" allow "$tmp/app" feat-ui

sha=$(git rev-parse HEAD)
git checkout -q -b feat-ui2 feat-ui && echo tela > src/Outra.scss && git add -A && git commit -q -m scss && git push -q origin feat-ui2
sha=$(git rev-parse HEAD)
jq -n --arg sha "$sha" '{sha: $sha, status: "aprovado", etapas: {e2e: {resultado: "nao-aplicavel", detalhe: "x"}}}' > "$verdicts/$sha.json"
expect "diff com .scss e veredito sem base nega" deny "$tmp/app" feat-ui2
jq -n --arg sha "$sha" '{sha: $sha, base: "origin/nada", status: "aprovado", etapas: {e2e: {resultado: "nao-aplicavel", detalhe: "x"}}}' > "$verdicts/$sha.json"
expect "diff com .scss e base inexistente nega" deny "$tmp/app" feat-ui2

exit $fail
