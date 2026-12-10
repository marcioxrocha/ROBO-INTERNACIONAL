"""Filtra os logs do MT5 da conta demo (expert + diario) para UM robo (magic).

Saida compacta, pensada para caber em poucas centenas de linhas:
  1. Config observada nas ordens (dist. SL/TP, "max N" do LIMITE) x .set esperado
  2. Eventos do robo no log Experts (floods de SPREAD colapsados em janelas)
  3. Posicoes do robo: ordem -> fill -> modificacoes -> saida (SL/TP/outro), pts e R$
  4. Ordens pendentes com a mesma assinatura SL/TP que nunca executaram (heuristico)

O diario (journal) nao traz magic: a posse vem dos tickets que o robo imprime em
"Posicao adicionada: ticket=T" (ticket da posicao = ticket da ordem de abertura).
A saida de cada posicao e casada pelo horario de "Posicao removida" + preco = SL/TP.

Uso:
  python -I filtra_logs_demo.py --expert expert_AAAAMMDD.log --diario diario_AAAAMMDD.log
         --magic 4023 [--set "VERIFICADOS/DELTA - v23/configs/1/config.set"]
         [--ponto 0.2] [--custo 0.51] [--verbose]
"""
import argparse
import re
import sys
from collections import Counter, defaultdict

RE_CONTA = re.compile(r"^'\d+': ")
RE_REQ = re.compile(r"^(buy|sell)( limit| stop)? ([\d.]+) (\S+) at ([\d.]+)(?: sl: ([\d.]+))?(?: tp: ([\d.]+))?$")
RE_ORDER = re.compile(r"^order #(\d+) (buy|sell)( limit| stop)? ([\d.]+) / ([\d.]+) (\S+) at ([\d.]+) done")
RE_DEAL = re.compile(r"^deal #(\d+) (buy|sell) ([\d.]+) (\S+) at ([\d.]+) done \(based on order #(\d+)\)")
RE_MOD = re.compile(r"^modify #(\d+) (buy|sell) [\d.]+ \S+ -> sl: ([\d.]+), tp: ([\d.]+) done")
RE_CANCEL = re.compile(r"^cancel #(\d+) ")
RE_FALHA = re.compile(r"failed|rejected|invalid|error", re.I)
RE_ADD = re.compile(r"Posi\S+ adicionada: ticket=(\d+) tipo=(\w+) preco_referencia=([\d.]+)")
RE_DEL = re.compile(r"Posi\S+ removida \(fechada\): ticket=(\d+)")
RE_LIMITE = re.compile(r"\[LIMITE\].*?(?:mercado ([\d.]+))?.*?(?:\(max ([\d.]+)\))?$")
RE_NUM = re.compile(r"-?\d+(?:\.\d+)?")


def ler(caminho):
    with open(caminho, "rb") as f:
        bruto = f.read()
    if bruto[:2] in (b"\xff\xfe", b"\xfe\xff"):
        texto = bruto.decode("utf-16")
    else:
        texto = bruto.decode("utf-8", errors="replace")
    linhas = []
    for ln in texto.lstrip("﻿").splitlines():
        partes = ln.split("\t")
        if len(partes) >= 5:
            linhas.append((partes[2], partes[3], "\t".join(partes[4:])))
    return linhas


def seg(hora):
    h, m, s = hora.split(":")
    return int(h) * 3600 + int(m) * 60 + float(s)


def ler_set(caminho):
    with open(caminho, "rb") as f:
        bruto = f.read()
    texto = bruto.decode("utf-16") if bruto[:2] == b"\xff\xfe" else bruto.decode("utf-8", errors="replace")
    valores = {}
    for ln in texto.splitlines():
        ln = ln.strip().lstrip("﻿")
        if ln and not ln.startswith(";") and "=" in ln:
            k, v = ln.split("=", 1)
            valores[k] = v.split("||")[0]
    return valores


