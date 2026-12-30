#!/usr/bin/env bash
# Gera a ISO: Ubuntu Server oficial + as respostas da instalacao + este
# repositorio dentro.
#
#   bash iso/gerar-iso.sh            grava monitor-empresa.iso na pasta atual
#
# Precisa de Linux com xorriso, git e ubuntu-keyring. Quem roda normalmente e o
# GitHub (.github/workflows/iso.yml), entao nao e preciso ter Linux em casa.
set -euo pipefail

SERIE="${SERIE:-26.04}"
SITE="https://releases.ubuntu.com/$SERIE"
ORIGEM="https://github.com/kleversonteixeira28/monitor-oracle.git"

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SAIDA="${SAIDA:-$PWD/monitor-empresa.iso}"
OBRA="${OBRA:-$PWD/obra-iso}"
mkdir -p "$OBRA"

log() { printf '\n==> %s\n' "$*"; }

# ------------------------------------------------------------- 1. ISO oficial
log "Procurando a versao mais nova do Ubuntu Server $SERIE"
curl -fsS "$SITE/SHA256SUMS" -o "$OBRA/SHA256SUMS"
curl -fsS "$SITE/SHA256SUMS.gpg" -o "$OBRA/SHA256SUMS.gpg"
# A soma so vale se a lista for mesmo da Canonical.
gpgv --keyring /usr/share/keyrings/ubuntu-archive-keyring.gpg "$OBRA/SHA256SUMS.gpg" "$OBRA/SHA256SUMS"

OFICIAL="$(sed -n 's/.*\*\(ubuntu-.*-live-server-amd64\.iso\)$/\1/p' "$OBRA/SHA256SUMS" | sort -V | tail -1)"
echo "    $OFICIAL"
[ -f "$OBRA/$OFICIAL" ] || curl -fL --retry 3 -sS "$SITE/$OFICIAL" -o "$OBRA/$OFICIAL"
(cd "$OBRA" && grep "\*$OFICIAL\$" SHA256SUMS | sha256sum -c -)

# ------------------------------------------------------------- 2. repositorio
# O ramo de onde a ISO nasce e o que o servidor vai acompanhar para sempre
# (sincronizar.sh). ISO para usar de verdade sai do main.
RAMO="$(git -C "$RAIZ" rev-parse --abbrev-ref HEAD)"
[ "$RAMO" != "HEAD" ] || { echo "ERRO: o repositorio precisa estar num ramo"; exit 1; }
log "Empacotando o repositorio (ramo $RAMO)"
rm -rf "$OBRA/pacote" && mkdir -p "$OBRA/pacote"
git clone --quiet --branch "$RAMO" "file://$RAIZ" "$OBRA/pacote/monitor"
git -C "$OBRA/pacote/monitor" remote set-url origin "$ORIGEM"
tar -czf "$OBRA/repositorio.tar.gz" --owner=0 --group=0 -C "$OBRA/pacote" monitor

# --------------------------------------------------------- 3. menu de arranque
log "Ajustando o menu de arranque"
xorriso -osirrox on -indev "$OBRA/$OFICIAL" \
  -extract /boot/grub/grub.cfg "$OBRA/grub.cfg" -extract /md5sum.txt "$OBRA/md5sum.txt" 2>/dev/null
chmod u+w "$OBRA/grub.cfg" "$OBRA/md5sum.txt"
grep -q 'Try or Install Ubuntu Server' "$OBRA/grub.cfg" \
  || { echo "ERRO: o menu da ISO oficial mudou; reveja este script"; exit 1; }
sed -i 's/Try or Install Ubuntu Server/Instalar o monitor da empresa/' "$OBRA/grub.cfg"
# O instalador confere os arquivos do pen drive por esta lista.
NOVA="$(md5sum "$OBRA/grub.cfg" | cut -d' ' -f1)"
sed -i "s|^[0-9a-f]*  \./boot/grub/grub\.cfg\$|$NOVA  ./boot/grub/grub.cfg|" "$OBRA/md5sum.txt"

# ---------------------------------------------------------------- 4. gravacao
log "Gravando $SAIDA"
rm -f "$SAIDA"
# "-boot_image any replay" repete o arranque da original: serve para PC antigo
# (BIOS), PC novo (UEFI), pen drive e VM.
xorriso -indev "$OBRA/$OFICIAL" -outdev "$SAIDA" \
  -boot_image any replay \
  -map "$RAIZ/iso/autoinstall.yaml" /autoinstall.yaml \
  -map "$OBRA/repositorio.tar.gz" /monitor/repositorio.tar.gz \
  -map "$OBRA/grub.cfg" /boot/grub/grub.cfg \
  -map "$OBRA/md5sum.txt" /md5sum.txt \
  -chown_r 0 /autoinstall.yaml /monitor -- 2>&1 | tail -3

(cd "$(dirname "$SAIDA")" && sha256sum "$(basename "$SAIDA")" | tee "$(basename "$SAIDA").sha256")
log "Pronto: $(du -h "$SAIDA" | cut -f1)"
