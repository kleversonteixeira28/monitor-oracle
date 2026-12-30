"""Le e grava a planilha de equipamentos (CSV) e conhece os tipos aceitos.

Usado por cadastrar.py e procurar.py. A planilha e editada no Excel, entao a
leitura aceita o que o Excel em portugues costuma salvar: separador ";" ou ",",
com ou sem acento, em UTF-8 ou no formato antigo do Windows.
"""
import csv
import io
import ipaddress
import re
import unicodedata
from dataclasses import dataclass

COLUNAS = ["nome", "ip", "tipo", "grupo", "comunidade", "porta", "alertar", "observacao"]

# Faixa reservada para exemplo em documentacao: nenhuma rede de verdade usa.
# As linhas de exemplo do modelo estao nela, e por isso nunca sao cadastradas.
EXEMPLO = ipaddress.ip_network("192.0.2.0/24")

AGENTE, SNMP, PING = "agente", "snmp", "ping"


@dataclass
class Tipo:
    modelos: list
    via: str
    grupo: str
    alertar: str = "sim"


# O nome a direita tem que ser EXATAMENTE o do modelo no Zabbix 7.0.
# "ICMP Ping" so entra junto quando o modelo principal nao traz o ping: ligar os
# dois da erro de item repetido.
TIPOS = {
    "servidor-windows": Tipo(["Windows by Zabbix agent"], AGENTE, "Servidores"),
    "servidor-linux": Tipo(["Linux by Zabbix agent"], AGENTE, "Servidores"),
    # Computador de mesa e desligado no fim do dia: por padrao nao avisa.
    "pc-windows": Tipo(["Windows by Zabbix agent"], AGENTE, "Computadores", "nao"),
    "pc-linux": Tipo(["Linux by Zabbix agent"], AGENTE, "Computadores", "nao"),
    "switch": Tipo(["Network Generic Device by SNMP"], SNMP, "Rede"),
    "roteador": Tipo(["Network Generic Device by SNMP"], SNMP, "Rede"),
    "access-point": Tipo(["Network Generic Device by SNMP"], SNMP, "Rede"),
    "mikrotik": Tipo(["Mikrotik by SNMP"], SNMP, "Rede"),
    "tp-link": Tipo(["TP-LINK by SNMP"], SNMP, "Rede"),
    "d-link": Tipo(["D-Link DES_DGS Switch by SNMP"], SNMP, "Rede"),
    "cisco": Tipo(["Cisco IOS by SNMP"], SNMP, "Rede"),
    "switch-hp": Tipo(["HP Enterprise Switch by SNMP"], SNMP, "Rede"),
    "huawei": Tipo(["Huawei VRP by SNMP"], SNMP, "Rede"),
    "ubiquiti": Tipo(["Ubiquiti AirOS by SNMP"], SNMP, "Rede"),
    "fortigate": Tipo(["FortiGate by SNMP"], SNMP, "Rede"),
    "nobreak-apc": Tipo(["APC UPS by SNMP", "ICMP Ping"], SNMP, "Energia"),
    "impressora": Tipo(["Impressora de rede por SNMP", "ICMP Ping"], SNMP, "Impressoras"),
    "nas": Tipo(["Linux by SNMP"], SNMP, "Armazenamento"),
    "dell-idrac": Tipo(["Dell iDRAC by SNMP", "ICMP Ping"], SNMP, "Servidores"),
    "hp-ilo": Tipo(["HP iLO by SNMP"], SNMP, "Servidores"),
    "camera": Tipo(["ICMP Ping"], PING, "Cameras"),
    "dvr": Tipo(["ICMP Ping"], PING, "Cameras"),
    "relogio-de-ponto": Tipo(["ICMP Ping"], PING, "Outros"),
    "nobreak": Tipo(["ICMP Ping"], PING, "Energia"),
    "ping": Tipo(["ICMP Ping"], PING, "Outros"),
}

APELIDOS = {
    "windows": "servidor-windows",
    "linux": "servidor-linux",
    "servidor": "servidor-windows",
    "pc": "pc-windows",
    "computador": "pc-windows",
    "notebook": "pc-windows",
    "ap": "access-point",
    "tplink": "tp-link",
    "dlink": "d-link",
    "hp-switch": "switch-hp",
    "apc": "nobreak-apc",
    "relogio": "relogio-de-ponto",
    "relogio-ponto": "relogio-de-ponto",
    "nvr": "dvr",
    "outro": "ping",
}

IGNORAR = "ignorar"


