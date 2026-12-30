#!/usr/bin/env bash
# Escreve os enderecos na tela de login da maquina (a do monitor ligado nela).
# Quem chega na frente do servidor ve o IP sem precisar entrar.
# As senhas NAO aparecem ali de proposito: a tela fica a vista de todo mundo.
set -euo pipefail
RAIZ="${RAIZ:-/opt/monitor}"
IP="$(bash "$RAIZ/scripts/ip-local.sh")"

mkdir -p /etc/issue.d
NOVO="$(cat <<TXT

  MONITOR DA EMPRESA
  ------------------------------------------------------------
  Grafana      http://$IP:3000
  Zabbix       http://$IP:8080
  Uptime Kuma  http://$IP:3001
  Portainer    http://$IP:9000

  Para ver as senhas: entre com o seu usuario e digite
      sudo monitor senhas
  ------------------------------------------------------------

TXT
)"
if [ "$NOVO" != "$(cat /etc/issue.d/monitor.issue 2>/dev/null)" ]; then
  printf '%s\n' "$NOVO" > /etc/issue.d/monitor.issue
  agetty --reload 2>/dev/null || true
fi
