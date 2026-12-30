# Monitoramento na Oracle Cloud (gratis)

Zabbix, Grafana, Prometheus, Uptime Kuma e Portainer em Docker, num Ubuntu.
A mesma stack roda em varios lugares, mudando uma linha do `.env`:

| Onde | `MODO` | Como e acessado |
|---|---|---|
| Oracle Cloud Always Free | `oracle` | IP publico, HTTPS pelo Caddy |
| Maquina sua (mini PC na loja) | `tunel` | Cloudflare Tunnel, sem abrir porta no roteador |
| Maquina sua, so para voce | `tailscale` | rede privada Tailscale, sem dominio e sem DNS |
| Dentro de uma empresa | `rede` | IP e porta, na rede local. E o que a ISO instala |
| Seu PC, so para testar | — | `local/testar-local.sh`, em `localhost` |

A ideia central: **o servidor nao guarda configuracao.** Ele clona este
repositorio no primeiro boot, se instala sozinho, e depois puxa daqui de 5 em
5 minutos. Voce muda um arquivo no PC, da `git push`, e o servidor vira aquilo.
Se ele morrer, voce cria outro com o mesmo cloud-init e em ~10 minutos esta
tudo de volta (menos o historico, que vem do backup).

---

## O que sobe

| Servico | Para que serve |
|---|---|
| **Zabbix 7** | monitoramento classico: servidores, switches, impressoras, SNMP, alertas |
| **Grafana** | os graficos, lendo do Zabbix e do Prometheus |
| **Prometheus + node-exporter + cAdvisor** | metricas da maquina e de cada container |
| **Uptime Kuma** | "meu site esta no ar?" — checagem externa, com alerta no Telegram |
| **Portainer** | mexer nos containers pelo navegador |
| **Caddy** | porta de entrada unica, com HTTPS automatico se voce tiver dominio |

Cabe folgado nos 4 OCPU / 24 GB da instancia ARM gratuita: usa ~3 GB de RAM.

---

## Passo 1 — criar o repositorio no GitHub

Nesta pasta (`C:\Users\Kleverson\MonitorOracle`):

```bash
git init -b main && git add . && git commit -m "Stack de monitoramento que se instala sozinha"
```

```bash
gh repo create monitor-oracle --public --source=. --push
```

Sem o `gh`: crie o repositorio pelo site, depois `git remote add origin ...` e
`git push -u origin main`.

> **Publico ou privado?** Nao ha segredo nenhum aqui — as senhas nascem no
> servidor e ficam so la. Publico e mais simples (o servidor clona sem
> credencial). Para privado, veja "Repositorio privado" no fim.

O `cloud-init.yaml` ja aponta para `kleversonteixeira28/monitor-oracle`. Se voce
usar outra conta ou outro nome de repositorio, ajuste a linha `REPO=` la dentro.

## Passo 2 — a chave SSH

No PowerShell, se ainda nao tiver:

```bash
ssh-keygen -t ed25519 -C "oracle-monitor"
```

O conteudo de `C:\Users\Kleverson\.ssh\id_ed25519.pub` e o que voce cola na
Oracle no passo seguinte.

## Passo 3 — criar a instancia na Oracle

1. Conta em <https://www.oracle.com/br/cloud/free/> (pede cartao so para
   validar; cobra e estorna alguns reais). **A regiao de origem escolhida no
   cadastro nao muda depois** — e os recursos Always Free so existem nela.
   Regiao usada aqui: **US West (San Jose)**. Latencia de ~170 ms do Brasil:
   o painel fica um pouco mais lento de clicar, a coleta nao sofre.
   O servidor mantem o relogio em America/Sao_Paulo mesmo assim (o
   `instalar.sh` cuida disso), entao graficos e backup seguem em horario
   de Brasilia.
