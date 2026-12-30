#!/usr/bin/env bash
# Instala o agente do Zabbix num Ubuntu ou Debian que vai ser monitorado.
#   sudo bash instalar-agente-linux.sh 192.168.0.10      (IP do monitor)
set -euo pipefail

MONITOR="${1:-}"
[ "$(id -u)" = "0" ] || { echo "rode com sudo"; exit 1; }
[ -n "$MONITOR" ] || { echo "uso: sudo bash $0 IP-DO-MONITOR"; exit 1; }

. /etc/os-release
case "$ID" in
  ubuntu|debian) ;;
  *) echo "este instalador e para Ubuntu e Debian; aqui e $PRETTY_NAME"; exit 1 ;;
esac

export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
# Do repositorio da propria Zabbix: o Ubuntu 24.04 deixou de trazer o agente.
PACOTE="$(mktemp -d)/zabbix-release.deb"
apt-get update -qq
apt-get install -y -qq curl ca-certificates >/dev/null
curl -fsSL -o "$PACOTE" \
  "https://repo.zabbix.com/zabbix/7.0/$ID/pool/main/z/zabbix-release/zabbix-release_latest_7.0+$ID${VERSION_ID}_all.deb"
dpkg -i "$PACOTE" >/dev/null
apt-get update -qq
apt-get install -y -qq zabbix-agent >/dev/null

# So o IP do monitor pode perguntar alguma coisa a este agente.
CONF=/etc/zabbix/zabbix_agentd.conf
sed -i "s|^Server=.*|Server=$MONITOR|; s|^ServerActive=.*|ServerActive=$MONITOR|; s|^Hostname=.*|Hostname=$(hostname)|" "$CONF"
systemctl enable zabbix-agent >/dev/null 2>&1
systemctl restart zabbix-agent

if command -v ufw >/dev/null && LC_ALL=C ufw status | grep -q '^Status: active'; then
  ufw allow from "$MONITOR" to any port 10050 proto tcp >/dev/null
fi

echo
echo "  Pronto. Agora ponha esta maquina na planilha:"
echo "    nome: $(hostname)    ip: $(hostname -I | awk '{print $1}')    tipo: servidor-linux"
echo
