#!/usr/bin/env bash
# Hook PreToolUse do no-mistakes na nuvem.
# Bloqueia a criação de PR (pelo conector do GitHub ou por `gh api` no Bash) quando não
# existe veredito aprovado do verificador no-mistakes para o commit exato do branch da PR,
# quando o veredito não aponta um teste end-to-end adicionado ou alterado no branch, ou,
# em mudança de UI/UX, quando faltam as evidências visuais no veredito e no corpo da PR.
# O veredito fica em <git-common-dir>/no-mistakes/<sha>.json (skill no-mistakes-cloud) e
# as evidências em <git-common-dir>/no-mistakes/evidencias/<sha>/.
set -uo pipefail

deny() {
  jq -n --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  exit 0
}

input=$(cat)
# Registrado também para Bash: todo comando passa por aqui. Sai cedo, sem exigir nada,
# quando é Bash e o comando não tem nada que possa criar PR (pulls, gh pr create, createPullRequest).
bash_re='"tool_name"[[:space:]]*:[[:space:]]*"Bash"'
# Filtro largo de propósito: o JSON escapa tab e quebra de linha, então `gh pr<TAB>create`
# só é reconhecido pelo parser abaixo.
if [[ "$input" =~ $bash_re ]] && [[ "$input" != *pulls* && "$input" != *createPullRequest* ]] \
  && ! [[ "$input" == *gh* && "$input" == *create* ]]; then exit 0; fi

command -v jq >/dev/null 2>&1 || { echo "require-no-mistakes: jq não encontrado" >&2; exit 2; }