2. Menu -> **Compute -> Instances -> Create instance**
3. Preencha:
   - **Name:** `monitor`
   - **Compartimento:** o raiz (o que tem o nome da conta)
   - **Placement:** o unico AD que houver. Em *opcoes avancadas*:
     **Capacidade sob demanda** (a *preemptiva* e mais barata mas a Oracle
     mata a instancia quando quiser, e nao conta como Always Free) e
     **dominio de falha em automatico** — fixar um so reduz o hardware onde
     ela procura, e e justamente isso que voce nao quer
   - **Instancia blindada / computacao confidencial:** desligado (nem
     funciona nos shapes Ampere)
   - **Image:** Canonical **Ubuntu 24.04**
   - **Shape:** *Change shape* -> **Ampere** -> `VM.Standard.A1.Flex`
     -> **4 OCPUs / 24 GB** (tem que aparecer o selo *Always Free eligible*)
   - **Networking:** cria uma VCN nova, com **Assign a public IPv4 address**
   - **Add SSH keys:** *Paste public keys* -> cole o `id_ed25519.pub`
   - **Boot volume:** marque *Specify a custom boot volume size* e ponha
     **100 GB** (o padrao de 47 GB aperta quando o historico do Zabbix cresce;
     a franquia gratuita e 200 GB no total)
   - **Show advanced options -> Management -> Cloud-init script:**
     cole o conteudo de `cloud-init.yaml` **ja com o seu usuario do GitHub**
4. *Create*. Anote o **Public IP address**.
5. Liberar as portas na Security List. O jeito rapido e rodar
   `oracle/abrir-portas.sh` no Cloud Shell (veja abaixo). Na mao:
   **Networking -> Virtual Cloud Networks -> sua VCN -> Subnets -> a subnet
   -> Default Security List -> Add Ingress Rules**, com Source `0.0.0.0/0`:

   | Porta | Protocolo | Quando |
   |---|---|---|
   | 80, 443 | TCP | sempre |
   | 443 | UDP | sempre (HTTP/3 do Caddy) |
   | 3000, 8080, 3001, 9000 | TCP | so enquanto voce estiver **sem dominio** |

> Reserve o IP publico (**Reserved**, nao *Ephemeral*) se for apontar DNS para
> ele — IP efemero muda quando a instancia para.

## Passo 4 — esperar e entrar

A instalacao completa leva de 8 a 15 minutos (baixa ~1,5 GB de imagens).

```bash
ssh ubuntu@SEU-IP
```

```bash
sudo tail -f /var/log/monitor-instalacao.log
```

Quando terminar:

```bash
sudo bash /opt/monitor/scripts/senhas.sh
```

Isso imprime os enderecos e as senhas geradas. **Copie para o seu gerenciador
de senhas** — elas nao existem em nenhum outro lugar.

---

## Dentro da empresa: a ISO que se instala sozinha

Uma ISO do Ubuntu Server com este repositorio dentro. Serve para PC, mini PC ou
VM (VMware, Hyper-V, Proxmox, VirtualBox). Maquina: 2 nucleos, 8 GB de RAM e
120 GB de SSD dao folga; o minimo e 4 GB de RAM.

### 1. Instalar

1. Baixe a ISO em *Actions -> ISO do monitor -> ultima execucao -> Artifacts*
   (`monitor-empresa-iso`) e descompacte o zip.
2. Grave no pen drive com o Rufus ou o balenaEtcher. Na VM, use a ISO direto.
3. Ligue a maquina pelo pen drive. O instalador para em tres telas:
   - **rede** — ponha um IP fixo. Se deixar automatico, reserve o IP no roteador
   - **disco** — escolha qual usar. **Tudo que estiver nele e apagado**
   - **usuario** — crie o seu usuario e a senha
4. Ela reinicia e termina sozinha, com internet, em 10 a 30 minutos. A tela da
   maquina mostra os enderecos quando acaba.
5. Entre com o seu usuario e rode `sudo monitor senhas`.

### Sem maquina sobrando: dentro de um Windows

O servidor do Zabbix so existe para Linux, entao no Windows ele roda numa
maquina virtual, com a mesma ISO. O PC precisa de Windows **Pro** ou **Server**,
8 GB de RAM (16 e o ideal), 60 GB livres e cabo de rede, e tem que ficar ligado.

1. Descompacte o zip da ISO. O `MONITOR-NO-WINDOWS.bat` vem junto
2. Abra o `MONITOR-NO-WINDOWS.bat`. Ele liga o Hyper-V se precisar (ai pede para
   reiniciar e abrir de novo), mostra o que vai criar e so cria depois do seu sim
3. Responda as tres telas na janela que abrir. O disco apagado e o **virtual**
4. Quando os enderecos aparecerem, digite o IP no atalho. Ele confere o Grafana
   e solta a ISO, que entao pode ser apagada

A maquina liga sozinha com o Windows. Abrir o atalho de novo so mostra a tela
dela. Ao criar, a rede do PC pode cair por alguns segundos.

