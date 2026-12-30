#!/usr/bin/env bash
# Instala a ISO numa maquina virtual, do disco vazio ate os paineis no ar.
#   bash iso/testar-iso.sh monitor-empresa.iso
# Precisa de KVM. Quem roda e o GitHub (.github/workflows/iso.yml).
set -euo pipefail
RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ISO="$(realpath "$1")"
PROVAS="${PROVAS:-$PWD/provas}"
OBRA="${OBRA:-$PWD/obra-teste}"
mkdir -p "$PROVAS" "$OBRA"

log() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
falhou() { printf '\n\033[1;31mFALHOU: %s\033[0m\n' "$*"; exit 1; }
MAQUINA=(qemu-system-x86_64 -enable-kvm -cpu host -display none -vga std)
VM=("${MAQUINA[@]}" -smp 4 -m 6144)

foto() { # tomada do monitor do qemu, arquivo
  printf 'screendump %s\n' "$OBRA/$2.ppm" | socat - "UNIX-CONNECT:$1" >/dev/null
  sleep 2
  convert "$OBRA/$2.ppm" "$PROVAS/$2"
}

# --------------------------------------------- 1. a ISO liga e mostra as telas
# Sem nenhuma resposta extra: e o que voce vai ver no PC de verdade.
mostrar_telas() { # bios|uefi
  local extra=() mon="$OBRA/mon-$1" disco="$OBRA/vazio-$1.qcow2" pid
  if [ "$1" = uefi ]; then extra=(-bios /usr/share/ovmf/OVMF.fd); fi
  qemu-img create -q -f qcow2 "$disco" 40G
  "${MAQUINA[@]}" -smp 2 -m 4096 "${extra[@]}" -cdrom "$ISO" -drive "file=$disco,if=virtio" \
    -nic user,model=virtio -monitor "unix:$mon,server,nowait" &
  pid=$!
  sleep 12;  foto "$mon" "menu-$1.png"
  printf 'sendkey ret\n' | socat - "UNIX-CONNECT:$mon" >/dev/null
  sleep 150; foto "$mon" "primeira-tela-$1.png"
  kill "$pid"; wait "$pid" 2>/dev/null || true
  rm -f "$disco"
}
log "Ligando a ISO em BIOS e em UEFI"
mostrar_telas bios & BIOS=$!
mostrar_telas uefi & UEFI=$!
wait "$BIOS" || falhou "a ISO nao ligou em BIOS"
wait "$UEFI" || falhou "a ISO nao ligou em UEFI"

# -------------------------------------------------- 2. instalacao sem perguntas
log "Preparando as respostas das telas"
SENHA="$(openssl rand -hex 12)"
ssh-keygen -q -t ed25519 -N '' -f "$OBRA/chave" <<< y >/dev/null
# Mesmo autoinstall.yaml da ISO, so que com as tres telas ja respondidas.
python3 - "$RAIZ/iso/autoinstall.yaml" "$OBRA" "$(openssl passwd -6 "$SENHA")" <<'PY'
import sys, yaml
respostas, obra, senha = sys.argv[1:]
tudo = yaml.safe_load(open(respostas))
auto = tudo["autoinstall"]
del auto["interactive-sections"]
auto["identity"] = {"hostname": "monitor-teste", "username": "tecnico", "password": senha}
# LVM e o que a tela do instalador sugere: assim o aumento do disco e testado.
auto["storage"] = {"layout": {"name": "lvm"}}
auto["ssh"]["authorized-keys"] = [open(f"{obra}/chave.pub").read().strip()]
auto["shutdown"] = "poweroff"
with open(f"{obra}/user-data", "w") as saida:
    saida.write("#cloud-config\n" + yaml.safe_dump(tudo))
PY
echo "instance-id: teste" > "$OBRA/meta-data"
cloud-localds "$OBRA/respostas.iso" "$OBRA/user-data" "$OBRA/meta-data"
xorriso -osirrox on -indev "$ISO" -extract /casper/vmlinuz "$OBRA/vmlinuz" \
  -extract /casper/initrd "$OBRA/initrd" 2>/dev/null

log "Instalando no disco vazio"
qemu-img create -q -f qcow2 "$OBRA/disco.qcow2" 60G
timeout 45m "${VM[@]}" -kernel "$OBRA/vmlinuz" -initrd "$OBRA/initrd" \
  -append "autoinstall console=ttyS0" -cdrom "$ISO" \
  -drive "file=$OBRA/disco.qcow2,if=virtio" \
  -drive "file=$OBRA/respostas.iso,if=virtio,format=raw,readonly=on" \
  -nic user,model=virtio -serial "file:$PROVAS/instalacao.log" -no-reboot \
  || falhou "a instalacao nao terminou (veja instalacao.log)"

# ----------------------------------------------------------- 3. primeiro boot
log "Primeiro boot"
"${VM[@]}" -drive "file=$OBRA/disco.qcow2,if=virtio" \
  -nic user,model=virtio,hostfwd=tcp:127.0.0.1:2222-:22,hostfwd=tcp:127.0.0.1:13000-:3000,hostfwd=tcp:127.0.0.1:18080-:8080 \
  -monitor "unix:$OBRA/mon,server,nowait" &
trap 'kill %+ 2>/dev/null || true' EXIT

na_vm() {
  ssh -i "$OBRA/chave" -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    -o ConnectTimeout=5 -o LogLevel=ERROR tecnico@127.0.0.1 "$@"
}
como_root() { printf '%s\n' "$SENHA" | na_vm "sudo -S -p '' $*"; }

LIMITE=$((SECONDS + 2700))
FOTOGRAFEI=0
until na_vm test -f /var/lib/monitor/instalado 2>/dev/null; do
  if [ "$FOTOGRAFEI" = 0 ] && na_vm true 2>/dev/null; then
    sleep 20; foto "$OBRA/mon" "console-instalando.png"; FOTOGRAFEI=1
  fi
  if [ "$SECONDS" -gt "$LIMITE" ]; then
    como_root cat /var/log/monitor-instalacao.log | sed -E 's#(/ ).{24}$#\1***#' | tail -60 || true
    falhou "a instalacao do monitor nao terminou em 45 minutos"
  fi
  sleep 15
done
echo "    instalado"

log "Conferindo"
curl -fsS --retry 30 --retry-delay 10 --retry-all-errors -o /dev/null http://127.0.0.1:13000/api/health
echo "    ok: Grafana"
curl -fsS --retry 10 --retry-delay 10 --retry-all-errors -o /dev/null http://127.0.0.1:18080/
echo "    ok: Zabbix"
printf 'nome;ip;tipo\nRoteador da VM;10.0.2.2;ping\n' | na_vm "cat > equipamentos.csv"
como_root monitor cadastrar equipamentos.csv
como_root monitor estado
[ "$(como_root vgs --noheadings -o vg_free_count | tr -d ' ')" = 0 ] || falhou "sobrou disco sem uso"
echo "    ok: disco inteiro em uso"
[ "$(como_root stat -c %a /opt/monitor/.env)" = 600 ] || falhou ".env aberto para outros usuarios"
na_vm grep -q ':3000' /etc/issue.d/monitor.issue || falhou "a tela da maquina nao mostra o endereco"
sleep 5; foto "$OBRA/mon" "console-pronto.png"

log "ISO aprovada"
