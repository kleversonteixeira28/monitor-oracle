#!/usr/bin/env bash
# Mostra o IP desta maquina na rede da empresa.
# "hostname -I" sozinho nao serve: depois do Docker ele lista tambem as redes
# internas dos containers. A rota de saida diz qual e o IP de verdade.
set -uo pipefail
IP="$(ip -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p' | head -1)"
[ -n "$IP" ] || IP="$(hostname -I | awk '{print $1}')"
echo "${IP:-localhost}"