**Windows Home** nao tem Hyper-V: crie a maquina na mao no VirtualBox (Ubuntu
64 bits, 2 processadores, 8 GB, disco de 120 GB, rede em **Placa em modo
Bridge**). Ela nao liga sozinha com o Windows.

### 2. Cadastrar os equipamentos

No seu PC, abra o `EQUIPAMENTOS.bat`:

1. **Procurar** olha a rede e completa a planilha com o que achou
2. **Abrir a planilha** — confira os nomes e os tipos no Excel e salve
3. **Cadastrar** manda tudo para o Zabbix

Pode repetir quando quiser: quem ja existe e atualizado, nunca duplicado. Sem
Windows, o mesmo menu existe no servidor: `sudo monitor`.

| Coluna | O que por |
|---|---|
| nome, ip, tipo | obrigatorias |
| grupo | setor ou local. Vazio = grupo do proprio tipo |
| comunidade | senha de leitura SNMP. Vazio = `public` |
| porta | em camera, DVR e ping: a porta que deve responder. Nos outros, so se o agente ou o SNMP usar porta diferente da normal |
| alertar | `sim` ou `nao`. PC ja vem `nao`, porque e desligado no fim do dia |

| Tipo | O que precisa no equipamento |
|---|---|
| `servidor-windows`, `pc-windows` | rodar `agentes/INSTALAR-AGENTE-WINDOWS.bat` |
| `servidor-linux`, `pc-linux` | rodar `agentes/instalar-agente-linux.sh` |
| `switch`, `roteador`, `access-point`, `mikrotik`, `tp-link`, `d-link`, `cisco`, `switch-hp`, `huawei`, `ubiquiti`, `fortigate` | ligar o SNMP v2c |
| `impressora`, `nas`, `nobreak-apc`, `dell-idrac`, `hp-ilo` | ligar o SNMP v2c |
| `camera`, `dvr`, `nobreak`, `relogio-de-ponto`, `ping` | nada |
| `ignorar` | aparelho que a busca achou e nao interessa |

A planilha fica em `empresa/`, que **nao vai para o GitHub**: este repositorio e
publico, e ela tem os IPs e a senha SNMP da empresa.

### 3. Ligar os avisos

`sudo monitor alertas telegram` ou `sudo monitor alertas email`. Os dois mandam
um teste antes de gravar. Avisa quando cai, quando o disco enche, quando o toner
chega a 10% — e de novo quando volta ao normal.

### Limites honestos

- Os paineis sao **HTTP, sem cadeado**. Servem para a rede interna; nunca abra
  estas portas no roteador. Para ver de fora, instale o Tailscale.
- Porta de switch que cai **nao** avisa, senao todo fim de expediente seria uma
  enxurrada. Para vigiar uma porta, crie no equipamento a macro
  `{$IFCONTROL:"nome-da-porta"}` com valor 1.
- O servidor segue o ramo de onde a ISO foi gerada. ISO para usar de verdade sai
  do `main`; a do `iso-empresa` e de teste.
- Quem tem acesso a este repositorio no GitHub consegue mudar o que roda no
  servidor da empresa. Proteja a conta com verificacao em duas etapas.

## Depois: por um dominio na frente

Enquanto for por IP, e HTTP puro — a senha do Grafana viaja em texto claro.
Voce ja tem o `skfoods.com.br`. Crie 4 registros **A** apontando para o IP:

```
grafana.skfoods.com.br   status.skfoods.com.br
zabbix.skfoods.com.br    docker.skfoods.com.br
```

Depois, **no servidor**, edite so estas duas linhas do `/opt/monitor/.env`:

```
DOMINIO=skfoods.com.br
EMAIL_TLS=kteixeira28@hotmail.com
```

Em ate 5 minutos a sincronizacao troca o Caddyfile, o Caddy tira certificado
sozinho e o firewall fecha as portas 3000/8080/3001/9000. Feche as mesmas
portas na Security List da Oracle depois disso.

## Numa maquina sua, publicada por Cloudflare Tunnel

Serve para um mini PC ou PC velho na loja. Custo mensal: so a energia. E o
tunel tem uma vantagem que nao e obvia: **nenhuma porta do roteador e aberta**.
O `cloudflared` faz conexao de SAIDA e o trafego volta por ela — nao ha o que
alguem varrer, e o IP da loja nao aparece em lugar nenhum. O HTTPS fica por
conta da Cloudflare, entao nao ha certificado para renovar aqui dentro.

