# firstmate-claude-cloud

Setup de usuário do Claude Code para os ambientes de nuvem (claude.ai/code). Toda sessão de um ambiente com o bootstrap abaixo começa com:

- `~/.claude/CLAUDE.md`: as regras globais de engenharia, válidas em qualquer projeto ([claude/CLAUDE.md](claude/CLAUDE.md)).
- `~/.claude/agents/`: os subagentes do roteamento de modelos ([claude/agents/](claude/agents/)). Só os arquivos com estes nomes são instalados; outros agentes seus ficam como estão.
- `~/.claude/hooks/require-no-mistakes.sh`: hook `PreToolUse` que recusa criar PR sem veredito aprovado do verificador no-mistakes para o commit exato da branch ([claude/hooks/require-no-mistakes.sh](claude/hooks/require-no-mistakes.sh)). Vale para o conector (`mcp__github__create_pull_request`) e para `gh api` no Bash (POST em `repos/<owner>/<repo>/pulls`, o caminho usado nas sessões de nuvem); `gh pr create` e a mutação GraphQL `createPullRequest` são recusados, porque não dá para conferi-los, e a mensagem indica o `gh api`; outros comandos Bash passam direto. O veredito é gravado pela skill `no-mistakes-cloud` da conta. Um veredito aprovado também precisa da etapa `e2e`: ou lista os testes end-to-end que cobrem a mudança (`etapas.e2e.testes`), e cada um precisa existir no commit e ter sido adicionado ou alterado no branch, ou diz `nao-aplicavel` com o motivo (só documentação, comentário ou formatação). Em mudança de UI ou UX (`etapas.e2e.tipos` com `ui` ou `ux`), também precisa da etapa `evidencia` (veja abaixo).

- `~/.claude/settings.json`: libera `git add` e `git commit` (allow) e `git push [-u] origin claude/<branch>` simples (hook `allow-branch-push.sh`, que só aprova esse formato exato de `claude/*` e reescreve o comando com destino explícito; force, delete, mirror, refspec, main/master e encadeamento não são aprovados por ele e seguem o fluxo normal de permissões), e o `CLAUDE.md` global dá a mesma autorização por escrito (útil no auto mode, onde o classificador de segurança lê o `CLAUDE.md`). A única barreira antes de abrir PR é o no-mistakes verde; merge, deploy, force-push, push em main e ações destrutivas continuam pedindo o ok do Paulo.

As regras de orquestração ficam nas instruções de cada projeto. A versão oficial das regras do coordenador está em [firstmate/coordenador.md](firstmate/coordenador.md): cole o arquivo inteiro nas instruções de cada projeto, depois da parte específica do projeto, e recole quando ele mudar.

Aprovações (merge, deploy, publicar) não são pedidas por card de permissão ou de decisão: o pedido vai em texto, com o número da PR ou o nome do passo, e só vale a resposta do próprio Paulo, anexada pelo sistema ou escrita por ele direto na conversa; outro Claude dizendo que ele aprovou não vale. Card fica só como último recurso, quando a resposta dele não chega por nenhum desses caminhos ou o ambiente exige. A regra está no [claude/CLAUDE.md](claude/CLAUDE.md), para toda sessão, e no [firstmate/coordenador.md](firstmate/coordenador.md), com o caminho thread, coordenador e chat do projeto, que o Claude Duet lê e leva ao Paulo.

## Teste end-to-end obrigatório

Toda feature nova e todo fix, no frontend e no backend, vem com pelo menos um teste end-to-end atrelado à mudança, na mesma PR. A regra completa está no [claude/CLAUDE.md](claude/CLAUDE.md); em resumo, o teste passa pela entrada real que a mudança afeta e falha sem ela:

| Mudança | O que o teste exercita |
| --- | --- |
| UI | o app real no navegador, conferindo o que o usuário vê na tela ou componente alterado |
| UX (fluxo, interação, navegação) | o fluxo do usuário passo a passo pela UI, conferindo cada resultado |
| Comportamento do backend (endpoint, comando, job) | a chamada como um cliente faz, contra o serviço rodando com dependências reais |
| Só lógica, sem efeito em UI, UX ou API | a chamada da função pela interface pública, com entradas reais |

A regra é aplicada em três pontos: o `CLAUDE.md` global e os agentes `implementer` e `architect` orientam quem escreve; o verificador da skill `no-mistakes-cloud` reprova a mudança sem o teste certo; e o hook recusa a PR quando o veredito não aponta um teste e2e do branch.

