"""Conversa com a API do Zabbix. So biblioteca padrao: nada para instalar.

Usado por cadastrar.py, procurar.py e alertas.py.
"""
import json
import os
import subprocess
import sys
import urllib.request

RAIZ = os.environ.get("RAIZ", "/opt/monitor")


def morrer(mensagem):
    print(f"\n  ERRO: {mensagem}\n", file=sys.stderr)
    sys.exit(1)


def ler_env():
    valores = {}
    try:
        with open(os.path.join(RAIZ, ".env"), encoding="utf-8") as arquivo:
            for linha in arquivo:
                chave, igual, valor = linha.strip().partition("=")
                if igual and not chave.startswith("#"):
                    valores[chave] = valor
    except PermissionError:
        morrer("rode com sudo (o arquivo de senhas so abre para o administrador)")
    except FileNotFoundError:
        morrer(f"nao achei {RAIZ}/.env - a instalacao ja terminou?")
    return valores


def endereco():
    """Endereco da API dentro da rede do Docker.

    Vai direto no container em vez de passar pela porta 8080 da maquina, porque
    essa porta so existe em alguns MODOs. O IP do container existe em todos.
    """
    saida = subprocess.run(
        ["docker", "inspect", "-f", "{{.NetworkSettings.Networks.monitor.IPAddress}}", "zabbix-web"],
        capture_output=True, text=True,
    )
    ip = saida.stdout.strip()
    if saida.returncode != 0 or not ip:
        morrer("o Zabbix nao esta de pe. Veja com:  sudo monitor estado")
    return f"http://{ip}:8080/api_jsonrpc.php"


class ErroDaApi(Exception):
    pass


class Zabbix:
    def __init__(self):
        self.url = os.environ.get("ZABBIX_URL") or endereco()
        self.token = None
        # Sem proxy: o Zabbix esta nesta mesma maquina, e um proxy de empresa
        # configurado no sistema desviaria a chamada para fora.
        self.abrir = urllib.request.build_opener(urllib.request.ProxyHandler({})).open
        # O login nao leva token: o Zabbix recusa se levar.
        try:
            self.token = self.chamar(
                "user.login",
                {"username": "Admin", "password": ler_env().get("ZABBIX_ADMIN_SENHA", "")},
            )
        except ErroDaApi as erro:
            morrer(
                f"o Zabbix recusou o login ({erro}).\n"
                "  Se voce trocou a senha do Admin pela tela, ponha a nova em\n"
                f"  ZABBIX_ADMIN_SENHA no arquivo {RAIZ}/.env"
            )

    def chamar(self, metodo, parametros):
        corpo = json.dumps({"jsonrpc": "2.0", "method": metodo, "params": parametros, "id": 1})
        cabecalhos = {"Content-Type": "application/json-rpc"}
        if self.token:
            cabecalhos["Authorization"] = f"Bearer {self.token}"
        pedido = urllib.request.Request(self.url, corpo.encode(), cabecalhos)
        try:
            with self.abrir(pedido, timeout=60) as resposta:
                dados = json.load(resposta)
        except OSError as erro:
            morrer(f"o Zabbix nao respondeu ({erro}). Veja com:  sudo monitor estado")
        if "error" in dados:
            raise ErroDaApi(dados["error"].get("data") or dados["error"].get("message"))
        return dados["result"]
