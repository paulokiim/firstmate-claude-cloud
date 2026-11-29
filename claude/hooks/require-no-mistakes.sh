#!/usr/bin/env bash
# Hook PreToolUse do no-mistakes na nuvem.
# Bloqueia a criação de PR pelo conector do GitHub quando não existe veredito
# aprovado do verificador no-mistakes para o commit exato do branch da PR, ou
# quando o veredito não aponta um teste end-to-end adicionado ou alterado no branch.
# O veredito fica em <git-common-dir>/no-mistakes/<sha>.json (skill no-mistakes-cloud).
set -uo pipefail

deny() {
  jq -n --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  exit 0
}

command -v jq >/dev/null 2>&1 || { echo "require-no-mistakes: jq não encontrado" >&2; exit 2; }

input=$(cat)
owner=$(jq -r '.tool_input.owner // empty' <<<"$input")
repo=$(jq -r '.tool_input.repo // empty' <<<"$input")
head=$(jq -r '.tool_input.head // empty' <<<"$input")
if [[ "$head" == *:* ]]; then
  head_owner=${head%%:*}
  [ "${head_owner,,}" = "${owner,,}" ] \
    || deny "no-mistakes: PR a partir de fork ($head) não é suportada; o veredito só vale para branches de $owner/$repo."
  head=${head#*:}
fi

[ -n "$owner" ] && [ -n "$repo" ] && [ -n "$head" ] || deny "no-mistakes: não consegui ler owner, repo e head da chamada de criação de PR."

repo_dir=""
for d in "${CLAUDE_PROJECT_DIR:-}" "$PWD" "$PWD/$repo" "$(dirname "$PWD")/$repo" "/home/user/$repo" "$HOME/$repo"; do
  [ -n "$d" ] && [ -d "$d" ] || continue
  url=$(git -C "$d" config --get remote.origin.url 2>/dev/null) || continue
  url=${url%.git}
  case "${url,,}" in
    *"/${owner,,}/${repo,,}"|*":${owner,,}/${repo,,}") repo_dir=$d; break ;;
  esac
done
[ -n "$repo_dir" ] || deny "no-mistakes: não achei o clone local de $owner/$repo para conferir o veredito. Rode a PR a partir de uma sessão com esse repositório."

sha=$(git -C "$repo_dir" rev-parse --verify --quiet "refs/heads/$head^{commit}" || git -C "$repo_dir" rev-parse --verify --quiet "refs/remotes/origin/$head^{commit}") \
  || deny "no-mistakes: o branch '$head' não existe no clone local de $owner/$repo."

# Consulta o remoto de verdade: uma ref origin/<branch> local pode estar velha.
remote_out=$(timeout 30 git -C "$repo_dir" ls-remote --exit-code origin "refs/heads/$head" 2>/dev/null) \
  || deny "no-mistakes: não consegui confirmar no remoto o branch '$head' de $owner/$repo. Faça push do commit verificado e tente de novo."
remote_sha=${remote_out%%[[:space:]]*}
[ "$remote_sha" = "$sha" ] \
  || deny "no-mistakes: o branch '$head' no remoto ($remote_sha) não é o commit local $sha. Faça push exatamente do commit verificado antes de abrir a PR."

common=$(git -C "$repo_dir" rev-parse --path-format=absolute --git-common-dir)
verdict="$common/no-mistakes/$sha.json"
[ -f "$verdict" ] || deny "no-mistakes: não há veredito para $sha ($owner/$repo, branch $head). Rode os checks com a skill no-mistakes-cloud antes de abrir a PR."

status=$(jq -r --arg sha "$sha" 'if .sha == $sha then .status else "sha-divergente" end' "$verdict" 2>/dev/null || echo "invalido")
case "$status" in
  dispensado) exit 0 ;;
  aprovado) ;;
  reprovado) deny "no-mistakes: o veredito de $sha é reprovado. Resolva os achados em $verdict, commite e rode os checks de novo." ;;
  *) deny "no-mistakes: veredito inválido em $verdict (status: $status). Rode os checks de novo." ;;
esac

# Toda feature ou fix precisa de um teste end-to-end atrelado à mudança (regra do
# ~/.claude/CLAUDE.md). O verificador diz quais testes cobrem a mudança; aqui se
# confere que cada um existe no commit e foi adicionado ou alterado neste branch.
e2e=$(jq -r '.etapas.e2e.resultado // empty' "$verdict")
case "$e2e" in
  passou)
    base=$(jq -r '.base // empty' "$verdict")
    { [ -n "$base" ] && mb=$(git -C "$repo_dir" merge-base "$base" "$sha" 2>/dev/null); } \
      || deny "no-mistakes: não consegui resolver a base '$base' do veredito de $sha para conferir os testes e2e. Rode os checks de novo."
    changed=$(git -C "$repo_dir" -c core.quotePath=false diff --name-only --no-renames "$mb" "$sha")
    n=0
    while IFS= read -r t; do
      [ -n "$t" ] || continue
      n=$((n + 1))
      { grep -Fxq -- "$t" <<<"$changed" && git -C "$repo_dir" cat-file -e "$sha:$t" 2>/dev/null; } \
        || deny "no-mistakes: o teste e2e '$t' do veredito de $sha não foi adicionado nem alterado neste branch. A mudança precisa de um teste end-to-end próprio."
    done < <(jq -r '.etapas.e2e.testes[]? | strings' "$verdict")
    [ "$n" -gt 0 ] || deny "no-mistakes: o veredito de $sha não lista nenhum teste e2e em etapas.e2e.testes. Toda feature ou fix precisa de um teste end-to-end atrelado à mudança."
    ;;
  nao-aplicavel)
    [ -n "$(jq -r '.etapas.e2e.detalhe // empty' "$verdict")" ] \
      || deny "no-mistakes: o veredito de $sha diz que o teste e2e não se aplica, mas não diz por quê (etapas.e2e.detalhe)."
    ;;
  *) deny "no-mistakes: o veredito de $sha não diz qual teste end-to-end cobre a mudança (etapas.e2e, resultado: '${e2e:-ausente}'). Toda feature ou fix precisa de um. Rode os checks de novo com a skill no-mistakes-cloud atualizada." ;;
esac
exit 0
