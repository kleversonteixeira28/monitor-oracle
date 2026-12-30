#!/usr/bin/env bash
# Teste da stack no MODO=rede, sem ISO: sobe tudo, cadastra equipamentos de
# mentira (uma impressora SNMP simulada, um servidor Linux com agente, um
# equipamento desligado) e confere que o Zabbix coletou e que o aviso saiu.
#
# Feito para o GitHub (.github/workflows/iso.yml): instala coisas e mexe no
# Docker da maquina. Nao rode no servidor de verdade.
set -euo pipefail
RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export RAIZ
cd "$RAIZ"
PROVAS="${PROVAS:-$RAIZ/provas}"
OBRA="$(mktemp -d)"
mkdir -p "$PROVAS"

log() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
falhou() { printf '\n\033[1;31mFALHOU: %s\033[0m\n' "$*"; exit 1; }
esperar() { # segundos, descricao, comando...
  local limite=$((SECONDS + $1)) oque="$2"; shift 2
  until "$@"; do
    [ "$SECONDS" -lt "$limite" ] || falhou "$oque"
    sleep 5
  done
  echo "    ok: $oque"
}

log "Subindo a stack no MODO=rede"
echo "MODO=rede" > .env
bash scripts/gerar-env.sh
set -a; . ./.env; set +a
. scripts/arquivos-compose.sh
cp "$MODELO" caddy/Caddyfile
docker compose $ARQS up -d --quiet-pull
mkdir -p /var/lib/monitor
esperar 420 "Zabbix configurado" bash scripts/configurar-zabbix.sh
IP="$(bash scripts/ip-local.sh)"
esperar 180 "Grafana responde pelo IP da rede" curl -fsS -o /dev/null "http://$IP:3000/api/health"
curl -fsS -o /dev/null "http://$IP:8080/" || falhou "Zabbix nao respondeu pelo IP da rede"

log "Impressora simulada (SNMP) e agente Linux"
pip install --quiet --break-system-packages snmpsim-lextudio
mkdir -p "$OBRA/snmp"
cat > "$OBRA/snmp/public.snmprec" <<'SNMP'
1.3.6.1.2.1.1.1.0|4|HP ETHERNET MULTI-ENVIRONMENT, JETDIRECT, LaserJet de teste
1.3.6.1.2.1.1.5.0|4|IMPRESSORA-TESTE
1.3.6.1.2.1.25.3.2.1.3.1|4|HP LaserJet de teste
1.3.6.1.2.1.25.3.5.1.1.1|2|3
1.3.6.1.2.1.43.10.2.1.4.1.1|65|12345
1.3.6.1.2.1.43.11.1.1.4.1.1|2|3
1.3.6.1.2.1.43.11.1.1.4.1.2|2|3
1.3.6.1.2.1.43.11.1.1.4.1.3|2|4
1.3.6.1.2.1.43.11.1.1.6.1.1|4|Toner preto
1.3.6.1.2.1.43.11.1.1.6.1.2|4|Cilindro
1.3.6.1.2.1.43.11.1.1.6.1.3|4|Recipiente de residuo
1.3.6.1.2.1.43.11.1.1.8.1.1|2|2000
1.3.6.1.2.1.43.11.1.1.8.1.2|2|12000
1.3.6.1.2.1.43.11.1.1.8.1.3|2|100
1.3.6.1.2.1.43.11.1.1.9.1.1|2|100
1.3.6.1.2.1.43.11.1.1.9.1.2|2|9000
1.3.6.1.2.1.43.11.1.1.9.1.3|2|5
SNMP
SIMULADOR="$(command -v snmpsim-command-responder)"
# O simulador larga o root e vira "nobody": precisa entrar na pasta.
mkdir -p "$OBRA/cache" && chmod 755 "$OBRA" && chmod 777 "$OBRA/cache"
# No IP certo, e nao em 0.0.0.0: senao a resposta sai com o IP da rede do Docker
# e o Zabbix descarta.
"$SIMULADOR" --process-user=nobody --process-group=nogroup --data-dir="$OBRA/snmp" \
  --cache-dir="$OBRA/cache" --agent-udpv4-endpoint="$IP:161" > "$PROVAS/snmpsim.log" 2>&1 &
apt-get install -y -qq snmp >/dev/null
esperar 60 "impressora simulada responde" snmpget -v2c -c public -t1 -r0 "$IP" .1.3.6.1.2.1.1.5.0
# Monitor e monitorado sao a mesma maquina so neste teste, entao o agente ve o
# IP do container em vez do IP do servidor.
bash agentes/instalar-agente-linux.sh "$(docker inspect -f '{{.NetworkSettings.Networks.monitor.IPAddress}}' zabbix-server)"

log "Planilha com erro nao cadastra nada"
printf 'nome;ip;tipo\nSem ip;;switch\nTipo errado;10.0.0.1;geladeira\n' > "$OBRA/ruim.csv"
if python3 scripts/cadastrar.py "$OBRA/ruim.csv"; then falhou "aceitou planilha errada"; fi