### Tailscale, se os paineis sao so para voce

O caminho mais curto: **sem dominio, sem DNS, sem nada exposto na internet**.
O Tailscale monta uma rede propria por cima, entao nao importa se a maquina
esta atras do roteador da loja, em outro predio ou em outra cidade.

```bash
sudo bash /opt/monitor/local/instalar-servidor-local.sh
```

Responda **1** na pergunta. Ele instala tudo, entra no seu tailnet (voce
autoriza abrindo um endereco no celular) e publica os paineis com
`tailscale serve` — os containers continuam so no `127.0.0.1`, entao nem a
rede local da loja enxerga.

Depois instale o Tailscale no seu PC e no celular, entre com a **mesma conta**,
e os enderecos funcionam de qualquer lugar.

**O limite honesto:** para alguem ver os paineis, essa pessoa precisa entrar no
seu tailnet. Se um dia voce quiser mandar um link para um cliente abrir, ai o
caminho e o Cloudflare Tunnel, abaixo.

### Cloudflare Tunnel: antes, a decisao do dominio

O tunel exige que o dominio esteja com os **nameservers na Cloudflare**. Nao
basta ter conta — o dominio tem que estar la.

Mover o `skfoods.com.br` significa **migrar o DNS de producao**. Se um registro
se perder no caminho, a loja sai do ar. Isso e uma tarefa a parte, feita com
calma, conferindo registro por registro antes de trocar os nameservers.

Se voce nao quer mexer no dominio da loja agora, use **outro dominio so para
infraestrutura**: um `.xyz` ou `.site` custa poucos reais por ano e nao tem
nada de producao dependendo dele.

> Se so **voce** precisa ver esses paineis, existe caminho sem dominio nenhum:
> **Tailscale** poe a maquina numa rede privada sua e voce acessa por
> `http://100.x.x.x:3000` do celular ou do PC. Zero DNS, zero exposicao. O
> tunel ganha quando alguem de fora precisa abrir o link.

### Instalacao

Num **Ubuntu Server 26.04 LTS** limpo (a 24.04 tambem serve). O link do
download e o passo a passo do pen drive estao em `local/BAIXAR-UBUNTU.html` —
abra com dois cliques:

```bash
sudo apt update && sudo apt install -y git
```

```bash
sudo git clone https://github.com/kleversonteixeira28/monitor-oracle.git /opt/monitor
```

```bash
sudo bash /opt/monitor/local/instalar-servidor-local.sh
```

Ele pergunta o dominio, marca `MODO=tunel` no `.env`, prepara a maquina
(Docker, swap, fail2ban, ufw, timers) e no fim instala o tunel. A unica parte
manual e autorizar na Cloudflare: aparece um endereco, voce abre no navegador
de qualquer maquina e escolhe o dominio.

No fim voce tem `grafana.SEU-DOMINIO`, `zabbix.`, `status.` e `docker.`, todos
com HTTPS.

### O que muda no `MODO=tunel`

- o Caddy escuta **so em 127.0.0.1** — nem a rede local ve as portas
- o Caddy **nao** tenta certificado: quem termina o HTTPS e a Cloudflare
- o `ufw` libera **so o SSH**, para voce administrar pela rede local
- a sincronizacao com o GitHub continua igual: `git push` e em 5 min a maquina
  mudou

### Um limite honesto

Qualquer um na internet que souber o endereco chega na **tela de login**. As
senhas geradas sao fortes, mas a porta esta la. Para fechar de vez, o
**Cloudflare Access** (gratis ate 50 usuarios) exige autenticacao *antes* de
chegar no servidor — configura no painel da Cloudflare, em Zero Trust.

## Testar na sua propria maquina (sem nuvem nenhuma)

A camada gratuita da Oracle vive sem capacidade ARM, e isso pode travar por
dias. Para **testar** — ver o Zabbix e o Grafana funcionando, aprender, mostrar
para alguem — nao precisa de nuvem: a mesma stack sobe no seu PC pelo WSL.

No PowerShell, uma vez:

```bash
wsl --install -d Ubuntu
```

Ele pede um usuario e senha do Linux e pode pedir para reiniciar. Depois, com
`wsl` aberto:

