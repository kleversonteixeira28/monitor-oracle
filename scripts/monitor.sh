#!/usr/bin/env bash
# Porta de entrada do servidor: "sudo monitor" abre o menu e
# "sudo monitor cadastrar" vai direto. O instalar.sh liga este arquivo em
# /usr/local/bin/monitor.
set -uo pipefail
RAIZ="${RAIZ:-/opt/monitor}"
export RAIZ

if [ "$(id -u)" != "0" ]; then
  echo "  Rode com sudo:  sudo monitor $*"
  exit 1
fi

# Primeira vez: a planilha nasce com as linhas de exemplo.
if [ ! -f "$RAIZ/dados/equipamentos.csv" ]; then
  mkdir -p "$RAIZ/dados"
  cp "$RAIZ/modelos/equipamentos.csv" "$RAIZ/dados/equipamentos.csv"
fi

fazer() {
  local comando="$1"; shift
  case "$comando" in
    estado)    bash "$RAIZ/scripts/raio-x.sh" ;;
    senhas)    bash "$RAIZ/scripts/senhas.sh" ;;
    procurar)  python3 "$RAIZ/scripts/procurar.py" "$@" ;;
    planilha)  nano "$RAIZ/dados/equipamentos.csv" ;;
    cadastrar) python3 "$RAIZ/scripts/cadastrar.py" "$@" ;;
    alertas)   python3 "$RAIZ/scripts/alertas.py" "$@" ;;
    backup)    bash "$RAIZ/scripts/backup.sh" ;;
    atualizar) bash "$RAIZ/scripts/atualizar.sh" ;;
    *)
      echo "  Comandos: estado senhas procurar planilha cadastrar alertas backup atualizar"
      return 1 ;;
  esac
}

if [ $# -gt 0 ]; then
  fazer "$@"
  exit $?
fi

while true; do
  cat <<'TXT'

  MONITOR DA EMPRESA
  ------------------------------------------------
   1  Estado do servidor
   2  Enderecos e senhas
   3  Procurar equipamentos na rede
   4  Abrir a planilha de equipamentos
   5  Cadastrar os equipamentos da planilha
   6  Ligar avisos no Telegram
   7  Ligar avisos por e-mail
   8  Fazer backup agora
   0  Sair
  ------------------------------------------------
TXT
  read -r -p "  Opcao: " opcao || exit 0
  case "$opcao" in
    1) fazer estado ;;
    2) fazer senhas ;;
    3) read -r -p "  Faixa (Enter = esta rede; ex: 192.168.10.0/24): " faixa
       fazer procurar ${faixa:+"$faixa"} ;;
    4) fazer planilha ;;
    5) fazer cadastrar ;;
    6) fazer alertas telegram ;;
    7) fazer alertas email ;;
    8) fazer backup ;;
    0) exit 0 ;;
    *) echo "  Escolha um numero da lista." ;;
  esac
done
