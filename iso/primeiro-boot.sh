#!/usr/bin/env bash
# Primeiro boot da maquina instalada pela ISO. Quem chama e o
# monitor-primeiro-boot.service, e ele repete a cada minuto ate dar certo.
# Acompanhe com:  sudo tail -f /var/log/monitor-instalacao.log
set -euo pipefail
export RAIZ="/opt/monitor"
# systemd nao define HOME, e o "git config --global" precisa dele.
export HOME=/root
# O instalar.sh termina imprimindo as senhas, e elas caem neste log.
chmod 600 /var/log/monitor-instalacao.log

avisar_na_tela() {
  mkdir -p /etc/issue.d
  printf '\n  MONITOR DA EMPRESA\n  %s\n  Detalhes: sudo tail -f /var/log/monitor-instalacao.log\n\n' "$1" \
    > /etc/issue.d/monitor.issue
  agetty --reload 2>/dev/null || true
}

echo
echo "######## $(date '+%d/%m/%Y %H:%M') - primeiro boot"

# O instalador do Ubuntu, usando LVM, deixa parte do disco sem uso. O historico
# do Zabbix cresce, entao o sistema fica com o disco inteiro.
DISCO="$(findmnt -no SOURCE /)"
if lvs "$DISCO" >/dev/null 2>&1 && [ "$(vgs --noheadings -o vg_free_count "$(lvs --noheadings -o vg_name "$DISCO" | tr -d ' ')" | tr -d ' ')" != "0" ]; then
  echo "==> Usando o espaco livre do disco"
  lvextend -r -l +100%FREE "$DISCO"
fi

if ! curl -fsS --max-time 15 -o /dev/null https://download.docker.com/linux/ubuntu/; then
  echo "sem internet; tento de novo em 1 minuto"
  avisar_na_tela "SEM INTERNET. A instalacao continua sozinha quando ela voltar."
  exit 1
fi

avisar_na_tela "INSTALANDO. Leva de 10 a 30 minutos, conforme a internet."

# MODO definido antes do gerar-env.sh: ele nunca muda chave que ja existe.
if [ ! -f "$RAIZ/.env" ]; then
  (umask 077; echo "MODO=rede" > "$RAIZ/.env")
fi

# O usuario que voce criou na instalacao e sempre o 1000.
SUDO_USER="$(getent passwd 1000 | cut -d: -f1)"
export SUDO_USER

if ! bash "$RAIZ/instalar.sh"; then
  avisar_na_tela "A INSTALACAO PAROU NUM ERRO. Vai tentar de novo em 1 minuto."
  exit 1
fi
