# firstmate-claude-cloud agent guide

Setup de usuário do Claude Code para os ambientes de nuvem (claude.ai/code) do Paulo. Um script
de bootstrap em cada ambiente clona este repositório e roda `setup.sh`, que instala em `~/.claude`
as regras globais, os subagentes do roteamento de modelos e dois hooks, além do Codex CLI. O repositório é público e
só tem shell e Markdown. A documentação (README, AGENTS.md, `firstmate/coordenador.md`) e os
comentários de shell são em português; `claude/CLAUDE.md` e `claude/agents/*.md` são em inglês, porque
são instruções lidas por agentes em qualquer projeto. Mantenha o idioma de cada arquivo.

## Cuidado: dois CLAUDE.md diferentes

- `CLAUDE.md` na raiz (symlink para este `AGENTS.md`): instruções para quem trabalha NESTE repositório.
- `claude/CLAUDE.md`: o produto do repositório. É copiado para `~/.claude/CLAUDE.md` de todo
  ambiente e vale em todos os projetos do Paulo. Mudá-lo muda o comportamento de todas as sessões.
  Mantenha-o curto: só o que serve a quase toda sessão, sem repetir o que o código mostra ou o que um
  hook, agente ou skill já garante. Prefira reescrever ou cortar a acrescentar.

Nunca troque o symlink da raiz por uma cópia do `claude/CLAUDE.md`, nem o contrário.

## Mapa

| Caminho | O que é |
| --- | --- |
| `setup.sh` | Instalador idempotente. Copia `claude/` para `~/.claude`, registra os hooks em `settings.json` com `jq` e libera `git add` e `git commit`. Um arquivo diferente já existente vira `.bak`. Por último instala o Codex CLI (falha só avisa); o plugin do Codex vem da conta claude.ai, não daqui. |
| `claude/CLAUDE.md` | Regras globais de engenharia, incluindo "Model routing". |
| `claude/agents/` | Subagentes `ui-designer` (Fable 5.2), `architect` (Opus 5.6), `implementer` (Sonnet 5.6) e `Explore` (Sonnet 5.6, substitui o embutido). O modelo fica fixado no frontmatter de cada arquivo. |
| `claude/hooks/require-no-mistakes.sh` | Hook `PreToolUse` de `Bash` e `mcp__github__create_pull_request`: nega PR (pelo conector ou por `gh api` que faz POST em `.../pulls`) sem veredito aprovado (ou `dispensado`, só a pedido explícito do Paulo) do no-mistakes para o commit exato da branch, sem a etapa `e2e` válida, ou, em UI/UX, sem a etapa `evidencia` e a seção `## Visual evidence` no corpo. Também nega quando o diff toca arquivo de tela (tsx, jsx, css, scss, sass, less, html, vue, svelte, fora de testes e e2e) e o veredito não declara `ui` ou `ux`, ou quando a base do veredito não resolve. `gh pr create` e GraphQL `createPullRequest` são negados. Comando Bash sem nada que pareça criar PR (`pulls`, `createPullRequest`, `gh` junto de `create`) sai cedo, mesmo sem `jq`. |
| `claude/hooks/allow-branch-push.sh` | Hook `PreToolUse` de `Bash`: aprova só `git push [-u] origin claude/<branch>` e reescreve com refspec explícito. |
| `firstmate/coordenador.md` | Regras do coordenador do projeto. Não é instalado: o Paulo cola o arquivo nas instruções de cada projeto e recola quando muda. |
| `tests/` | `setup_test.sh`, `require-no-mistakes.test.sh` e `codex_e2e_test.sh` (com rede). |
| `.no-mistakes.yaml` | Comandos de prepare, test e lint para o verificador no-mistakes. |
| `README.md` | Documentação para pessoas: bootstrap, o que é instalado, roteamento de modelos, regras de e2e e de evidência visual. |

Os vereditos do no-mistakes são gravados pela skill `no-mistakes-cloud` da conta (não está neste
repositório) em `<git-common-dir>/no-mistakes/<sha>.json`, e as evidências visuais em
`<git-common-dir>/no-mistakes/evidencias/<sha>/`; o hook só os lê. Mudou o formato que o hook exige:
a skill precisa mudar junto, senão as PRs travam.

## Regras de mudança

- Conteúdo que mexe no comportamento das sessões (`claude/`, `firstmate/`) é lido por agentes em
  todo projeto. Ao editar, mantenha o texto direto e sem ambiguidade, e sem o travessão longo.
- Hooks precisam falhar fechado para o que protegem (PR sem veredito, push fora de `claude/*`) e
  nunca quebrar o resto: sem `jq`, o hook de push só deixa de aprovar.
- `setup.sh` deve continuar idempotente e preservar o `settings.json` do usuário. Mudou o que é
  instalado ou como: atualize o README e o `tests/setup_test.sh`.
- Mudou a tabela de modelos: atualize juntos `claude/CLAUDE.md`, `claude/agents/*.md`,
  `firstmate/coordenador.md`, a tabela do README e a linha de `claude/agents/` do Mapa deste arquivo.
- A main é lida por todo ambiente em cada sessão nova. Uma mudança ruim chega a todas as sessões;
  por isso toda mudança vai por PR com no-mistakes aprovado.

## Testes e lint

Requisitos: `bash`, `git`, `jq`, `shellcheck`.

```sh
bash tests/setup_test.sh
bash tests/require-no-mistakes.test.sh
shellcheck setup.sh tests/*.sh claude/hooks/*.sh
```

Esses testes rodam sem rede e sem GitHub, num diretório temporário. Mudança na instalação do Codex
roda também `bash tests/codex_e2e_test.sh`, que precisa de rede. `setup_test.sh` usa um `$HOME`
temporário: nunca rode `setup.sh` com o `$HOME` real para validar. Toda mudança de comportamento
nos scripts leva um teste que falha sem ela, na mesma PR.
