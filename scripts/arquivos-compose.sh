# shellcheck shell=bash
# Escolhe o Caddyfile (MODELO) e os arquivos do compose (ARQS) conforme o MODO.
# Nao roda sozinho: quem usa faz  . "$RAIZ/scripts/arquivos-compose.sh"
# depois de carregar o .env.
#
# Existe para a sincronizacao e o atualizar.sh nunca discordarem: se um deles
# subir a stack com outro conjunto de arquivos, porta que deveria estar fechada
# fica aberta.
case "${MODO:-oracle}" in
  tunel|tailscale)
    # Nos dois casos o Caddy so roteia, em HTTP, escutando apenas no 127.0.0.1.
    # Quem publica para fora e o cloudflared ou o 'tailscale serve', na mesma
    # maquina. Usar o Caddyfile.dominio aqui seria erro: ele tentaria tirar
    # certificado e falharia para sempre, porque nao ha porta 80 vinda de fora.
    if [ "$MODO" = "tunel" ] && [ -z "${DOMINIO:-}" ]; then
      echo "MODO=tunel exige DOMINIO no .env"; exit 1
    fi
    MODELO="caddy/Caddyfile.ip"
    ARQS="-f docker-compose.yml -f compose/tunel.yml"
    ;;
  rede)
    MODELO="caddy/Caddyfile.ip"
    ARQS="-f docker-compose.yml -f compose/rede.yml"
    ;;
  *)
    if [ -n "${DOMINIO:-}" ]; then
      MODELO="caddy/Caddyfile.dominio"
      ARQS="-f docker-compose.yml"
    else
      MODELO="caddy/Caddyfile.ip"
      ARQS="-f docker-compose.yml -f compose/portas-ip.yml"
    fi
    ;;
esac