def sem_acento(texto):
    decomposto = unicodedata.normalize("NFKD", texto)
    return "".join(letra for letra in decomposto if not unicodedata.combining(letra))


def normalizar(texto):
    """"Relogio de Ponto " -> "relogio-de-ponto"."""
    return re.sub(r"[\s_]+", "-", sem_acento(texto).strip().lower())


def nome_tecnico(nome):
    """O Zabbix so aceita letra sem acento, numero, espaco, ponto, _ e -."""
    limpo = re.sub(r"[^A-Za-z0-9 ._-]+", "-", sem_acento(nome))
    return re.sub(r"\s+", " ", limpo).strip(" -")


def decodificar(dados):
    try:
        return dados.decode("utf-8-sig")
    except UnicodeDecodeError:
        # "CSV (separado por virgulas)" do Excel no Windows em portugues.
        return dados.decode("cp1252")


def ler(caminho):
    """Devolve [(numero da linha no Excel, {coluna: valor})]."""
    with open(caminho, "rb") as arquivo:
        texto = decodificar(arquivo.read())
    primeira = texto.lstrip("\r\n").split("\n", 1)[0]
    separador = max(";,\t", key=primeira.count)
    leitor = csv.reader(io.StringIO(texto, newline=""), delimiter=separador)
    cabecalho, linhas = None, []
    for campos in leitor:
        if not any(campo.strip() for campo in campos):
            continue
        if cabecalho is None:
            cabecalho = [normalizar(campo) for campo in campos]
            continue
        linha = dict.fromkeys(COLUNAS, "")
        linha.update(
            (coluna, valor.strip()) for coluna, valor in zip(cabecalho, campos) if coluna in linha
        )
        linhas.append((leitor.line_num, linha))
    faltam = [coluna for coluna in ("nome", "ip", "tipo") if coluna not in (cabecalho or [])]
    if faltam:
        raise ValueError(
            "a primeira linha da planilha precisa ter os titulos das colunas.\n"
            f"  Falta: {', '.join(faltam)}"
        )
    return linhas


def gravar(caminho, linhas):
    # utf-8-sig e ";" para o Excel em portugues abrir certo com dois cliques.
    with open(caminho, "w", encoding="utf-8-sig", newline="") as arquivo:
        escritor = csv.DictWriter(arquivo, COLUNAS, delimiter=";", lineterminator="\r\n")
        escritor.writeheader()
        escritor.writerows(linhas)


def e_exemplo(ip):
    try:
        return ipaddress.ip_address(ip) in EXEMPLO
    except ValueError:
        return False


def conferir(linhas):
    """Valida tudo antes de cadastrar qualquer coisa.

    Devolve (equipamentos, erros). Com um erro que seja, ninguem e cadastrado:
    planilha pela metade no Zabbix e pior de entender do que nenhuma.
    """
    equipamentos, erros, nomes = [], [], {}
    for numero, linha in linhas:
        if e_exemplo(linha["ip"]):
            continue
        tipo = normalizar(linha["tipo"])
        tipo = APELIDOS.get(tipo, tipo)
        if tipo == IGNORAR:
            continue

        def erro(texto):
            erros.append(f"linha {numero} ({linha['nome'] or 'sem nome'}): {texto}")

        tecnico = nome_tecnico(linha["nome"])
        if not tecnico:
            erro("falta o nome")
        elif tecnico.lower() in nomes:
            erro(f"nome repetido, ja usado na linha {nomes[tecnico.lower()]}")
        else:
            nomes[tecnico.lower()] = numero

        try:
            ipaddress.ip_address(linha["ip"])
        except ValueError:
            erro(f"IP invalido: \"{linha['ip']}\"")

        if tipo not in TIPOS:
            erro(f"tipo desconhecido: \"{linha['tipo']}\"")
            continue

        porta = linha["porta"]
        if porta and not (porta.isdigit() and 1 <= int(porta) <= 65535):
            erro(f"porta invalida: \"{porta}\"")

        alertar = normalizar(linha["alertar"]) or TIPOS[tipo].alertar
        if alertar not in ("sim", "nao"):
            erro(f"na coluna alertar use sim ou nao, e nao \"{linha['alertar']}\"")

        equipamentos.append({
            "tecnico": tecnico,
            "nome": linha["nome"],
            "ip": linha["ip"],
            "tipo": tipo,
            "grupo": linha["grupo"] or TIPOS[tipo].grupo,
            "comunidade": linha["comunidade"] or "public",
            "porta": porta,
            "alertar": alertar,
            "observacao": linha["observacao"],
        })
    return equipamentos, erros