tool=$(jq -r '.tool_name // empty' <<<"$input")
if [ "$tool" = "Bash" ]; then
  cmd=$(jq -r '.tool_input.command // empty' <<<"$input")
  # Acha `gh api` que cria PR (POST em repos/<owner>/<repo>/pulls) e extrai owner, repo,
  # head e body. Sai vazio quando o comando não cria PR; com "erro: ..." quando cria mas
  # não dá para conferir (falha fechado).
  command -v python3 >/dev/null 2>&1 || {
    [[ "$cmd" == *"gh "* ]] || exit 0
    deny "no-mistakes: python3 não encontrado para conferir um 'gh api' que pode criar PR."
  }
  pr=$(python3 -I - "$cmd" <<'PY'
import json, re, shlex, sys

def out(obj):
    print(json.dumps(obj)); sys.exit(0)

def drop_heredocs(text):
    # O corpo de um heredoc é dado, não comando: some antes de tokenizar.
    keep, end, strip = [], None, False
    for line in text.split("\n"):
        if end is not None:
            if (line.lstrip("\t") if strip else line) == end:
                end = None
            continue
        keep.append(line)
        m = re.search(r"(?<!<)<<(-?)(?!<)\s*(['\"]?)([A-Za-z0-9_]+)\2", line)
        if m:
            end, strip = m.group(3), m.group(1) == "-"
    return "\n".join(keep)

src = drop_heredocs(sys.argv[1])
SEP = "();<>|&\n"
UNCHECKED = ("crie a PR com gh api repos/<owner>/<repo>/pulls (-f head=... -F body=@arquivo); "
             "gh pr create e GraphQL não são conferidos")
try:
    # Barra invertida + quebra de linha continua o comando; quebra de linha fora de aspas
    # separa comandos como ; (por isso sai de whitespace e entra nos separadores).
    lex = shlex.shlex(src.replace("\\\n", " "), posix=True, punctuation_chars=SEP)
    lex.whitespace = " \t\r"
    lex.whitespace_split = True
    toks = list(lex)
except ValueError:
    if re.search(r"gh\s+(api|pr\s+create)", src) and re.search(r"pulls|create", src, re.I):
        out({"erro": "não consegui ler o comando gh que pode criar PR"})
    sys.exit(0)

segs, cur = [], []
for t in toks:
    if t and all(c in SEP for c in t):
        segs.append(cur); cur = []
    else:
        cur.append(t)
segs.append(cur)

ENDPOINT = re.compile(r"^(?:https://api\.github\.com)?/?repos/([^/]+)/([^/]+)/pulls/?$")
VALUE_FLAGS = {"-X", "--method", "-f", "--raw-field", "-F", "--field", "--input", "-H", "--header",
               "-q", "--jq", "-t", "--template", "--hostname", "--cache", "-p", "--preview"}
found = []
calls = []
for seg in segs:
    for i in range(len(seg) - 2):
        if seg[i].endswith("gh") and seg[i + 1] == "pr" and seg[i + 2] == "create":
            out({"erro": UNCHECKED})
    starts = [i for i in range(len(seg) - 1) if seg[i].endswith("gh") and seg[i + 1] == "api"]
    for n, i in enumerate(starts):
        calls.append(seg[i + 2:starts[n + 1]] if n + 1 < len(starts) else seg[i + 2:])
for args in calls:
    j = 0
    method, endpoint, fields, inp = None, None, {}, None
    while j < len(args):
        a = args[j]
        name, val = a, None
        if a.startswith("--") and "=" in a:
            name, val = a.split("=", 1)
        elif a[:2] in ("-X", "-f", "-F", "-H", "-q", "-t", "-p") and len(a) > 2:
            name, val = a[:2], a[2:]
        if name in VALUE_FLAGS:
            if val is None:
                j += 1
                val = args[j] if j < len(args) else ""
            if name in ("-X", "--method"):
                method = val.upper()
            elif name in ("-f", "--raw-field", "-F", "--field"):
                k, _, v = val.partition("=")
                fields[k] = (name in ("-F", "--field"), v)
            elif name == "--input":
                inp = val
        elif not a.startswith("-") and endpoint is None:
            endpoint = a
        j += 1
    if endpoint is None:
        continue
    if endpoint.strip("/") == "graphql" and any("createPullRequest" in a for a in args):
        out({"erro": UNCHECKED})
    m = ENDPOINT.match(endpoint)
    if not m:
        continue
    if (method or ("POST" if fields or inp else "GET")) != "POST":
        continue
    owner, repo = m.group(1), m.group(2)
    if "{" in owner or "{" in repo:
        out({"erro": "escreva owner e repo literais no endpoint do gh api, sem {owner}/{repo}"})
    def body_file(path, origem):
        # O hook lê o arquivo antes do comando rodar: só vale caminho absoluto, escrito
        # num comando anterior (citado uma vez só neste comando).
        if not path.startswith("/"):
            out({"erro": f"use caminho absoluto em {origem} ({path}); o hook não sabe o diretório do comando"})
        if src.count(path) > 1:
            out({"erro": f"escreva {path} num comando anterior; aqui ele aparece mais de uma vez e o hook leria a versão antiga"})
    data = {}
    if inp is not None:
        if inp == "-":
            out({"erro": "gh api --input - (stdin) não pode ser conferido; use --input <arquivo> ou -f/-F"})
        body_file(inp, "--input")
        try:
            with open(inp, encoding="utf-8") as fh:
                data = json.load(fh)
        except (OSError, ValueError) as e:
            out({"erro": f"não consegui ler o --input {inp}: {e}"})
        if not isinstance(data, dict):
            out({"erro": f"o --input {inp} não é um objeto JSON"})
    for k, (typed, v) in fields.items():
        if typed and v.startswith("@"):
            path = v[1:]
            if path == "-":
                out({"erro": f"-F {k}=@- (stdin) não pode ser conferido; use um arquivo"})
            body_file(path, f"-F {k}=@")
            try:
                with open(path, encoding="utf-8") as fh:
                    v = fh.read()
            except OSError as e:
                out({"erro": f"não consegui ler {path} de -F {k}=@: {e}"})
        data[k] = v
    body = str(data.get("body") or "")
    inline = "body" in fields and not (fields["body"][0] and fields["body"][1].startswith("@"))
    found.append({"owner": owner, "repo": repo, "head": str(data.get("head") or ""), "body": body,
                  # Corpo inline com $(...): o texto real só existe quando o shell roda o comando.
                  "dinamico": inline and "$(" in body})

if len(found) > 1:
    out({"erro": "crie uma PR por comando"})
if found:
    out(found[0])
PY
  ) || deny "no-mistakes: falhou a leitura do comando gh api que pode criar PR."
  [ -n "$pr" ] || exit 0
  err=$(jq -r '.erro // empty' <<<"$pr")
  [ -z "$err" ] || deny "no-mistakes: $err."
  owner=$(jq -r '.owner' <<<"$pr")
  repo=$(jq -r '.repo' <<<"$pr")
  head=$(jq -r '.head' <<<"$pr")
  body=$(jq -r '.body' <<<"$pr")
  dinamico=$(jq -r '.dinamico' <<<"$pr")
else
  dinamico=false
  owner=$(jq -r '.tool_input.owner // empty' <<<"$input")
  repo=$(jq -r '.tool_input.repo // empty' <<<"$input")
  head=$(jq -r '.tool_input.head // empty' <<<"$input")
  body=$(jq -r '.tool_input.body // empty' <<<"$input")
fi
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