def colapsar(eventos):
    """Junta linhas seguidas cuja mensagem so difere nos numeros (floods de SPREAD etc.)."""
    saida = []
    for hora, fonte, msg in eventos:
        chave = (fonte, RE_NUM.sub("N", msg))
        if saida and saida[-1]["chave"] == chave:
            saida[-1]["fim"] = hora
            saida[-1]["n"] += 1
        else:
            saida.append({"chave": chave, "ini": hora, "fim": hora, "n": 1, "fonte": fonte, "msg": msg})
    return saida


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--expert", required=True)
    ap.add_argument("--diario", required=True)
    ap.add_argument("--magic", required=True)
    ap.add_argument("--set", dest="arq_set")
    ap.add_argument("--ponto", type=float, default=0.2, help="R$ por ponto por contrato (WIN = 0.2)")
    ap.add_argument("--custo", type=float, default=0.51, help="R$ por contrato por trade")
    ap.add_argument("--verbose", action="store_true", help="lista cada modificacao de SL/TP")
    a = ap.parse_args()
    tag = f"[{a.magic}]"
    sys.stdout.reconfigure(encoding="utf-8")

    expert = ler(a.expert)
    diario = ler(a.diario)

    # ---- fontes (grafico) do robo: as que imprimem com o magic ----
    fontes = {f for _, f, m in expert if m.startswith(tag)}
    outras_tags = defaultdict(set)  # ticket -> magics que o "adicionaram"
    eventos, adicionadas, removidas, inits, maxs, mercado_sinal = [], {}, {}, [], set(), {}
    for hora, fonte, msg in expert:
        mt = re.match(r"\[(\d+)\]", msg)
        madd = RE_ADD.search(msg)
        if madd and mt:
            outras_tags[madd.group(1)].add(mt.group(1))
        if fonte not in fontes or (mt and mt.group(1) != a.magic):
            continue
        eventos.append((hora, fonte, msg))
        if "Alterando de" in msg:
            inits.append(seg(hora))
        if madd:
            adicionadas.setdefault(madd.group(1), (hora, madd.group(2), float(madd.group(3))))
        mdel = RE_DEL.search(msg)
        if mdel:
            removidas[mdel.group(1)] = hora
        if "[LIMITE]" in msg:
            mx = re.search(r"\(max ([\d.]+)\)", msg)
            if mx:
                maxs.add(mx.group(1))
            mm = re.search(r"mercado ([\d.]+)", msg)
            if mm:
                mercado_sinal[seg(hora)] = float(mm.group(1))

    # ---- diario: indexa pedidos, ordens, deals, modificacoes ----
    reqs, ordens, deals, mods, falhas, cancels, exp_diario = [], {}, [], defaultdict(list), defaultdict(list), set(), []
    nomes = {f.split(" (")[0] for f in fontes}
    for hora, fonte, msg in diario:
        if fonte != "Trades":
            if any(n in msg for n in nomes):
                exp_diario.append((hora, fonte, msg))
            continue
        msg = RE_CONTA.sub("", msg)
        m = RE_REQ.match(msg)
        if m:
            reqs.append((hora, m))
            continue
        m = RE_ORDER.match(msg)
        if m:
            ordens[m.group(1)] = (hora, m)
            continue
        m = RE_DEAL.match(msg)
        if m:
            deals.append((hora, m))
            continue
        m = RE_MOD.match(msg)
        if m:
            mods[m.group(1)].append((hora, float(m.group(3)), float(m.group(4))))
            continue
        m = RE_CANCEL.match(msg)
        if m:
            cancels.add(m.group(1))
            continue
        if RE_FALHA.search(msg):
            for t in re.findall(r"#(\d+)", msg):
                falhas[t].append((hora, msg))

    def pedido_da_ordem(ticket):
        """Pedido (com sl/tp) que originou a ordem: o ultimo com mesmo tipo/preco antes do 'done'."""
        if ticket not in ordens:
            return None
        hora_o, mo = ordens[ticket]
        tipo, preco = mo.group(2) + (mo.group(3) or ""), float(mo.group(7))
        melhor = None
        for hora_r, mr in reqs:
            if seg(hora_r) > seg(hora_o) + 0.001:
                break
            if mr.group(1) + (mr.group(2) or "") == tipo and float(mr.group(5)) == preco:
                melhor = (hora_r, mr)
        return melhor

    # ---- posicoes proprias: adicionadas fora da adocao do OnInit ----
    proprias, adotadas = [], []
    for t, (hora, tipo, ref) in adicionadas.items():
        s = seg(hora)
        if any(0 <= s - i <= 2 for i in inits) and t not in ordens:
            adotadas.append((t, hora, tipo, outras_tags.get(t, set())))
        else:
            proprias.append(t)

    print(f"=== ROBO magic {a.magic} | graficos: {', '.join(sorted(fontes)) or 'nenhum'}")
    for hora, fonte, msg in exp_diario:
        print(f"  diario {hora} {msg}")

    # ---- 1. config observada x set ----
    print("\n=== 1. CONFIG OBSERVADA NAS ORDENS x SET")
    assinaturas = Counter()
    for t in proprias:
        p = pedido_da_ordem(t)
        if p and p[1].group(6):
            mr = p[1]
            preco, sl, tp = float(mr.group(5)), float(mr.group(6)), float(mr.group(7) or 0)
            assinaturas[(mr.group(1), abs(sl - preco), abs(tp - preco) if tp else 0)] += 1
    for (lado, dsl, dtp), n in sorted(assinaturas.items()):
        print(f"  observado {lado:4s}: SL {dsl:.0f} pts, TP {dtp:.0f} pts  ({n} ordens)")
    if maxs:
        print(f"  observado MaxAlemMercado (log LIMITE): {', '.join(sorted(maxs))}")
    if a.arq_set:
        cfg = ler_set(a.arq_set)
        chaves = [k for k in cfg if re.search(r"StopLoss|TakeProfit|MaxAlem|Timeframe|ZScore|Sensib|Distancia|Trailing", k)]
        print("  set esperado: " + "  ".join(f"{k}={cfg[k]}" for k in chaves))

    # ---- 2. eventos ----
    print("\n=== 2. EVENTOS DO ROBO (log Experts, repeticoes colapsadas)")
    for e in colapsar(eventos):
        msg = e["msg"][:150]
        if e["n"] > 1:
            print(f"  {e['ini'][:8]}-{e['fim'][:8]} x{e['n']:<4d} {e['fonte']} {msg}")
        else:
            print(f"  {e['ini'][:12]}       {e['fonte']} {msg}")
    for t, hora, tipo, tags in adotadas:
        print(f"  ! {hora[:8]} ticket {t} ({tipo}) adotado no OnInit, nao e do robo (tambem em magics {sorted(tags)})")

    # ---- 3. posicoes ----
    print("\n=== 3. POSICOES DO ROBO")
    print("  ticket      lado  entrada   tipo/preco_ordem  fill    merc_sinal  SL_ini TP_ini  nMod SL_fim  saida    hora_saida  motivo  pts    R$liq")
    deals_usados, total_pts, total_rs = set(), 0.0, 0.0
    for t in sorted(proprias, key=lambda x: seg(adicionadas[x][0])):
        hora_add, tipo, ref = adicionadas[t]
        ped = pedido_da_ordem(t)
        abertura = next(((h, m) for h, m in deals if m.group(6) == t), None)
        if not abertura:
            print(f"  {t} {tipo} {hora_add[:8]} sem deal de abertura no diario")
            continue
        deals_usados.add(abertura[1].group(1))
        lado = abertura[1].group(2)
        qtd, fill = float(abertura[1].group(3)), float(abertura[1].group(5))
        ord_txt, sl0, tp0 = "mercado", None, None
        if ped:
            mr = ped[1]
            ord_txt = f"{(mr.group(2) or ' mkt').strip()} {float(mr.group(5)):.0f}"
            sl0 = float(mr.group(6)) if mr.group(6) else None
            tp0 = float(mr.group(7)) if mr.group(7) else None
        s_ord = seg(ped[0]) if ped else seg(abertura[0])
        merc = next((v for k, v in mercado_sinal.items() if abs(k - s_ord) < 1), None)
        lista_mod = mods.get(t, [])
        sl_fim = lista_mod[-1][1] if lista_mod else sl0
        tp_fim = lista_mod[-1][2] if lista_mod else tp0
        # saida: deal oposto perto do "Posicao removida", preferindo preco = SL/TP vigente
        saida = None
        if t in removidas:
            s_rem, oposto, cand = seg(removidas[t]), ("sell" if lado == "buy" else "buy"), []
            for h, m in deals:
                if m.group(2) != oposto or m.group(1) in deals_usados:
                    continue
                dt = abs(seg(h) - s_rem)
                if dt <= 3:
                    p = float(m.group(5))
                    casa = 0 if p in (sl_fim, tp_fim) or any(p in (x[1], x[2]) for x in lista_mod) else 1
                    cand.append((casa, dt, h, m))
            if cand:
                saida = min(cand, key=lambda c: (c[0], c[1]))
        if saida:
            casa, _, h_s, m_s = saida
            deals_usados.add(m_s.group(1))
            p_s = float(m_s.group(5))
            motivo = "SL" if p_s == sl_fim else "TP" if p_s == tp_fim else ("SL*" if casa == 0 else "outro")
            pts = (p_s - fill) if lado == "buy" else (fill - p_s)
            rs = pts * a.ponto * qtd - a.custo * qtd
            total_pts += pts
            total_rs += rs
            saida_txt = f"{p_s:<8.0f} {h_s[:8]}    {motivo:6s} {pts:+6.0f} {rs:+8.2f}"
        else:
            saida_txt = "aberta/nao casada"
        fmt = lambda v: f"{v:.0f}" if v else "-"
        print(f"  {t} {lado:4s} {abertura[0][:8]}  {ord_txt:16s}  {fill:<7.0f} {fmt(merc):10s}  {fmt(sl0):6s} {fmt(tp0):6s}  "
              f"{len(lista_mod):4d} {fmt(sl_fim):6s}  {saida_txt}")
        if a.verbose:
            for h, sl, tp in lista_mod:
                print(f"      mod {h[:12]} sl {sl:.0f} tp {tp:.0f}")
        for h, msg in falhas.get(t, []):
            print(f"      FALHA {h[:12]} {msg[:140]}")
    print(f"  TOTAL: {total_pts:+.0f} pts | R$ {total_rs:+.2f} liquido (custo R${a.custo}/contrato)")

    # ---- 4. pendentes nao executadas com a mesma assinatura ----
    print("\n=== 4. PENDENTES COM A MESMA ASSINATURA SL/TP QUE NAO EXECUTARAM (heuristico: outro robo com o mesmo SL/TP cairia aqui)")
    n = 0
    for t, (hora_o, mo) in sorted(ordens.items(), key=lambda kv: seg(kv[1][0])):
        if t in proprias:
            continue
        ped = pedido_da_ordem(t)
        if not ped or not ped[1].group(6) or not mo.group(3):
            continue
        mr = ped[1]
        preco = float(mr.group(5))
        chave = (mr.group(1), abs(float(mr.group(6)) - preco), abs(float(mr.group(7) or 0) - preco) if mr.group(7) else 0)
        if chave in assinaturas:
            n += 1
            print(f"  {hora_o[:8]} #{t} {mr.group(1)}{mr.group(2)} {preco:.0f} sl {mr.group(6)} tp {mr.group(7)} "
                  f"{'cancelada' if t in cancels else 'sem cancel no log'}")
    if not n:
        print("  nenhuma")


if __name__ == "__main__":
    main()