```bash
curl -fsSL https://get.docker.com | sh
```

```bash
sudo usermod -aG docker $USER
```

Feche e reabra o WSL, ligue o systemd (crie `/etc/wsl.conf` com `[boot]` e
`systemd=true`, depois `wsl --shutdown` no PowerShell), e entao:

```bash
git clone https://github.com/kleversonteixeira28/monitor-oracle.git ~/monitor && cd ~/monitor
```

```bash
bash local/testar-local.sh
```

Pronto: Grafana em `http://localhost:3000`, Zabbix em `:8080`, Kuma em `:3001`,
Portainer em `:9000`. As senhas saem na tela no fim.

Para desligar sem perder nada: `bash local/testar-local.sh --parar`.
Para zerar: `--apagar`.

O que o modo local **nao** faz, de proposito: firewall, swap, fail2ban, timers
e sincronizacao com o GitHub. Isso e endurecimento de servidor exposto na
internet; na sua maquina so atrapalharia. E so a sua maquina alcanca — nao ha
HTTPS nem acesso de fora.

## Abrir as portas sem clicar no painel

`oracle/abrir-portas.sh` faz isso pela API. Rode no **Cloud Shell** (o terminal
dentro do painel da Oracle), que ja vem com o `oci` pronto:

```bash
curl -fsSL https://raw.githubusercontent.com/kleversonteixeira28/monitor-oracle/main/oracle/abrir-portas.sh | bash
```

Ele cria uma Security List **nova** e a anexa a sub-rede, em vez de editar a
que ja existe. Regras somam entre listas, entao o efeito e o mesmo — mas a
regra que libera o SSH fica intocada. Se algo desse errado editando a lista
padrao, voce perderia o acesso a maquina sem ter como voltar.

Quando puser um dominio, rode de novo com `--com-dominio` para fechar as
portas 3000/8080/3001/9000.

## O dia a dia

```bash
sudo bash /opt/monitor/scripts/raio-x.sh
```

```bash
sudo bash /opt/monitor/scripts/senhas.sh
```

```bash
sudo bash /opt/monitor/scripts/sincronizar.sh
```

```bash
sudo bash /opt/monitor/scripts/atualizar.sh
```

`raio-x` = estado de tudo em uma tela. `senhas` = enderecos e acessos.
`sincronizar` = puxar do GitHub agora, sem esperar os 5 min.
`atualizar` = baixar versoes novas das imagens (faz backup antes).

Para ver por que um container caiu:

```bash
docker logs --tail 50 zabbix-server
```

Mudar a stack: edite aqui no PC, `git push`, espere 5 minutos.

---

## Armadilhas que custam tempo

**"Out of host capacity" ao criar a instancia ARM.**
E o problema numero um do free tier, e nao e erro seu: nao ha maquina Ampere
livre naquele momento.

O que mais resolve: **pedir menos**. Pedir 4 OCPU / 24 GB e pedir a franquia
inteira num bloco so, e a Oracle precisa achar um host com tudo isso livre de
uma vez. Peca **1 OCPU / 6 GB** — cabe em capacidade fragmentada, que e o que
sobra num datacenter cheio. E 6 GB rodam esta stack com folga (ela usa ~3 GB);
1 OCPU aguenta bem enquanto forem poucos hosts monitorados. Nada no repositorio
muda por causa disso.

Depois, com a maquina de pe, voce cresce sem recriar: *instancia -> Editar ->
Shape configuration -> 4 OCPUs*, e reinicia. Isso tambem depende de capacidade
na hora, mas voce ja esta dentro, com IP e disco prontos.

Se nem 1 OCPU passar, **use o robo**: `robo/` tem um script que fica pedindo a
instancia pela API, alternando tamanho e dominio de falha, e para sozinho
quando conseguir. Capacidade libera o tempo todo — so nunca na hora em que
voce esta olhando a tela. Veja `robo/README-ROBO.md`.

Em paralelo, na ordem:

1. varrer os **dominios de falha** na mao. Em regiao de um AD so (Sao Paulo,
   Vinhedo, San Jose), este e o equivalente de "tentar outro AD": volte em
   *opcoes avancadas* e force FD-1, depois FD-2, depois FD-3, tentando criar
   a cada troca. Se a regiao tiver mais de um AD, varra os ADs tambem;
