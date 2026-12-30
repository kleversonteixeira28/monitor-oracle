#!/usr/bin/env python3
"""Procura equipamentos na rede e acrescenta os novos na planilha.

    sudo monitor procurar                          a rede em que esta maquina esta
    sudo monitor procurar 192.168.10.0/24          outra faixa
    sudo monitor procurar --planilha arq.csv --comunidade minhasenha

Nao cadastra nada no Zabbix: so completa a planilha, com um palpite do tipo.
Voce confere, corrige os nomes e depois roda o cadastrar. Para um aparelho que
nao interessa (celular de visita, por exemplo), deixe a linha e escreva
"ignorar" no tipo - apagando a linha, ele volta na proxima busca.
"""
import argparse
import ipaddress
import json
import os
import re
import socket
import subprocess
from concurrent.futures import ThreadPoolExecutor

import planilha
from zabbix_api import RAIZ, morrer

PORTAS = [22, 80, 443, 445, 554, 3389, 8291, 9100, 10050, 37777]
SYS_DESCR, SYS_NAME = ".1.3.6.1.2.1.1.1.0", ".1.3.6.1.2.1.1.5.0"

# (o que procurar na descricao SNMP, tipo). A primeira que bater vale.
PELA_DESCRICAO = [
    (r"routeros|mikrotik", "mikrotik"),
    (r"fortigate|fortinet", "fortigate"),
    (r"cisco ios", "cisco"),
    (r"tp-?link|jetstream", "tp-link"),
    (r"d-?link|\bd[eg]s-\d", "d-link"),
    (r"procurve|hpe? .*switch|officeconnect", "switch-hp"),
    (r"huawei", "huawei"),
    (r"apc |american power", "nobreak-apc"),
    (r"print|laserjet|deskjet|officejet|brother|epson|lexmark|kyocera|ricoh|xerox|jetdirect", "impressora"),
    (r"synology|qnap|diskstation", "nas"),
    (r"idrac", "dell-idrac"),
    (r"integrated lights-out", "hp-ilo"),
    (r"switch", "switch"),
    (r"router|roteador", "roteador"),
]


def rodar(*comando):
    return subprocess.run(comando, capture_output=True, text=True).stdout


def rede_local():
    rota = json.loads(rodar("ip", "-j", "-4", "route", "get", "1.1.1.1") or "[]")
    if not rota:
        morrer("esta maquina esta sem rede. Informe a faixa: sudo monitor procurar 192.168.0.0/24")
    placa = json.loads(rodar("ip", "-j", "-4", "addr", "show", "dev", rota[0]["dev"]))[0]
    prefixo = next(a["prefixlen"] for a in placa["addr_info"] if a.get("local") == rota[0]["prefsrc"])
    return ipaddress.ip_network(f"{rota[0]['prefsrc']}/{prefixo}", strict=False)


def responde_ping(ip):
    return subprocess.run(["ping", "-c1", "-W1", ip], capture_output=True).returncode == 0


def vizinhos():
    """IP -> MAC de quem respondeu na rede, mesmo bloqueando ping.

    O firewall do Windows vem ignorando ping: sem isto, boa parte dos
    computadores ficaria de fora.
    """
    achados = {}
    for vizinho in json.loads(rodar("ip", "-j", "-4", "neigh") or "[]"):
        if vizinho.get("lladdr") and "FAILED" not in vizinho.get("state", []):
            achados[vizinho["dst"]] = vizinho["lladdr"]
    return achados


def porta_aberta(ip, porta):
    try:
        with socket.create_connection((ip, porta), timeout=0.8):
            return True
    except OSError:
        return False


def snmp(ip, comunidade, oid):
    try:
        saida = subprocess.run(
            ["snmpget", "-v2c", "-c", comunidade, "-t1", "-r1", "-Oqv", ip, oid],
            capture_output=True, text=True, errors="replace",
        )
    except FileNotFoundError:
        morrer("falta o programa de SNMP. Instale com:  sudo apt install -y snmp")
    texto = saida.stdout.strip().strip('"')
    return "" if saida.returncode != 0 or texto.startswith("No Such") else texto


def nome_na_rede(ip):
    try:
        return socket.gethostbyaddr(ip)[0].split(".")[0]
    except OSError:
        return ""


