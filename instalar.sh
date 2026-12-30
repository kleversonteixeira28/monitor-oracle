#!/usr/bin/env bash
# Prepara o servidor do zero. Roda no primeiro boot (cloud-init) e pode ser
# rodado de novo a qualquer momento - e idempotente.
#   sudo bash /opt/monitor/instalar.sh
set -euo pipefail

RAIZ="/opt/monitor"
ESTADO="/var/lib/monitor"

log() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
erro() { printf '\n\033[1;31mERRO: %s\033[0m\n' "$*" >&2; exit 1; }

[ "$(id -u)" = "0" ] || erro "rode com sudo"

esperar_apt() {
  local i=0
  # O "unattended-upgrade-shutdown" fica ligado o tempo todo, so esperando a
  # maquina desligar. Procurar pelo nome curto do processo acha ele tambem, e a
  # instalacao esperava 15 minutos por algo que nunca termina.
  while pgrep -x apt-get >/dev/null || pgrep -x apt >/dev/null || pgrep -f 'bin/unattended-upgrade( |$)' >/dev/null; do
    i=$((i + 1)); [ "$i" -gt 90 ] && break
    echo "    aguardando outro apt terminar ($i)"; sleep 10
  done
}

mkdir -p "$ESTADO"

# ---------------------------------------------------------------- 1. pacotes
log "Instalando pacotes base"
esperar_apt
export DEBIAN_FRONTEND=noninteractive

# O needrestart NAO obedece ao DEBIAN_FRONTEND: ele abre uma tela colorida
# perguntando quais servicos reiniciar, e a instalacao fica parada esperando
# alguem apertar Enter - inclusive num servidor sem ninguem na frente.
export NEEDRESTART_MODE=a
export NEEDRESTART_SUSPEND=1
install -d -m 0755 /etc/needrestart/conf.d
cat > /etc/needrestart/conf.d/99-monitor.conf <<'NR'
# Reinicia os servicos sozinho, sem perguntar.
$nrconf{restart} = 'a';
$nrconf{kernelhints} = 0;
NR
apt-get update -qq
apt-get install -y -qq git curl ca-certificates jq ufw fail2ban unattended-upgrades \
  chrony htop ncdu tzdata tmux snmp >/dev/null

# ------------------------------------------------------------------ 2. hora
log "Fuso horario America/Sao_Paulo"
timedatectl set-timezone America/Sao_Paulo || true
systemctl enable --now chrony >/dev/null 2>&1 || true

# ------------------------------------------------------------------- 3. swap
if ! swapon --show | grep -q .; then
  log "Criando swap de 2 GB"
  fallocate -l 2G /swapfile || dd if=/dev/zero of=/swapfile bs=1M count=2048
  chmod 600 /swapfile
  mkswap /swapfile >/dev/null
  swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
  sysctl -qw vm.swappiness=10
  echo 'vm.swappiness=10' > /etc/sysctl.d/99-monitor.conf
fi

# ------------------------------------------------------------------- 4. repo
if [ ! -d "$RAIZ/.git" ]; then
  erro "$RAIZ nao e um clone do repositorio.
  Na Oracle, quem clona e o cloud-init. Numa maquina sua, clone antes:
    sudo git clone https://github.com/kleversonteixeira28/monitor-oracle.git $RAIZ"
fi
cd "$RAIZ"
git config --global --add safe.directory "$RAIZ"

# -------------------------------------------------------------------- 5. env
log "Gerando/completando o .env"
bash "$RAIZ/scripts/gerar-env.sh"

# --------------------------------------------------------------- 6. firewall
# Antes do Docker de proposito: mexer em iptables com o Docker ja rodando
# derruba a rede dos containers no meio do caminho.
log "Configurando o firewall"
bash "$RAIZ/scripts/firewall.sh"

# ----------------------------------------------------------------- 7. docker
if ! command -v docker >/dev/null 2>&1; then
  log "Instalando o Docker (baixa ~120 MB)"
  esperar_apt
  NEEDRESTART_MODE=a DEBIAN_FRONTEND=noninteractive sh -c "$(curl -fsSL https://get.docker.com)"
fi
mkdir -p /etc/docker
# Dentro de uma empresa, as redes que o Docker inventa (172.17 a 172.31) podem
# ser as mesmas de um setor ou filial - e ai o servidor nunca alcanca aqueles
# equipamentos. No MODO=rede ele fica restrito a uma faixa pequena e incomum.
FAIXAS=""
if grep -q '^MODO=rede' "$RAIZ/.env"; then
  FAIXAS='"default-address-pools": [{ "base": "10.213.0.0/16", "size": 24 }],'
fi
cat > /etc/docker/daemon.json <<JSON
{
  $FAIXAS
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" },
  "live-restore": true
}
JSON
systemctl enable --now docker >/dev/null 2>&1 || true
systemctl restart docker
# Na Oracle o usuario e "ubuntu"; num mini PC e o seu. SUDO_USER diz quem
# chamou o sudo.
USUARIO="${SUDO_USER:-ubuntu}"
id -nG "$USUARIO" 2>/dev/null | grep -qw docker || usermod -aG docker "$USUARIO" 2>/dev/null || true

# ----------------------------------------------------------------- 8. ssh/f2b
log "Endurecendo SSH e ligando o fail2ban"
# Desligar a senha SEM ter chave instalada tranca voce para fora da maquina -
# e na Oracle nao ha teclado para consertar. So endurece se houver chave.
CHAVES="$(getent passwd "$USUARIO" | cut -d: -f6)/.ssh/authorized_keys"
if [ -s "$CHAVES" ]; then
  cat > /etc/ssh/sshd_config.d/99-monitor.conf <<'SSH'
PasswordAuthentication no
PermitRootLogin no
X11Forwarding no
SSH
  echo "    login por senha desligado ($USUARIO tem chave)"
else
  cat > /etc/ssh/sshd_config.d/99-monitor.conf <<'SSH'
PermitRootLogin no
X11Forwarding no
SSH
  echo "    ATENCAO: $USUARIO nao tem chave SSH, entao MANTIVE o login por senha."
  echo "    Instale sua chave (ssh-copy-id) e rode este script de novo."
fi
systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null || true

cat > /etc/fail2ban/jail.d/monitor.conf <<'F2B'
[sshd]
enabled = true
maxretry = 5
findtime = 10m
bantime = 1h
F2B
systemctl enable --now fail2ban >/dev/null 2>&1 || true

# Atualizacoes de seguranca sozinhas (sem reboot automatico).
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'AU'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
AU

# --------------------------------------------------------------- 9. systemd
log "Instalando os temporizadores (sincronizacao e backup)"
install -m 644 "$RAIZ/systemd/"*.service "$RAIZ/systemd/"*.timer /etc/systemd/system/
ln -sf "$RAIZ/scripts/monitor.sh" /usr/local/bin/monitor
systemctl daemon-reload

# --------------------------------------------------------------- 10. subir
log "Subindo a stack (a primeira vez baixa ~1,5 GB, leva alguns minutos)"
bash "$RAIZ/scripts/sincronizar.sh" --forcar

# So agora: com a maquina ligada ha mais de 3 min o timer dispara na hora, pega a
# trava da sincronizacao e a linha de cima terminaria sem ter subido nada.
systemctl enable --now monitor-sync.timer monitor-backup.timer >/dev/null

touch "$ESTADO/instalado"
log "Pronto"
bash "$RAIZ/scripts/senhas.sh"
