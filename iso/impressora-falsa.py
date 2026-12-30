#!/usr/bin/env python3
"""Impressora SNMP v2c de mentira, para o iso/testar-stack.sh.

    python3 iso/impressora-falsa.py IP [porta]

Toner preto em 5%, cilindro em 75% e um recipiente de residuo, que o modelo do
Zabbix tem que ignorar. So biblioteca padrao: os simuladores prontos dependem de
pacotes que mudam de nome e param de funcionar.
"""
import socket
import sys

INTEIRO, TEXTO, OID, LISTA, CONTADOR = 0x02, 0x04, 0x06, 0x30, 0x41
GET, GETNEXT, RESPOSTA, GETBULK = 0xA0, 0xA1, 0xA2, 0xA5
NAO_EXISTE, FIM = 0x81, 0x82

SUPRIMENTO = "1.3.6.1.2.1.43.11.1.1"
DADOS = {
    "1.3.6.1.2.1.1.1.0": "HP ETHERNET MULTI-ENVIRONMENT, JETDIRECT, LaserJet de teste",
    "1.3.6.1.2.1.1.5.0": "IMPRESSORA-TESTE",
    "1.3.6.1.2.1.25.3.2.1.3.1": "HP LaserJet de teste",
    "1.3.6.1.2.1.25.3.5.1.1.1": 3,
    "1.3.6.1.2.1.43.10.2.1.4.1.1": (CONTADOR, 12345),
    # classe (3 = se gasta, 4 = enche), nome, capacidade, nivel
    **{f"{SUPRIMENTO}.{coluna}.1.{n}": valor
       for n, linha in enumerate([(3, "Toner preto", 2000, 100),
                                  (3, "Cilindro", 12000, 9000),
                                  (4, "Recipiente de residuo", 100, 5)], 1)
       for coluna, valor in zip((4, 6, 8, 9), linha)},
}


def campo(tipo, conteudo):
    tamanho = len(conteudo)
    if tamanho < 128:
        return bytes([tipo, tamanho]) + conteudo
    return bytes([tipo, 0x82]) + tamanho.to_bytes(2, "big") + conteudo


def inteiro(valor, tipo=INTEIRO):
    return campo(tipo, valor.to_bytes(valor.bit_length() // 8 + 1, "big", signed=True))


def oid(partes):
    saida = bytes([partes[0] * 40 + partes[1]])
    for parte in partes[2:]:
        grupo = [parte & 0x7F]
        while parte := parte >> 7:
            grupo.append(0x80 | parte & 0x7F)
        saida += bytes(reversed(grupo))
    return campo(OID, saida)


def valor(dado):
    if isinstance(dado, str):
        return campo(TEXTO, dado.encode())
    return inteiro(dado[1], dado[0]) if isinstance(dado, tuple) else inteiro(dado)


def ler(dados):
    """Separa os campos de um trecho: [(tipo, conteudo), ...]."""
    campos, i = [], 0
    while i < len(dados):
        tipo, tamanho, i = dados[i], dados[i + 1], i + 2
        if tamanho & 0x80:
            n = tamanho & 0x7F
            tamanho, i = int.from_bytes(dados[i:i + n], "big"), i + n
        campos.append((tipo, dados[i:i + tamanho]))
        i += tamanho
    return campos


def ler_oid(dados):
    partes, atual = list(divmod(dados[0], 40)), 0
    for byte in dados[1:]:
        atual = atual << 7 | byte & 0x7F
        if not byte & 0x80:
            partes.append(atual)
            atual = 0
    return tuple(partes)


ARVORE = {tuple(map(int, chave.split("."))): dado for chave, dado in DADOS.items()}
ORDEM = sorted(ARVORE)


def proximo(chave):
    return next((o for o in ORDEM if o > chave), None)


def par(chave, conteudo):
    return campo(LISTA, oid(chave) + conteudo)


def seguinte(chave):
    achado = proximo(chave)
    return (achado, par(achado, valor(ARVORE[achado]))) if achado else (chave, par(chave, campo(FIM, b"")))


def responder(pacote):
    versao, comunidade, (operacao, corpo) = ler(ler(pacote)[0][1])
    if comunidade[1] != b"public":
        return None
    pedido, a, b, (_, lista) = ler(corpo)
    chaves = [ler_oid(ler(item)[0][1]) for _, item in ler(lista)]
    pares = []
    if operacao == GET:
        pares = [par(c, valor(ARVORE[c]) if c in ARVORE else campo(NAO_EXISTE, b"")) for c in chaves]
    elif operacao == GETNEXT:
        pares = [seguinte(c)[1] for c in chaves]
    elif operacao == GETBULK:
        unicos, vezes = int.from_bytes(a[1], "big"), int.from_bytes(b[1], "big")
        pares = [seguinte(c)[1] for c in chaves[:unicos]]
        chaves = chaves[unicos:]
        for _ in range(min(vezes, 20)):
            voltas = [seguinte(c) for c in chaves]
            chaves = [c for c, _ in voltas]
            pares += [p for _, p in voltas]
    resposta = campo(RESPOSTA, campo(*pedido) + inteiro(0) + inteiro(0) + campo(LISTA, b"".join(pares)))
    return campo(LISTA, campo(*versao) + campo(*comunidade) + resposta)


def main():
    porta = int(sys.argv[2]) if len(sys.argv) > 2 else 161
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as rede:
        rede.bind((sys.argv[1], porta))
        print(f"impressora falsa em {sys.argv[1]}:{porta}", flush=True)
        while True:
            pacote, origem = rede.recvfrom(65535)
            if resposta := responder(pacote):
                rede.sendto(resposta, origem)


if __name__ == "__main__":
    main()
