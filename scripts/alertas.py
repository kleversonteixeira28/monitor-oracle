#!/usr/bin/env python3
"""Liga os avisos do Zabbix no Telegram ou no e-mail.

    sudo monitor alertas telegram
    sudo monitor alertas email

Pergunta os dados, manda uma mensagem de teste e so grava se o teste chegar.
O token e a senha ficam no banco do Zabbix, nunca em arquivo do repositorio.

Quem avisa: equipamento com "sim" na coluna alertar da planilha, quando o
problema for de gravidade media para cima (caiu, disco cheio, toner acabando).
"""
import argparse
import getpass
import json
import os
import smtplib
import ssl
import urllib.error
import urllib.request
from email.message import EmailMessage

from zabbix_api import Zabbix, morrer

ACAO = "Avisar a equipe"
GRAVIDADE_MEDIA = "3"
SEM_CRIPTOGRAFIA, STARTTLS, SSL_DIRETO = 0, 1, 2

MENSAGENS = [
    {
        "eventsource": 0, "recovery": 0,
        "subject": "PROBLEMA: {HOST.NAME}",
        "message": "{EVENT.NAME}\n\nEquipamento: {HOST.NAME} ({HOST.IP})\n"
                   "Desde: {EVENT.TIME} de {EVENT.DATE}\nValor: {EVENT.OPDATA}",
    },
    {
        "eventsource": 0, "recovery": 1,
        "subject": "RESOLVIDO: {HOST.NAME}",
        "message": "{EVENT.NAME}\n\nEquipamento: {HOST.NAME} ({HOST.IP})\n"
                   "Durou: {EVENT.DURATION}",
    },
]


def perguntar(texto, padrao=""):
    resposta = input(f"  {texto}{f' [{padrao}]' if padrao else ''}: ").strip()
    return resposta or padrao


# -------------------------------------------------------------------- telegram

def telegram(token, metodo, **dados):
    pedido = urllib.request.Request(
        f"https://api.telegram.org/bot{token}/{metodo}",
        json.dumps(dados).encode(), {"Content-Type": "application/json"},
    )
    try:
        with urllib.request.urlopen(pedido, timeout=20) as resposta:
            return json.load(resposta)["result"]
    except urllib.error.HTTPError as erro:
        morrer(f"o Telegram recusou: {json.load(erro).get('description', erro)}")
    except OSError as erro:
        # O erro nao pode levar a URL junto: o token esta dentro dela.
        morrer(f"nao consegui falar com o Telegram ({type(erro).__name__}). Tem internet?")


def descobrir_conversa(token, robo):
    print(f"\n  Agora mande um \"oi\" para @{robo} no Telegram.")
    print("  Se quiser o aviso num GRUPO, coloque o robo no grupo e escreva /oi la.")
    input("  Depois aperte Enter aqui. ")
    conversas = {}
    for novidade in telegram(token, "getUpdates"):
        conversa = novidade.get("message", {}).get("chat")
        if conversa:
            conversas[str(conversa["id"])] = conversa.get("title") or conversa.get("first_name", "")
    if not conversas:
        morrer("nenhuma mensagem chegou no robo. Mande o \"oi\" e rode de novo.")
    if len(conversas) == 1:
        return next(iter(conversas))
    print("\n  Achei mais de uma conversa:")
    for numero, nome in conversas.items():
        print(f"    {numero}  {nome}")
    escolhida = perguntar("Qual numero recebe os avisos")
    if escolhida not in conversas:
        morrer("esse numero nao esta na lista")
    return escolhida


def ligar_telegram():
    print("\n  AVISOS NO TELEGRAM\n")
    print("  Crie o robo no Telegram: procure por @BotFather, mande /newbot,")
    print("  escolha um nome e copie o token que ele devolver.\n")
    token = getpass.getpass("  Cole o token (nao aparece na tela): ").strip()
    if not token:
        morrer("sem token nao da para seguir")
    robo = telegram(token, "getMe")["username"]
    conversa = descobrir_conversa(token, robo)
    telegram(token, "sendMessage", chat_id=conversa, text="Teste do monitor da empresa: os avisos chegam aqui.")

    zabbix = Zabbix()
    canal = canal_de_aviso(zabbix, "Telegram")
    # O Zabbix troca a lista de parametros inteira, entao vai tudo de volta.
    parametros = {p["name"]: p["value"] for p in canal["parameters"]}
    parametros.update(api_token=token, api_parse_mode="")
    gravar(zabbix, canal, conversa, {
        "parameters": [{"name": nome, "value": valor} for nome, valor in parametros.items()],
    })


# ---------------------------------------------------------------------- e-mail

def testar_email(servidor, porta, seguranca, usuario, senha, de, para):
    carta = EmailMessage()
    carta["Subject"], carta["From"], carta["To"] = "Teste do monitor da empresa", de, para
    carta.set_content("Se voce esta lendo isto, os avisos por e-mail vao funcionar.")
    try:
        if seguranca == SSL_DIRETO:
            correio = smtplib.SMTP_SSL(servidor, porta, timeout=20, context=ssl.create_default_context())
        else:
            correio = smtplib.SMTP(servidor, porta, timeout=20)
        with correio:
            if seguranca == STARTTLS:
                correio.starttls(context=ssl.create_default_context())
            if usuario:
                correio.login(usuario, senha)
            correio.send_message(carta)
    except (OSError, smtplib.SMTPException) as erro:
        morrer(f"o e-mail de teste nao saiu: {erro}\n  Nada foi gravado.")