# O verificador classifica a mudança em etapas.e2e.tipos, mas essa classificação não pode
# ser a única barreira: se o diff toca arquivos de tela (tsx, jsx, css, scss, sass, less, html, vue, svelte)
# e o veredito não declara ui ou ux, a PR é negada, para a evidência visual não depender
# de o verificador ter rotulado certo. Testes e arquivos de e2e não contam como tela.
base=$(jq -r '.base // empty' "$verdict")
{ [ -n "$base" ] && mb=$(git -C "$repo_dir" merge-base "$base" "$sha" 2>/dev/null); } \
  || deny "no-mistakes: não consegui resolver a base '$base' do veredito de $sha para conferir se o diff toca arquivos de tela. Rode os checks de novo."
ui_files=$(git -C "$repo_dir" -c core.quotePath=false diff --name-only --no-renames "$mb" "$sha" \
  | grep -Ei '\.(tsx|jsx|css|scss|sass|less|html|vue|svelte)$' \
  | grep -Eiv '(\.test\.|\.spec\.|\.e2e\.|(^|/)(e2e|tests?|__tests__)/)' || true)
if [ -n "$ui_files" ] \
  && ! jq -e '[.etapas.e2e.tipos[]? | strings] | any(. == "ui" or . == "ux")' "$verdict" >/dev/null 2>&1; then
  deny "no-mistakes: a mudança de $sha altera arquivos de tela ($(head -n1 <<<"$ui_files")) mas o veredito não declara tipo ui ou ux em etapas.e2e.tipos, então não exige evidência visual. Classifique a mudança como ui/ux e anexe as evidências, ou rode os checks de novo."
fi

# Mudança de UI ou UX precisa de evidência visual (regra do ~/.claude/CLAUDE.md): o
# verificador conferiu as imagens e as lista em etapas.evidencia.arquivos; aqui se confere
# que cada arquivo existe na pasta de evidências do commit e aparece no corpo da PR, sob
# a seção "## Visual evidence".
if jq -e '[.etapas.e2e.tipos[]? | strings] | any(. == "ui" or . == "ux")' "$verdict" >/dev/null 2>&1; then
  ev=$(jq -r '.etapas.evidencia.resultado // empty' "$verdict")
  [ "$ev" = passou ] \
    || deny "no-mistakes: a mudança de $sha é de UI/UX e o veredito não tem evidência visual aprovada (etapas.evidencia, resultado: '${ev:-ausente}'). Capture screenshots (e GIF/vídeo se houver animação) e rode os checks de novo."
  evdir="$common/no-mistakes/evidencias/$sha"
  como="Escreva o corpo num arquivo de caminho absoluto num comando anterior e passe -F body=@/caminho."
  [ "$dinamico" != true ] \
    || deny "no-mistakes: a mudança de $sha é de UI/UX e o corpo da PR vem de \$(...), que o hook não consegue conferir. $como"
  # Só o texto da seção, até o próximo título de mesmo nível ou maior.
  section=$(awk '/^##[[:space:]]+Visual evidence[[:space:]]*$/ {on = 1; next} on && /^#{1,2}[[:space:]]/ {on = 0} on' <<<"$body")
  grep -Eq '^##[[:space:]]+Visual evidence[[:space:]]*$' <<<"$body" \
    || deny "no-mistakes: a mudança de $sha é de UI/UX e o corpo da PR não tem a seção '## Visual evidence' com as imagens. $como"
  n=0; imgs=0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    n=$((n + 1))
    case "$f" in */*|.*) deny "no-mistakes: evidência '$f' inválida: use só o nome do arquivo dentro de $evdir." ;; esac
    lower=${f,,}
    case "$lower" in
      *.png|*.jpg|*.jpeg|*.webp|*.gif) imgs=$((imgs + 1)) ;;
      *.mp4|*.webm|*.mov) ;;
      *) deny "no-mistakes: evidência '$f' não é imagem (png, jpg, webp, gif) nem vídeo (mp4, webm, mov)." ;;
    esac
    [ -s "$evdir/$f" ] || deny "no-mistakes: a evidência '$f' do veredito de $sha não existe (ou está vazia) em $evdir."
    # O nome precisa aparecer como fim de caminho de link (/<arquivo> seguido de ?, ), ", espaço ou fim).
    esc=$(sed 's/[][\.*^$+?(){}|/]/\\&/g' <<<"$f")
    grep -Eq -- "/${esc}([?)\"[:space:]]|$)" <<<"$section" \
      || deny "no-mistakes: a evidência '$f' não está linkada na seção '## Visual evidence' do corpo da PR. Embuta cada arquivo lá. $como"
  done < <(jq -r '.etapas.evidencia.arquivos[]? | strings' "$verdict")
  [ "$n" -gt 0 ] || deny "no-mistakes: o veredito de $sha não lista nenhuma evidência em etapas.evidencia.arquivos."
  [ "$imgs" -gt 0 ] || deny "no-mistakes: as evidências de $sha não têm nenhum screenshot; vídeo sozinho não basta."
fi
exit 0