log "Planilha salva pelo Excel em portugues (acento no formato antigo)"
printf 'Nome;IP;Tipo;Grupo;Comunidade;Porta;Alertar;Observa\xe7\xe3o\r\nImpressora do 2\xba andar;%s;Impressora;;;;;teste\r\nServidor Linux;%s;servidor linux;;;;;\r\nC\xe2mera desligada;192.168.254.253;c\xe2mera;;;554;sim;\r\nExemplo;192.0.2.10;switch;;;;;\r\n' "$IP" "$IP" > "$OBRA/boa.csv"
python3 scripts/cadastrar.py "$OBRA/boa.csv"
echo "    de novo, para provar que atualiza em vez de duplicar:"
python3 scripts/cadastrar.py "$OBRA/boa.csv"
echo "    trocando o tipo de um equipamento (SNMP -> ping) e voltando:"
sed 's/;Impressora;/;ping;/' "$OBRA/boa.csv" > "$OBRA/troca.csv"
python3 scripts/cadastrar.py "$OBRA/troca.csv"
python3 scripts/cadastrar.py "$OBRA/boa.csv"

log "Todos os tipos da planilha existem neste Zabbix"
python3 - "$OBRA/todos.csv" <<'PY'
import sys
sys.path.insert(0, "scripts")
import planilha
linhas = [dict.fromkeys(planilha.COLUNAS, "") for _ in planilha.TIPOS]
for n, (linha, tipo) in enumerate(zip(linhas, planilha.TIPOS), 1):
    linha.update(nome=f"tipo {tipo}", ip=f"192.168.254.{n}", tipo=tipo, alertar="nao")
planilha.gravar(sys.argv[1], linhas)
PY
python3 scripts/cadastrar.py "$OBRA/todos.csv"

log "Avisos por e-mail"
cat > "$OBRA/correio.py" <<'PY'
import email, email.policy, socketserver, sys
class Carta(socketserver.StreamRequestHandler):
    def handle(self):
        diz = lambda t: self.wfile.write(t.encode() + b"\r\n")
        diz("220 teste")
        while linha := self.rfile.readline():
            comando = linha[:4].upper()
            if comando == b"DATA":
                diz("354 ok")
                carta = b""
                while (linha := self.rfile.readline()) not in (b".\r\n", b""):
                    carta += linha
                # O Zabbix manda assunto e texto codificados: grava ja legivel.
                carta = email.message_from_bytes(carta, policy=email.policy.default)
                texto = carta.get_body(("plain",)).get_content()
                with open(sys.argv[1], "a", encoding="utf-8") as caixa:
                    caixa.write(f"ASSUNTO: {carta['subject']}\n{texto}\n---\n")
                diz("250 ok")
            elif comando == b"QUIT":
                diz("221 tchau"); return
            else:
                diz("250 ok")
class Servidor(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
Servidor(("0.0.0.0", 2525), Carta).serve_forever()
PY
CAIXA="$PROVAS/caixa-de-entrada.txt"; : > "$CAIXA"
python3 "$OBRA/correio.py" "$CAIXA" &
sleep 2
python3 scripts/alertas.py email --servidor "$IP" --porta 2525 --usuario "" --de monitor@teste.local --para ti@teste.local
grep -q "Teste do monitor" "$CAIXA" || falhou "o e-mail de teste nao chegou"

log "Conferindo a coleta"
cat > "$OBRA/valor.py" <<'PY'
import sys
sys.path.insert(0, "scripts")
from zabbix_api import Zabbix
host, chave, esperado = sys.argv[1:4]
itens = Zabbix().chamar("item.get", {
    "output": ["lastvalue", "lastclock", "error"], "selectHosts": ["name"],
    "filter": {"key_": chave}, "host": host})
achado = [i for i in itens if i["lastclock"] != "0"]
certo = achado and (esperado == "*" or float(achado[0]["lastvalue"]) == float(esperado))
if not certo:
    print("   ainda nao:", host, chave, itens)
sys.exit(not certo)
PY
valor() { python3 "$OBRA/valor.py" "$@"; }
IMPRESSORA="Impressora do 2o andar"
# Sem forcar nada: o cadastrar.py promete os primeiros dados em 5 minutos.
esperar 300 "paginas impressas = 12345" valor "$IMPRESSORA" impressora.paginas 12345
esperar 300 "toner = 5%" valor "$IMPRESSORA" "impressora.suprimento[1]" 5
esperar 60 "cilindro = 75%" valor "$IMPRESSORA" "impressora.suprimento[2]" 75
if valor "$IMPRESSORA" "impressora.suprimento[3]" "*"; then falhou "o recipiente de residuo nao podia entrar"; fi
esperar 300 "agente Linux respondendo" valor "Servidor Linux" "zabbix[host,agent,available]" 1
esperar 300 "camera desligada = fora" valor "Camera desligada" icmpping 0

log "Conferindo os avisos"
esperar 420 "aviso da camera fora do ar" grep -aq "PROBLEMA: .*mera desligada" "$CAIXA"
esperar 300 "aviso do toner" grep -aq "Suprimento acabando: Toner preto" "$CAIXA"

log "Procurar na rede"
cp "$OBRA/boa.csv" "$OBRA/procurar.csv"
REDE="$(docker network inspect monitor -f '{{(index .IPAM.Config 0).Subnet}}')"
python3 scripts/procurar.py "$REDE" --planilha "$OBRA/procurar.csv"
python3 - "$OBRA/procurar.csv" <<'PY'
import sys
sys.path.insert(0, "scripts")
import planilha
linhas = [l for _, l in planilha.ler(sys.argv[1])]
assert len(linhas) > 8, f"achou pouco: {len(linhas)}"
assert linhas[0]["nome"].endswith("andar"), "perdeu as linhas que ja existiam"
print(f"    ok: {len(linhas)} linhas na planilha")
PY

log "Backup"
bash scripts/backup.sh
ls -lh backups

log "Stack aprovada"