def adivinhar(descricao, portas):
    for padrao, tipo in PELA_DESCRICAO:
        if re.search(padrao, descricao, re.IGNORECASE):
            return tipo
    if 9100 in portas:
        return "impressora"
    if 37777 in portas:
        return "dvr"
    if 554 in portas:
        return "camera"
    if 8291 in portas:
        return "mikrotik"
    if 445 in portas or 3389 in portas:
        return "pc-windows"
    if descricao:
        return "switch"
    return "ping"


def examinar(ip, comunidade):
    portas = [porta for porta in PORTAS if porta_aberta(ip, porta)]
    descricao = snmp(ip, comunidade, SYS_DESCR)
    nome = (snmp(ip, comunidade, SYS_NAME) if descricao else "") or nome_na_rede(ip)
    tipo = adivinhar(descricao, portas)
    pistas = []
    if descricao:
        pistas.append(" ".join(descricao.split())[:80])
    if portas:
        pistas.append("portas " + " ".join(map(str, portas)))
    return {
        "nome": nome or f"{tipo} {ip}",
        "ip": ip,
        "tipo": tipo,
        "grupo": "",
        "comunidade": comunidade if descricao and comunidade != "public" else "",
        "porta": "",
        "alertar": "",
        "observacao": "; ".join(pistas),
    }


def main():
    opcoes = argparse.ArgumentParser(prog="monitor procurar", description="Procura equipamentos na rede.")
    opcoes.add_argument("faixa", nargs="?", help="ex: 192.168.0.0/24 (padrao: a rede desta maquina)")
    opcoes.add_argument("--comunidade", default="public", help="senha de leitura SNMP")
    opcoes.add_argument("--planilha", default=os.path.join(RAIZ, "dados", "equipamentos.csv"))
    args = opcoes.parse_args()

    try:
        rede = ipaddress.ip_network(args.faixa, strict=False) if args.faixa else rede_local()
    except ValueError:
        morrer(f"faixa invalida: {args.faixa}. Exemplo: 192.168.0.0/24")
    if rede.num_addresses > 4096:
        morrer(f"{rede} tem {rede.num_addresses} enderecos, e muita coisa de uma vez.\n"
               "  Procure por partes, por exemplo: sudo monitor procurar 10.0.1.0/24")

    try:
        linhas = [linha for _, linha in planilha.ler(args.planilha)]
    except FileNotFoundError:
        linhas = []
    except ValueError as erro:
        morrer(str(erro))

    print(f"\n  Procurando em {rede} ...")
    enderecos = [str(ip) for ip in rede.hosts()]
    with ThreadPoolExecutor(128) as equipe:
        vivos = {ip for ip, sim in zip(enderecos, equipe.map(responde_ping, enderecos)) if sim}
        macs = vizinhos()
        vivos |= set(enderecos) & set(macs)

        ja_tenho = {linha["ip"] for linha in linhas}
        meus = {
            a["local"] for placa in json.loads(rodar("ip", "-j", "-4", "addr") or "[]")
            for a in placa["addr_info"]
        }
        novos = sorted(vivos - ja_tenho - meus, key=ipaddress.ip_address)
        print(f"  {len(vivos)} respondendo, {len(novos)} ainda fora da planilha. Identificando...\n")
        achados = list(equipe.map(lambda ip: examinar(ip, args.comunidade), novos))

    usados = {planilha.nome_tecnico(linha["nome"]).lower() for linha in linhas}
    for achado in achados:
        # Dois aparelhos com o mesmo nome de fabrica nao entram juntos no Zabbix.
        if planilha.nome_tecnico(achado["nome"]).lower() in usados:
            achado["nome"] = f"{achado['nome']} {achado['ip']}"
        usados.add(planilha.nome_tecnico(achado["nome"]).lower())
        if achado["ip"] in macs:
            achado["observacao"] = "; ".join(filter(None, [achado["observacao"], "MAC " + macs[achado["ip"]]]))
        print(f"  {achado['ip']:<15}  {achado['tipo']:<17}  {achado['nome'][:40]}")

    if not achados:
        print("  Nada novo. A planilha ficou como estava.\n")
        return
    planilha.gravar(args.planilha, linhas + achados)
    print(f"\n  {len(achados)} linha(s) acrescentada(s) em {args.planilha}")
    print("  Confira os nomes e os tipos antes de cadastrar: o tipo e um palpite.\n")


if __name__ == "__main__":
    main()
