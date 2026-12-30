#!/usr/bin/env python3
"""Cadastra no Zabbix os equipamentos da planilha.

    sudo monitor cadastrar                      usa /opt/monitor/dados/equipamentos.csv
    sudo monitor cadastrar minha-planilha.csv

Pode rodar quantas vezes quiser: quem ja existe e atualizado, quem e novo e
criado. O que esta na planilha manda em nome, IP, tipo, grupo e alertar; o que
voce acrescentou pela tela do Zabbix (outros modelos, macros, etiquetas) fica.
Ninguem e apagado: equipamento que saiu da planilha so e listado no fim.
"""
import os
import sys

import planilha
from planilha import PING, SNMP, TIPOS
from zabbix_api import RAIZ, ErroDaApi, Zabbix, morrer

IFACE_AGENTE, IFACE_SNMP = 1, 2
NOSSAS_ETIQUETAS = ("origem", "tipo", "alertar")
CHAVE_PORTA = "net.tcp.service[tcp,,"


class Cadastro:
    def __init__(self, zabbix, equipamentos):
        self.zabbix = zabbix
        self.equipamentos = equipamentos
        if any(e["tipo"] == "impressora" for e in equipamentos):
            self.importar_modelo("modelo-impressora.yaml")
        self.modelos = self.buscar_modelos()
        self.grupos = {
            g["name"]: g["groupid"] for g in zabbix.chamar("hostgroup.get", {"output": ["groupid", "name"]})
        }
        self.existentes = zabbix.chamar("host.get", {
            "output": ["hostid", "host", "name"],
            "selectTags": ["tag", "value"],
            "selectParentTemplates": ["templateid"],
            "selectInterfaces": "extend",
        })

    # ------------------------------------------------------------- preparo

    def importar_modelo(self, arquivo):
        with open(os.path.join(RAIZ, "zabbix", arquivo), encoding="utf-8") as fonte:
            criar_e_atualizar = {"createMissing": True, "updateExisting": True}
            self.zabbix.chamar("configuration.import", {
                "format": "yaml",
                "source": fonte.read(),
                "rules": {
                    "template_groups": criar_e_atualizar,
                    "templates": criar_e_atualizar,
                    "items": criar_e_atualizar,
                    "triggers": criar_e_atualizar,
                    "discoveryRules": criar_e_atualizar,
                    "valueMaps": criar_e_atualizar,
                },
            })

    def buscar_modelos(self):
        nomes = sorted({nome for tipo in TIPOS.values() for nome in tipo.modelos})
        achados = {
            m["name"]: m["templateid"]
            for m in self.zabbix.chamar(
                "template.get", {"output": ["templateid", "name"], "filter": {"name": nomes}}
            )
        }
        usados = {nome for e in self.equipamentos for nome in TIPOS[e["tipo"]].modelos}
        faltam = sorted(usados - set(achados))
        if faltam:
            morrer("estes modelos nao existem neste Zabbix: " + ", ".join(faltam))
        return achados

    def grupo(self, nome):
        if nome not in self.grupos:
            self.grupos[nome] = self.zabbix.chamar("hostgroup.create", {"name": nome})["groupids"][0]
        return {"groupid": self.grupos[nome]}

    # ----------------------------------------------------- busca do existente

    def achar(self, equipamento):
        """Pelo nome; se nao achar, pelo IP - e o caso de quem foi renomeado."""
        for host in self.existentes:
            if host["host"].lower() == equipamento["tecnico"].lower():
                return host
        na_planilha = {e["tecnico"].lower() for e in self.equipamentos}
        for host in self.existentes:
            if (
                self.da_planilha(host)
                and host["host"].lower() not in na_planilha
                and any(i["ip"] == equipamento["ip"] for i in host["interfaces"])
            ):
                return host
        return None

    @staticmethod
    def da_planilha(host):
        return {"tag": "origem", "value": "planilha"} in host["tags"]

    # ------------------------------------------------------------- gravacao

    def interface(self, equipamento):
        via = TIPOS[equipamento["tipo"]].via
        dados = {
            "type": IFACE_SNMP if via == SNMP else IFACE_AGENTE,
            "main": 1,
            "useip": 1,
            "ip": equipamento["ip"],
            "dns": "",
            "port": "161" if via == SNMP else "10050",
        }
        # Nos equipamentos de ping a coluna porta e outra coisa: a porta testada.
        if equipamento["porta"] and via != PING:
            dados["port"] = equipamento["porta"]
        if via == SNMP:
            dados["details"] = {"version": 2, "bulk": 1, "community": "{$SNMP_COMMUNITY}"}
        return dados

    def basico(self, equipamento):
        return {
            "host": equipamento["tecnico"],
            "name": equipamento["nome"],
            "groups": [self.grupo(equipamento["grupo"])],
            "description": equipamento["observacao"],
        }

    @staticmethod
    def etiquetas(equipamento):
        return [
            {"tag": "origem", "value": "planilha"},
            {"tag": "tipo", "value": equipamento["tipo"]},
            {"tag": "alertar", "value": equipamento["alertar"]},
        ]

    def modelos_de(self, equipamento):
        return [{"templateid": self.modelos[nome]} for nome in TIPOS[equipamento["tipo"]].modelos]

    def criar(self, equipamento):
        macros = []
        if TIPOS[equipamento["tipo"]].via == SNMP:
            # Porta de switch cai toda vez que alguem desliga o computador. Sem
            # isto, o fim do expediente vira uma enxurrada de avisos. Para vigiar
            # uma porta importante: no Zabbix, macro {$IFCONTROL:"nome-da-porta"}=1.
            macros.append({"macro": "{$IFCONTROL}", "value": "0"})
        return self.zabbix.chamar("host.create", {
            **self.basico(equipamento),
            "interfaces": [self.interface(equipamento)],
            "tags": self.etiquetas(equipamento),
            "templates": self.modelos_de(equipamento),
            "macros": macros,
        })["hostids"][0]

    def atualizar(self, host, equipamento):
        hostid = host["hostid"]
        nossos = set(self.modelos.values())
        desejados = self.modelos_de(equipamento)
        ids_desejados = {m["templateid"] for m in desejados}
        ligados = [{"templateid": m["templateid"]} for m in host["parentTemplates"]]
        manuais = [m for m in ligados if m["templateid"] not in nossos]
        sobrando = [
            m for m in ligados if m["templateid"] in nossos and m["templateid"] not in ids_desejados
        ]

        nova = self.interface(equipamento)
        atual = next((i for i in host["interfaces"] if i["main"] == "1"), None)
        if atual and int(atual["type"]) == nova["type"]:
            self.zabbix.chamar("hostinterface.update", {"interfaceid": atual["interfaceid"], **nova})
        else:
            # Trocou de agente para SNMP (ou o contrario). O Zabbix nao deixa
            # tirar a interface enquanto houver item pendurado nela.
            self.tirar_portas(hostid, manter=None)
            self.zabbix.chamar("host.update", {
                "hostid": hostid,
                "templates": manuais,
                "templates_clear": [m for m in ligados if m["templateid"] in nossos],
            })
            self.zabbix.chamar("host.update", {"hostid": hostid, "interfaces": [nova]})
            sobrando = []

        outras = [e for e in host["tags"] if e["tag"] not in NOSSAS_ETIQUETAS]
        self.zabbix.chamar("host.update", {
            "hostid": hostid,
            **self.basico(equipamento),
            "tags": outras + self.etiquetas(equipamento),
            "templates": manuais + desejados,
            "templates_clear": sobrando,
        })
        return hostid

    def gravar_comunidade(self, hostid, valor):
        macro = "{$SNMP_COMMUNITY}"
        achada = self.zabbix.chamar(
            "usermacro.get", {"output": ["hostmacroid"], "hostids": hostid, "filter": {"macro": macro}}
        )
        # type 1 = texto secreto: nao aparece na tela do Zabbix.
        if achada:
            self.zabbix.chamar("usermacro.update", {
                "hostmacroid": achada[0]["hostmacroid"], "value": valor, "type": 1,
            })
        else:
            self.zabbix.chamar("usermacro.create", {
                "hostid": hostid, "macro": macro, "value": valor, "type": 1,
            })

    # ------------------------------------------- porta testada (camera, DVR...)

    def tirar_portas(self, hostid, manter):
        itens = self.zabbix.chamar("item.get", {
            "output": ["itemid", "key_"], "hostids": hostid, "inherited": False,
            "search": {"key_": CHAVE_PORTA}, "startSearch": True,
        })
        velhos = [i["itemid"] for i in itens if i["key_"] != manter]
        if velhos:
            self.zabbix.chamar("item.delete", velhos)
        return any(i["key_"] == manter for i in itens)

    def testar_porta(self, hostid, equipamento):
        porta = equipamento["porta"]
        chave = f"{CHAVE_PORTA}{porta}]" if porta else None
        if self.tirar_portas(hostid, manter=chave) or not chave:
            return
        interface = self.zabbix.chamar(
            "hostinterface.get", {"output": ["interfaceid"], "hostids": hostid}
        )[0]["interfaceid"]
        self.zabbix.chamar("item.create", {
            "hostid": hostid, "interfaceid": interface, "name": f"Porta {porta}",
            "key_": chave, "type": 3, "value_type": 3, "delay": "1m",
            "tags": [{"tag": "component", "value": "porta"}],
        })
        # Equipamento desligado ja avisa pelo ping: sem a dependencia viriam dois.
        sem_ping = self.zabbix.chamar("trigger.get", {
            "output": ["triggerid"], "hostids": hostid,
            "search": {"description": "Unavailable by ICMP ping"},
        })
        self.zabbix.chamar("trigger.create", {
            "description": f"Porta {porta} nao responde",
            "expression": f"max(/{equipamento['tecnico']}/{chave},#3)=0",
            "priority": 4,
            "dependencies": [{"triggerid": t["triggerid"]} for t in sem_ping],
        })

    # ------------------------------------------------------------- execucao

    def executar(self):
        falhas, vistos = 0, set()
        for equipamento in self.equipamentos:
            tipo = TIPOS[equipamento["tipo"]]
            try:
                host = self.achar(equipamento)
                if host:
                    hostid, feito = self.atualizar(host, equipamento), "atualizado"
                else:
                    hostid, feito = self.criar(equipamento), "novo"
                vistos.add(hostid)
                if tipo.via == SNMP:
                    self.gravar_comunidade(hostid, equipamento["comunidade"])
                if tipo.via == PING:
                    self.testar_porta(hostid, equipamento)
            except ErroDaApi as erro:
                falhas += 1
                feito = f"FALHOU: {erro}"
                if host:
                    vistos.add(host["hostid"])
            print(f"  {equipamento['nome'][:30]:<30}  {equipamento['ip']:<15}  "
                  f"{equipamento['tipo']:<17}  {feito}")

        sairam = [h for h in self.existentes if self.da_planilha(h) and h["hostid"] not in vistos]
        if sairam:
            print("\n  Estao no Zabbix, mas nao estao mais na planilha:")
            for host in sairam:
                print(f"    - {host['name']}")
            print("  Continuam monitorados. Para tirar, apague pela tela do Zabbix\n"
                  "  (Data collection > Hosts) - o historico deles vai junto.")
        return falhas


def main():
    caminho = sys.argv[1] if len(sys.argv) > 1 else os.path.join(RAIZ, "dados", "equipamentos.csv")
    try:
        linhas = planilha.ler(caminho)
    except FileNotFoundError:
        morrer(f"nao achei a planilha {caminho}")
    except ValueError as erro:
        morrer(str(erro))

    equipamentos, erros = planilha.conferir(linhas)
    if erros:
        print("\n  A planilha tem problemas. Nada foi cadastrado.\n", file=sys.stderr)
        for erro in erros:
            print(f"    - {erro}", file=sys.stderr)
        print(f"\n  Tipos aceitos: {', '.join(TIPOS)}\n", file=sys.stderr)
        sys.exit(1)
    if not equipamentos:
        morrer("a planilha so tem as linhas de exemplo. Preencha com os seus equipamentos.")

    print(f"\n  Cadastrando {len(equipamentos)} equipamento(s)...\n")
    falhas = Cadastro(Zabbix(), equipamentos).executar()
    if falhas:
        morrer(f"{falhas} equipamento(s) nao entraram. O motivo esta na lista acima.")
    print("\n  Pronto. Os primeiros dados aparecem no Grafana em 2 a 5 minutos.\n")


if __name__ == "__main__":
    main()
