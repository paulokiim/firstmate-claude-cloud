#!/usr/bin/env bash
# Teste end-to-end do Codex: roda o setup.sh de verdade (npm) num $HOME e num prefixo npm
# temporários e confere que o plugin openai/codex-plugin-cc enxerga o CLI instalado. Precisa de
# rede (registry.npmjs.org e github.com). A chegada do plugin pela conta claude.ai não é testável aqui.
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail() { echo "FALHOU: $*" >&2; exit 1; }

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
home="$tmp/home" prefix="$tmp/npm" shim="$tmp/shim"
mkdir -p "$home" "$prefix/bin" "$shim"
# Esconde um codex já instalado na máquina, para o setup ter de instalar o dele.
printf '#!/bin/sh\nexit 127\n' > "$shim/codex"
chmod +x "$shim/codex"

# Ambiente limpo: só o que uma sessão precisa para sair para a rede.
keep=()
for v in HTTP_PROXY HTTPS_PROXY NO_PROXY http_proxy https_proxy no_proxy SSL_CERT_FILE NODE_EXTRA_CA_CERTS; do
  [ -z "${!v:-}" ] || keep+=("$v=${!v}")
done
run() { env -i HOME="$home" PATH="$prefix/bin:$shim:$PATH" npm_config_prefix="$prefix" "${keep[@]}" "$@"; }

start=$SECONDS
run bash "$repo_dir/setup.sh" >"$tmp/first.log" 2>&1 || { cat "$tmp/first.log" >&2; fail "setup.sh falhou"; }
took=$((SECONDS - start))
grep -q "Codex CLI instalado" "$tmp/first.log" || { cat "$tmp/first.log" >&2; fail "Codex CLI não instalado"; }
[ "$took" -lt 240 ] || fail "setup.sh levou ${took}s, perto do limite de 5 minutos"
run bash "$repo_dir/setup.sh" >"$tmp/second.log" 2>&1 || { cat "$tmp/second.log" >&2; fail "segunda rodada falhou"; }
grep -q "Codex CLI já instalado" "$tmp/second.log" || fail "segunda rodada reinstalou o Codex"

[ -x "$prefix/bin/codex" ] || fail "codex fora do prefixo npm"
version="$(run codex --version 2>/dev/null)"
case "$version" in "codex-cli "*) ;; *) fail "codex instalado não responde: $version" ;; esac
[ ! -e "$home/.codex/auth.json" ] || fail "setup criou um auth.json"
! run codex login status >/dev/null 2>&1 || fail "ambiente novo já veio logado"

# O plugin (aqui clonado, numa sessão ele vem da conta) encontra o CLI, sem login e sem revisão obrigatória.
git clone -q --depth 1 https://github.com/openai/codex-plugin-cc.git "$tmp/plugin"
status="$(cd "$tmp" && run node "$tmp/plugin/plugins/codex/scripts/codex-companion.mjs" setup --json)"
[ "$(jq -r .codex.available <<<"$status")" = true ] || fail "plugin não enxerga o Codex CLI: $status"
[ "$(jq -r .auth.loggedIn <<<"$status")" = false ] || fail "plugin diz que há login"
[ "$(jq -r .reviewGateEnabled <<<"$status")" = false ] || fail "revisão obrigatória ligada"

echo "ok: codex e2e (setup em ${took}s, $version)"