def ligar_email(args):
    print("\n  AVISOS POR E-MAIL\n")
    servidor = args.servidor or perguntar("Servidor de saida (ex: smtp.gmail.com)")
    if not servidor:
        morrer("sem servidor de saida nao da para seguir")
    porta = args.porta or int(perguntar("Porta", "587"))
    seguranca = {465: SSL_DIRETO, 587: STARTTLS}.get(porta, SEM_CRIPTOGRAFIA)
    usuario = args.usuario if args.usuario is not None else perguntar("Usuario (o e-mail completo)")
    senha = ""
    if usuario:
        senha = os.environ.get("SMTP_SENHA") or getpass.getpass("  Senha (nao aparece na tela): ")
    de = args.de or perguntar("Remetente", usuario)
    para = args.para or perguntar("Quem recebe os avisos")
    testar_email(servidor, porta, seguranca, usuario, senha, de, para)

    zabbix = Zabbix()
    conferir_certificado = int(seguranca != SEM_CRIPTOGRAFIA)
    gravar(zabbix, canal_de_aviso(zabbix, "Email"), [para], {
        "smtp_server": servidor, "smtp_port": porta, "smtp_email": de,
        "smtp_helo": de.rpartition("@")[2],
        "smtp_security": seguranca,
        "smtp_verify_peer": conferir_certificado, "smtp_verify_host": conferir_certificado,
        "smtp_authentication": int(bool(usuario)), "username": usuario, "passwd": senha,
    })


# ---------------------------------------------------------------------- zabbix

def canal_de_aviso(zabbix, nome):
    achados = zabbix.chamar("mediatype.get", {"output": "extend", "filter": {"name": nome}})
    if not achados:
        morrer(f"o Zabbix nao tem o canal \"{nome}\"")
    return achados[0]


def gravar(zabbix, canal, destino, ajustes):
    zabbix.chamar("mediatype.update", {
        "mediatypeid": canal["mediatypeid"], "status": 0, "message_templates": MENSAGENS, **ajustes,
    })

    admin = zabbix.chamar("user.get", {
        "output": ["userid"], "filter": {"username": "Admin"},
        "selectMedias": ["mediatypeid", "sendto", "active", "severity", "period"],
    })[0]
    outros = [m for m in admin["medias"] if m["mediatypeid"] != canal["mediatypeid"]]
    zabbix.chamar("user.update", {
        "userid": admin["userid"],
        "medias": outros + [{"mediatypeid": canal["mediatypeid"], "sendto": destino}],
    })

    # O proprio servidor de monitoramento tambem precisa avisar (disco cheio...).
    for host in zabbix.chamar("host.get", {"filter": {"host": "Zabbix server"}, "selectTags": "extend"}):
        etiquetas = [{"tag": e["tag"], "value": e["value"]} for e in host["tags"] if e["tag"] != "alertar"]
        zabbix.chamar("host.update", {
            "hostid": host["hostid"], "tags": etiquetas + [{"tag": "alertar", "value": "sim"}],
        })

    if not zabbix.chamar("action.get", {"filter": {"name": ACAO}}):
        # Uma acao so para todos os canais: mediatypeid 0 = todos os do usuario.
        aviso = {"default_msg": 1, "mediatypeid": "0"}
        zabbix.chamar("action.create", {
            "name": ACAO, "eventsource": 0, "status": 0, "esc_period": "1h",
            "filter": {"evaltype": 1, "conditions": [
                {"conditiontype": 26, "operator": 0, "value": "sim", "value2": "alertar"},
                {"conditiontype": 4, "operator": 5, "value": GRAVIDADE_MEDIA},
            ]},
            "operations": [{
                "operationtype": 0, "opmessage": aviso, "opmessage_usr": [{"userid": admin["userid"]}],
            }],
            "recovery_operations": [{"operationtype": 11, "opmessage": {"default_msg": 1}}],
        })
    print("\n  Pronto. O teste foi enviado e os avisos estao ligados.\n")


def main():
    opcoes = argparse.ArgumentParser(prog="monitor alertas", description="Liga os avisos do Zabbix.")
    canais = opcoes.add_subparsers(dest="canal", required=True, metavar="telegram|email")
    canais.add_parser("telegram")
    email = canais.add_parser("email")
    email.add_argument("--servidor")
    email.add_argument("--porta", type=int)
    email.add_argument("--usuario", help="vazio (\"\") para servidor sem senha")
    email.add_argument("--de")
    email.add_argument("--para")
    args = opcoes.parse_args()
    if args.canal == "telegram":
        ligar_telegram()
    else:
        ligar_email(args)


if __name__ == "__main__":
    main()