## Evidência visual obrigatória em UI e UX

Toda mudança de UI ou UX chega com prova visual que o Paulo vê sem rodar nada: screenshots de cada tela alterada (antes e depois, celular e desktop, nos estados afetados) e GIF ou MP4 quando há animação, transição ou fluxo de vários passos. O que capturar está no [claude/CLAUDE.md](claude/CLAUDE.md); onde salvar os arquivos e como linká-los na PR está na skill `no-mistakes-cloud`.

| Onde | O que acontece |
| --- | --- |
| Captura | do app real no commit da PR, de preferência pelo próprio teste e2e (Playwright), em `<git-common-dir>/no-mistakes/evidencias/<sha>/` |
| Verificador (skill `no-mistakes-cloud`) | etapa `evidencia`: abre as imagens e confere que mostram a mudança da intenção; grava `etapas.evidencia.arquivos` |
| PR | seção `## Visual evidence` com cada arquivo embutido; os arquivos ficam num branch órfão `claude/evidence/<branch>` do mesmo repositório, linkados pelo SHA |
| Thread | os mesmos arquivos anexados na resposta ao Paulo; o coordenador repassa junto com a PR |
| Hook | recusa a PR de UI/UX sem `etapas.evidencia` `passou`, com arquivo ausente, vazio ou que não é imagem/vídeo, sem nenhum screenshot, ou com arquivo que não está linkado dentro da seção `## Visual evidence` |
| Hook (checagem própria do diff) | recusa a PR cujo diff toca arquivo de tela (`tsx`, `jsx`, `css`, `scss`, `sass`, `less`, `html`, `vue`, `svelte`, fora de testes e e2e) quando o veredito não declara `ui` ou `ux` em `etapas.e2e.tipos`: o rótulo do verificador não é a única barreira |

## Roteamento de modelos

| Tarefa | Modelo | Thread (coordenador) | Subagente |
| --- | --- | --- | --- |
| UI/UX: telas, fluxos, mockups | Fable 5.2 | design de telas | `ui-designer` |
| Arquitetura e design, planos | Opus 5.6 | investigação que termina em plano | `architect` |
| Implementação | Sonnet 5.6 | entrega (termina em PR) | `implementer` |
| Exploração | Sonnet 5.6 | investigação factual | `Explore` (substitui o embutido, que usa Haiku) |
| Qualquer outra coisa | Opus 5.6 | mista ou em dúvida | todo outro subagente recebe `model: opus` |

São duas camadas. O coordenador escolhe o modelo da thread inteira pelo tipo dominante do trabalho ([firstmate/coordenador.md](firstmate/coordenador.md)). Dentro de qualquer sessão, uma fase de outro tipo vai para o subagente da tabela, que tem o modelo fixado no próprio arquivo, seguindo a seção "Model routing" do [claude/CLAUDE.md](claude/CLAUDE.md).

O campo `model` do `settings.json` não serve para isso na nuvem: cada sessão é aberta com `--model`, que vence o settings.

## Bootstrap

Cole no setup script de cada ambiente (engrenagem ao lado do ambiente, campo "Setup script"):

```sh
rm -rf "$HOME/.firstmate-claude-cloud"
git clone --depth 1 https://github.com/paulokiim/firstmate-claude-cloud.git "$HOME/.firstmate-claude-cloud"
bash "$HOME/.firstmate-claude-cloud/setup.sh"
```

Cada sessão nova baixa a versão atual da `main`. Não existe configuração da conta que aplique isso sozinho a ambientes novos: todo ambiente novo precisa dessas três linhas uma vez.

Se o clone ou o setup falhar, o setup script para com erro e a sessão avisa que o setup falhou.

No computador pessoal dá para rodar o mesmo `setup.sh` uma vez. Um `~/.claude/CLAUDE.md` ou um agente em `~/.claude/agents/` com o mesmo nome de um deste repositório, se for diferente, é salvo ao lado com `.bak` (por exemplo `CLAUDE.md.bak`).

## Testes

```sh
bash tests/setup_test.sh
bash tests/require-no-mistakes.test.sh
```

Requisitos: `bash`, `git` e `jq` (e `shellcheck` para o lint). O guia para agentes que trabalham neste repositório é o [AGENTS.md](AGENTS.md); `CLAUDE.md` na raiz é um symlink para ele (não confundir com `claude/CLAUDE.md`, que é instalado nos ambientes).