2. tentar em horarios diferentes por alguns dias. San Jose e UTC-7: a
   madrugada de la e o meio da tarde aqui, entre 14h e 18h;
3. mudar a conta para **Pay As You Go**. Os recursos Always Free continuam
   gratuitos, mas a fila de capacidade passa a ser prioritaria. E o que mais
   resolve — so tome cuidado para nao criar recurso pago sem querer.

**Nao adianta cair para a instancia AMD gratuita.**
A `VM.Standard.E2.1.Micro` tem 1 GB de RAM. So o Zabbix com Postgres ja passa
disso. Se for ARM ou nada, e ARM.

**Sao dois firewalls, nao um.**
A Security List da VCN (painel da Oracle) e o `ufw` (dentro da maquina). Porta
liberada em um e fechada no outro = nao responde, e sem mensagem de erro. O
`raio-x.sh` mostra o lado de dentro; o de fora so o painel mostra.

**A imagem Ubuntu da Oracle vem com regras de iptables proprias** que descartam
quase tudo na entrada. O `instalar.sh` remove essas regras e passa o comando
para o `ufw`, para existir um lugar so onde olhar. Se voce reinstalar o
`iptables-persistent` depois, volta a confusao.

**Container que publica porta passa por baixo do ufw.**
O Docker escreve regra de NAT antes da cadeia que o `ufw` controla — um
`ufw deny` nao bloqueia porta publicada de container. Por isso, aqui, nenhum
servico publica porta para fora: so o Caddy. Se voce acrescentar um servico,
mantenha essa regra ou vai abrir buraco sem perceber.

**A Oracle recupera instancia Always Free ociosa.**
Se a maquina ficar dias com CPU, rede e memoria muito baixas, ela pode ser
recuperada. Esta stack sozinha ja gera atividade suficiente; so nao deixe tudo
parado por semanas.

**Backup local nao e backup.**
O `backup.sh` grava em `/opt/monitor/backups`, no proprio disco. Se a instancia
sumir, some junto. Leve para fora de vez em quando:

```bash
scp -r ubuntu@SEU-IP:/opt/monitor/backups .
```

---

## Ideias de uso imediato

- **Uptime Kuma:** monitor HTTP em `https://skfoods.com.br` e nas lojas.
  Alerta por Telegram sai em 2 minutos de configuracao.
- **Zabbix:** agente nas maquinas das lojas. O servidor escuta em 10051, hoje
  so no localhost — libere via VPN, nunca direto na internet.

## O que NAO por neste servidor

Ele esta fora do Brasil. Metrica de monitoramento nao e dado pessoal, entao
Zabbix, Grafana e Kuma estao de boa. Mas **backup do `prod.db` do SKFOODS nao
vai aqui** — isso e dado de cliente saindo do pais, e vira conversa de LGPD
sem necessidade. O backup do SKFOODS tem o caminho dele, no S3.
- **Grafana:** o painel "Servidor Oracle" ja vem provisionado. Para um painel
  completo de Linux, importe o dashboard **1860** (Node Exporter Full).

## Repositorio privado

O servidor precisa de credencial para clonar. O caminho limpo e uma
**deploy key**: gere uma chave no servidor, cadastre a publica em
*Settings -> Deploy keys* do repositorio (somente leitura) e troque o `REPO` do
`/etc/monitor.conf` para a forma SSH (`git@github.com:usuario/repo.git`). Como
isso exige um passo manual depois do boot, comece publico e mude se quiser.

## Estrutura

```
cloud-init.yaml     colado no painel da Oracle; clona e chama o instalar.sh
instalar.sh         primeiro boot: pacotes, swap, firewall, docker, timers
docker-compose.yml  a stack (ninguem publica porta para fora, so o Caddy)
compose/            portas extras usadas so no modo sem dominio
caddy/              dois modelos de Caddyfile; o instalador escolhe um
EQUIPAMENTOS.bat    menu no Windows: procurar, planilha, cadastrar
modelos/            planilha de exemplo
agentes/            instaladores do agente (Windows e Linux)
zabbix/             modelo de impressora, que o Zabbix nao traz
iso/                gera e testa a ISO (quem roda e o GitHub Actions)
scripts/            sincronizar, gerar-env, firewall, zabbix, raio-x, backup
systemd/            timers de sincronizacao (5 min) e backup (03:20)
grafana/            datasources, plugin do Zabbix e o painel inicial
prometheus/         o que raspar
```
