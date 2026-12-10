//! Relatório HTML autocontido (sem internet) com gráficos em SVG.

use crate::backtest::{Resultado, Stats};
use crate::config::Config;
use crate::montecarlo::Horizonte;
use serde_json::json;

/// Estimativa de custo de IA (preenchida em main a partir do backtest).
pub struct CustoIA {
    pub jev_chamadas_pregao: f64,
    pub jev_tokens_chamada: f64,
    pub jev_tokens_sem_vies: f64,
}

fn usd(x: f64) -> String {
    if x < 0.01 { format!("US$ {:.4}", x).replace('.', ",") } else { format!("US$ {:.2}", x).replace('.', ",") }
}

pub struct Janela<'a> {
    pub nome: String,
    pub pregoes_pedidos: usize,
    pub resultado: Option<&'a Resultado>,
}

fn brl(x: f64) -> String {
    let neg = x < 0.0;
    let s = format!("{:.2}", x.abs());
    let (int, dec) = s.split_once('.').unwrap();
    let mut out = String::new();
    for (i, ch) in int.chars().enumerate() {
        if i > 0 && (int.len() - i) % 3 == 0 {
            out.push('.');
        }
        out.push(ch);
    }
    format!("{}R$ {},{}", if neg { "−" } else { "" }, out, dec)
}

fn pctf(x: f64) -> String {
    format!("{:.1}%", x).replace('.', ",")
}

fn linha_stats(nome: &str, s: &Stats) -> String {
    format!(
        "<tr><td>{nome}</td><td>{}</td><td>{}</td><td>{}</td><td>{}</td><td>{}</td><td>{}</td><td>{:.2}</td><td>{}</td><td>{}</td></tr>",
        s.pregoes,
        brl(s.capital_final),
        pctf(s.retorno_pct),
        pctf(s.max_dd_pct),
        s.trades,
        pctf(s.acerto_pct),
        if s.profit_factor.is_finite() { s.profit_factor } else { 99.0 },
        brl(s.expectativa_brl),
        s.dias_limite
    )
}

pub fn gerar(cfg: &Config, fonte_dados: &str, sintetico: bool, completo: &Resultado, janelas: &[Janela], mc: &[Horizonte], custo: &CustoIA) -> String {
    let c = &cfg.conta;
    let lim = match (c.perda_diaria_max_pct, c.perda_diaria_max_brl) {
        (Some(p), Some(v)) => format!("{} ou {} (o menor)", pctf(p), brl(v)),
        (Some(p), None) => pctf(p),
        (None, Some(v)) => brl(v),
        (None, None) => "sem limite".into(),
    };
    let s = &completo.stats;
    let periodo = match (completo.dias.first(), completo.dias.last()) {
        (Some(a), Some(b)) => format!("{} a {}", a.dia.format("%d/%m/%Y"), b.dia.format("%d/%m/%Y")),
        _ => "—".into(),
    };

    let curva: Vec<_> = completo.dias.iter().map(|d| json!([d.dia.format("%d/%m/%Y").to_string(), (d.capital_fim * 100.0).round() / 100.0])).collect();
    let mc_json: Vec<_> = mc
        .iter()
        .map(|h| {
            let passo = (h.bandas.len() / 300).max(1);
            let b: Vec<_> = h
                .bandas
                .iter()
                .enumerate()
                .filter(|(i, _)| i % passo == 0 || *i == h.bandas.len() - 1)
                .map(|(i, x)| json!([i + 1, x[0].round(), x[1].round(), x[2].round(), x[3].round(), x[4].round()]))
                .collect();
            json!({"nome": h.nome, "bandas": b})
        })
        .collect();

    let mut tabela_hist = String::new();
    tabela_hist.push_str(&linha_stats(&format!("Todo o histórico ({periodo})"), s));
    for j in janelas {
        match j.resultado {
            Some(r) => tabela_hist.push_str(&linha_stats(&format!("Recorte recente: {}", j.nome), &r.stats)),
            None => tabela_hist.push_str(&format!(
                "<tr><td>Recorte recente: {}</td><td colspan=9 class=muted>histórico insuficiente (precisa de ~{} pregões)</td></tr>",
                j.nome, j.pregoes_pedidos
            )),
        }
    }

    let mut blocos_mc = String::new();
    for (i, h) in mc.iter().enumerate() {
        blocos_mc.push_str(&format!(
            r#"<section class="card">
  <h3>{nome} ({preg} pregões)</h3>
  <div class="tiles">
    <div class="tile"><span>Capital mediano no fim</span><b>{p50}</b><small>{ret} no cenário do meio</small></div>
    <div class="tile"><span>Faixa provável (25%–75%)</span><b>{p25} – {p75}</b><small>metade dos cenários fica aqui</small></div>
    <div class="tile"><span>Cenário ruim (5%)</span><b>{p5}</b><small>1 em 20 termina abaixo disso</small></div>
    <div class="tile"><span>Chance de terminar no prejuízo</span><b>{pp}</b><small>perder mais de 20%: {p20}</small></div>
    <div class="tile"><span>Queda máxima (drawdown)</span><b>{ddm}</b><small>mediana · 5% piores: {dd95}</small></div>
    <div class="tile"><span>Robô parado por capital baixo</span><b>{par}</b><small>abaixo de {lim_par}% do inicial</small></div>
  </div>
  <div class="chart" id="mc{i}"></div>
  {aviso_h}
  <p class="legend"><i class="sw sw-a"></i>5%–95% dos cenários <i class="sw sw-b"></i>25%–75% <i class="sw sw-l"></i>mediana <i class="sw sw-d"></i>capital inicial</p>
</section>"#,
            nome = h.nome,
            preg = h.pregoes,
            p50 = brl(h.p_final[2]),
            ret = pctf(h.retorno_mediano_pct),
            p25 = brl(h.p_final[1]),
            p75 = brl(h.p_final[3]),
            p5 = brl(h.p_final[0]),
            pp = pctf(h.prob_prejuizo),
            p20 = pctf(h.prob_perder_20),
            ddm = pctf(h.dd_mediano_pct),
            dd95 = pctf(h.dd_p95_pct),
            par = pctf(h.prob_parada),
            lim_par = c.parar_se_capital_abaixo_pct,
            aviso_h = if h.pregoes > completo.dias.len() * 2 {
                format!(
                    r#"<div class="warn">Este horizonte ({} pregões) é {:.0}× maior que o histórico testado ({} pregões): a simulação repete o mesmo período muitas vezes e os números não são confiáveis.</div>"#,
                    h.pregoes,
                    h.pregoes as f64 / completo.dias.len().max(1) as f64,
                    completo.dias.len()
                )
            } else {
                String::new()
            },
        ));
    }

    // ---- custo de IA
    let k = &cfg.custos;
    let jev_dia = custo.jev_chamadas_pregao * custo.jev_tokens_chamada / 1e6 * k.jev_usd_milhao_entrada;
    let ta_exec = k.ta_tokens_deep_entrada / 1e6 * k.llm_deep_usd_milhao_entrada
        + k.ta_tokens_deep_saida / 1e6 * k.llm_deep_usd_milhao_saida
        + k.ta_tokens_quick_entrada / 1e6 * k.llm_quick_usd_milhao_entrada
        + k.ta_tokens_quick_saida / 1e6 * k.llm_quick_usd_milhao_saida;
    let ta_dia = ta_exec * k.ta_execucoes_por_dia;
    let fx = k.cambio_brl_usd;
    let celula = |v: f64| format!("{}<br><small class=muted2>{}</small>", brl(v * fx), usd(v));
    let mut cab_h = String::new();
    let mut lin_jev = String::new();
    let mut lin_ta = String::new();
    let mut lin_tot = String::new();
    let mut horiz: Vec<(String, f64)> = vec![("Período testado".into(), s.pregoes as f64)];
    horiz.extend(mc.iter().map(|h| (h.nome.clone(), h.pregoes as f64)));
    for (nome, n) in &horiz {
        cab_h.push_str(&format!("<th>{} ({:.0} pregões)</th>", nome, n));
        lin_jev.push_str(&format!("<td>{}</td>", celula(jev_dia * n)));
        lin_ta.push_str(&format!("<td>{}</td>", celula(ta_dia * n)));
        lin_tot.push_str(&format!("<td><b>{}</b></td>", celula((jev_dia + ta_dia) * n)));
    }
    let custo_periodo_brl = (jev_dia + ta_dia) * s.pregoes as f64 * fx;
    let lucro = s.capital_final - s.capital_inicial;
    let vps_periodo = k.vps_brl_mes * s.pregoes as f64 / 21.0;
    let anos = (s.pregoes as f64 / 252.0).max(1e-9);
    let liq = |ia: f64, vps: f64| lucro - ia - vps;
    let tabela_liq = format!(
        r#"<table><thead><tr><th>Cenário</th><th>Resultado do backtest</th><th>IA</th><th>VPS</th><th>Líquido no período</th><th>Líquido por ano</th></tr></thead><tbody>
<tr><td>Só regras, no seu PC</td><td>{l}</td><td>R$ 0,00</td><td>R$ 0,00</td><td><b>{a}</b></td><td>{a2}</td></tr>
<tr><td>Regras + VPS</td><td>{l}</td><td>R$ 0,00</td><td>{v}</td><td><b>{b}</b></td><td>{b2}</td></tr>
<tr><td>Jev + TradingAgents + VPS</td><td>{l}</td><td>{i}</td><td>{v}</td><td><b>{c}</b></td><td>{c2}</td></tr>
</tbody></table><p class="nota">Corretagem, emolumentos (R$ {cc} por contrato por lado) e derrapagem ({sl} pts por lado) já estão descontados no resultado do backtest. VPS: R$ {vm} por mês (<code>vps_brl_mes</code> no config.toml).</p>"#,
        l = brl(lucro),
        i = brl(custo_periodo_brl),
        v = brl(vps_periodo),
        a = brl(liq(0.0, 0.0)),
        a2 = brl(liq(0.0, 0.0) / anos),
        b = brl(liq(0.0, vps_periodo)),
        b2 = brl(liq(0.0, vps_periodo) / anos),
        c = brl(liq(custo_periodo_brl, vps_periodo)),
        c2 = brl(liq(custo_periodo_brl, vps_periodo) / anos),
        cc = format!("{:.2}", c.custo_por_contrato_brl).replace('.', ","),
        sl = c.slippage_pts,
        vm = format!("{:.2}", k.vps_brl_mes).replace('.', ","),
    );
    let bloco_custo = format!(
        r#"<h2>3. Custo aproximado de IA</h2>
<p class="nota">O decisor <b>regras</b> não usa IA (custo zero). Abaixo, o custo se você ligar a <b>Jev</b> (decisor <code>jev</code> ou <code>jev_sombra</code>) e a <b>camada lenta</b> (TradingAgents, 1× por dia). Câmbio: R$ {fx} por US$.</p>
<section class="card tbl"><table>
<thead><tr><th>Componente</th><th>Volume por pregão</th><th>Custo/pregão</th>{cab_h}</tr></thead>
<tbody>
<tr><td>Jev (a cada decisão)</td><td>{jc:.0} chamadas × ~{jt:.0} tokens</td><td>{jd}</td>{lin_jev}</tr>
<tr><td>TradingAgents (camada lenta)</td><td>{te:.0} execução × ~{tt:.0} mil tokens</td><td>{td}</td>{lin_ta}</tr>
<tr><td><b>Total</b></td><td></td><td><b>{tot}</b></td>{lin_tot}</tr>
</tbody></table>
<p class="nota">No período testado, a IA custaria cerca de <b>{cp}</b>, contra um resultado de <b>{lu}</b> no backtest (calculado com o decisor regras; com a Jev decidindo o resultado seria outro).</p>
<h3 style="margin-top:16px">Resultado líquido de custos</h3>
{tabela_liq}
<p class="nota">Premissas (seção <code>[custos]</code> do config.toml): Jev a US$ {jp} por milhão de tokens de entrada, saída grátis; chamadas = consultas ao decisor no backtest ({jc:.0} por pregão, só com posição zerada e dentro do horário); ~{jt:.0} tokens por chamada com viés e teses do dia (~{js:.0} sem). TradingAgents: modelo deep {md} (US$ {di}/{do} por milhão entrada/saída) com ~{tde:.0} mil + {tds:.0} mil tokens, e quick {mq} (US$ {qi}/{qo}) com ~{tqe:.0} mil + {tqs:.0} mil tokens por execução — estimativa; o custo real aparece no painel do OpenRouter. Backtest com <code>--decisor jev</code> no histórico inteiro custa à parte (cada candle vira uma chamada, com cache).</p>
</section>"#,
        fx = format!("{:.2}", fx).replace('.', ","),
        cab_h = cab_h,
        jc = custo.jev_chamadas_pregao,
        jt = custo.jev_tokens_chamada,
        js = custo.jev_tokens_sem_vies,
        jd = celula(jev_dia),
        lin_jev = lin_jev,
        te = k.ta_execucoes_por_dia,
        tt = (k.ta_tokens_deep_entrada + k.ta_tokens_deep_saida + k.ta_tokens_quick_entrada + k.ta_tokens_quick_saida) / 1000.0,
        td = celula(ta_dia),
        lin_ta = lin_ta,
        tot = celula(jev_dia + ta_dia),
        lin_tot = lin_tot,
        cp = brl(custo_periodo_brl),
        lu = brl(lucro),
        tabela_liq = tabela_liq,
        jp = format!("{}", k.jev_usd_milhao_entrada).replace('.', ","),
        md = k.llm_deep_modelo,
        mq = k.llm_quick_modelo,
        di = format!("{}", k.llm_deep_usd_milhao_entrada).replace('.', ","),
        do = format!("{}", k.llm_deep_usd_milhao_saida).replace('.', ","),
        qi = format!("{}", k.llm_quick_usd_milhao_entrada).replace('.', ","),
        qo = format!("{}", k.llm_quick_usd_milhao_saida).replace('.', ","),
        tde = k.ta_tokens_deep_entrada / 1000.0,
        tds = k.ta_tokens_deep_saida / 1000.0,
        tqe = k.ta_tokens_quick_entrada / 1000.0,
        tqs = k.ta_tokens_quick_saida / 1000.0,
    );

    let aviso_sint = if sintetico {
        r#"<div class="warn"><b>Dados sintéticos.</b> Este relatório usa preços gerados aleatoriamente só para testar o sistema. Os números NÃO dizem nada sobre lucro real. Exporte o histórico do WIN pelo EA e rode de novo.</div>"#
    } else {
        ""
    };
    let aviso_amostra = if s.trades < 100 {
        format!(r#"<div class="warn"><b>Amostra pequena:</b> só {} trades no histórico. Projeções com menos de ~100 trades são muito incertas.</div>"#, s.trades)
    } else {
        String::new()
    };

    format!(
        r##"<!doctype html>
<html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Simulação WIN – jev-trader</title>
<style>
:root{{--bg:#f6f6f4;--surface:#fcfcfb;--ink:#0b0b0b;--ink2:#52514e;--muted:#8a8984;--grid:#e6e5e0;--line:#2a78d6;--band-a:rgba(42,120,214,.16);--band-b:rgba(42,120,214,.34);--warn-bg:#fff4e0;--warn-ink:#6b4500;--border:#e2e1dc}}
@media (prefers-color-scheme:dark){{:root:not([data-theme="light"]){{--bg:#121211;--surface:#1a1a19;--ink:#fff;--ink2:#c3c2b7;--muted:#8f8e86;--grid:#2d2d2a;--line:#3987e5;--band-a:rgba(57,135,229,.20);--band-b:rgba(57,135,229,.42);--warn-bg:#3a2c10;--warn-ink:#f5d9a0;--border:#2d2d2a}}}}
:root[data-theme="dark"]{{--bg:#121211;--surface:#1a1a19;--ink:#fff;--ink2:#c3c2b7;--muted:#8f8e86;--grid:#2d2d2a;--line:#3987e5;--band-a:rgba(57,135,229,.20);--band-b:rgba(57,135,229,.42);--warn-bg:#3a2c10;--warn-ink:#f5d9a0;--border:#2d2d2a}}
*{{box-sizing:border-box}}body{{margin:0;background:var(--bg);color:var(--ink);font:15px/1.5 system-ui,-apple-system,Segoe UI,Roboto,sans-serif}}
main{{max-width:1100px;margin:0 auto;padding:24px 16px 64px}}h1{{font-size:26px;margin:0 0 4px}}h2{{font-size:19px;margin:32px 0 12px}}h3{{font-size:16px;margin:0 0 12px}}
.sub{{color:var(--ink2);margin:0 0 16px}}.card{{background:var(--surface);border:1px solid var(--border);border-radius:12px;padding:16px;margin:12px 0}}
.params{{display:flex;flex-wrap:wrap;gap:8px 20px;color:var(--ink2)}}.params b{{color:var(--ink)}}
.tiles{{display:grid;grid-template-columns:repeat(3,1fr);gap:10px;margin-bottom:12px}}@media (max-width:760px){{.tiles{{grid-template-columns:repeat(2,1fr)}}}}@media (max-width:440px){{.tiles{{grid-template-columns:1fr}}}}
.tile{{border:1px solid var(--border);border-radius:10px;padding:10px 12px}}.tile span{{display:block;color:var(--ink2);font-size:13px}}.tile b{{display:block;font-size:18px;margin:2px 0}}.tile small{{color:var(--muted)}}
.chart{{position:relative;width:100%;height:280px}}.chart svg{{width:100%;height:100%;display:block}}
.tip{{position:absolute;pointer-events:none;background:var(--surface);border:1px solid var(--border);border-radius:8px;padding:6px 10px;font-size:13px;box-shadow:0 2px 8px rgba(0,0,0,.12);white-space:nowrap;display:none;z-index:2}}
.legend{{color:var(--ink2);font-size:13px;margin:8px 0 0}}.sw{{display:inline-block;width:14px;height:10px;border-radius:2px;margin:0 4px 0 12px;vertical-align:middle}}
.sw-a{{background:var(--band-a)}}.sw-b{{background:var(--band-b)}}.sw-l{{background:var(--line);height:3px}}.sw-d{{border-top:2px dashed var(--muted);height:0}}
table{{width:100%;border-collapse:collapse;font-size:14px}}th,td{{text-align:right;padding:6px 8px;border-bottom:1px solid var(--border)}}th:first-child,td:first-child{{text-align:left}}th{{color:var(--ink2);font-weight:600}}
.tbl{{overflow-x:auto}}.muted{{color:var(--muted);text-align:left!important}}
.warn{{background:var(--warn-bg);color:var(--warn-ink);border-radius:10px;padding:10px 14px;margin:12px 0}}
.nota{{color:var(--ink2);font-size:13px}}.muted2{{color:var(--muted)}}code{{font-size:12px;background:var(--grid);padding:1px 4px;border-radius:4px}}
</style></head><body><main>
<h1>Simulação WIN — jev-trader</h1>
<p class="sub">Gerado em {gerado} · dados: {fonte} · decisor: <b>{decisor}</b></p>
{aviso_sint}{aviso_amostra}
<div class="card params">
<span>Capital inicial <b>{cap}</b></span><span>Risco por trade <b>{risco}</b></span><span>Perda diária máx. <b>{lim}</b></span>
<span>Máx. contratos <b>{maxc}</b></span><span>Margem/contrato <b>{marg}</b></span><span>Custo/contrato/lado <b>{custo}</b></span><span>Derrapagem <b>{slip} pts</b></span>
<span>Stop <b>{sa}×ATR ({smin}–{smax} pts)</b></span><span>Alvo <b>{rr}× o stop</b></span>
</div>

<h2>1. Backtest no histórico</h2>
<section class="card">
<div class="tiles">
<div class="tile"><span>Capital final</span><b>{capf}</b><small>retorno {ret} · CAGR {cagr}</small></div>
<div class="tile"><span>Queda máxima</span><b>{dd}</b><small>do pico ao vale</small></div>
<div class="tile"><span>Trades</span><b>{ntr}</b><small>{tpd:.2} por pregão · acerto {acerto}</small></div>
<div class="tile"><span>Profit factor</span><b>{pf:.2}</b><small>expectativa {exp} ({expr:+.2} R)</small></div>
<div class="tile"><span>Dias que bateram o limite</span><b>{dlim}</b><small>de {preg} pregões</small></div>
<div class="tile"><span>Sharpe anualizado</span><b>{sharpe:.2}</b><small>retornos diários</small></div>
</div>
<div class="chart" id="hist"></div>
<p class="legend"><i class="sw sw-l"></i>capital ao fim de cada pregão <i class="sw sw-d"></i>capital inicial</p>
</section>
<section class="card tbl"><table>
<thead><tr><th>Janela</th><th>Pregões</th><th>Capital final</th><th>Retorno</th><th>Queda máx.</th><th>Trades</th><th>Acerto</th><th>PF</th><th>Expect./trade</th><th>Dias no limite</th></tr></thead>
<tbody>{tabela_hist}</tbody></table>
<p class="nota">Cada janela é um backtest separado começando com o capital inicial.</p></section>

<h2>2. Cenários futuros (Monte Carlo, {rod} simulações)</h2>
<p class="nota">Sorteia dias de pregão do backtest com reposição e recalcula o tamanho de cada operação com o capital do cenário, respeitando risco por trade, perda diária, margem e teto de contratos. Supõe que o futuro se parece com o passado testado — o que não é garantido.</p>
{blocos_mc}

{bloco_custo}

<p class="nota">Material técnico para estudo. Não é recomendação de investimento. Resultados passados e simulados não garantem resultados futuros.</p>
</main>
<script>
const HIST={curva};const MC={mc_json};const CAP0={cap0};
const fmt=v=>'R$ '+v.toLocaleString('pt-BR',{{minimumFractionDigits:0,maximumFractionDigits:0}});
function css(n){{return getComputedStyle(document.documentElement).getPropertyValue(n).trim()}}
function nice(min,max){{const r=max-min||1;const p=Math.pow(10,Math.floor(Math.log10(r/4)));const s=[1,2,2.5,5,10].map(m=>m*p).find(s=>r/s<=5)||p*10;const a=Math.floor(min/s)*s;const t=[];for(let v=a;v<=max+s*0.001;v+=s)t.push(v);if(t[t.length-1]<max)t.push(t[t.length-1]+s);return t}}
function chart(el,xs,series,bands,xlabel,tipf){{
 const W=el.clientWidth,H=el.clientHeight,m={{l:78,r:14,t:10,b:28}};const iw=W-m.l-m.r,ih=H-m.t-m.b;
 let lo=Infinity,hi=-Infinity;for(const s of series)for(const v of s.v){{lo=Math.min(lo,v);hi=Math.max(hi,v)}}for(const b of bands)for(let i=0;i<b.lo.length;i++){{lo=Math.min(lo,b.lo[i]);hi=Math.max(hi,b.hi[i])}}lo=Math.min(lo,CAP0);hi=Math.max(hi,CAP0);
 const ticks=nice(lo,hi);lo=ticks[0];hi=ticks[ticks.length-1];const n=xs.length;
 const X=i=>m.l+(n<=1?0:i/(n-1))*iw,Y=v=>m.t+ih-(v-lo)/(hi-lo||1)*ih;
 let s=`<svg viewBox="0 0 ${{W}} ${{H}}" role="img">`;
 for(const t of ticks)s+=`<line x1="${{m.l}}" x2="${{W-m.r}}" y1="${{Y(t)}}" y2="${{Y(t)}}" stroke="${{css('--grid')}}"/><text x="${{m.l-8}}" y="${{Y(t)+4}}" text-anchor="end" font-size="12" fill="${{css('--ink2')}}">${{fmt(t)}}</text>`;
 const xt=[0,Math.floor((n-1)/2),n-1];for(const i of xt)s+=`<text x="${{X(i)}}" y="${{H-8}}" text-anchor="${{i==0?'start':i==n-1?'end':'middle'}}" font-size="12" fill="${{css('--ink2')}}">${{xlabel(i)}}</text>`;
 s+=`<line x1="${{m.l}}" x2="${{W-m.r}}" y1="${{Y(CAP0)}}" y2="${{Y(CAP0)}}" stroke="${{css('--muted')}}" stroke-dasharray="5 4" stroke-width="1.5"/>`;
 for(const b of bands){{let d='M'+b.hi.map((v,i)=>X(i)+','+Y(v)).join('L')+'L'+b.lo.map((v,i)=>[X(i),Y(v)]).reverse().map(p=>p.join(',')).join('L')+'Z';s+=`<path d="${{d}}" fill="${{b.c}}"/>`}}
 for(const se of series)s+=`<path d="M${{se.v.map((v,i)=>X(i)+','+Y(v)).join('L')}}" fill="none" stroke="${{css('--line')}}" stroke-width="2" stroke-linejoin="round"/>`;
 s+=`<line id="cx" y1="${{m.t}}" y2="${{m.t+ih}}" stroke="${{css('--ink2')}}" stroke-width="1" visibility="hidden"/><circle id="cd" r="4" fill="${{css('--line')}}" stroke="${{css('--surface')}}" stroke-width="2" visibility="hidden"/><rect x="${{m.l}}" y="${{m.t}}" width="${{iw}}" height="${{ih}}" fill="transparent" id="hit"/></svg><div class="tip"></div>`;
 el.innerHTML=s;const svg=el.querySelector('svg'),tip=el.querySelector('.tip'),cx=el.querySelector('#cx'),cd=el.querySelector('#cd');
 const mv=e=>{{const r=svg.getBoundingClientRect();const px=(e.clientX-r.left)*W/r.width;let i=Math.round((px-m.l)/iw*(n-1));i=Math.max(0,Math.min(n-1,i));const x=X(i);cx.setAttribute('x1',x);cx.setAttribute('x2',x);cx.setAttribute('visibility','visible');const v=series[0].v[i];cd.setAttribute('cx',x);cd.setAttribute('cy',Y(v));cd.setAttribute('visibility','visible');tip.innerHTML=tipf(i);tip.style.display='block';const tx=x*r.width/W;tip.style.left=Math.min(tx+12,r.width-tip.offsetWidth-4)+'px';tip.style.top='8px'}};
 const out=()=>{{tip.style.display='none';cx.setAttribute('visibility','hidden');cd.setAttribute('visibility','hidden')}};
 el.querySelector('#hit').addEventListener('pointermove',mv);el.querySelector('#hit').addEventListener('pointerleave',out);
}}
function desenhar(){{
 const h=document.getElementById('hist');if(HIST.length)chart(h,HIST.map(d=>d[0]),[{{v:HIST.map(d=>d[1])}}],[],i=>HIST[i][0],i=>`<b>${{HIST[i][0]}}</b><br>Capital ${{fmt(HIST[i][1])}}`);
 MC.forEach((m,k)=>{{const el=document.getElementById('mc'+k);const B=m.bandas;chart(el,B.map(b=>b[0]),[{{v:B.map(b=>b[3])}}],[{{lo:B.map(b=>b[1]),hi:B.map(b=>b[5]),c:css('--band-a')}},{{lo:B.map(b=>b[2]),hi:B.map(b=>b[4]),c:css('--band-b')}}],i=>'pregão '+B[i][0],i=>`<b>Pregão ${{B[i][0]}}</b><br>95%: ${{fmt(B[i][5])}}<br>75%: ${{fmt(B[i][4])}}<br><b>Mediana: ${{fmt(B[i][3])}}</b><br>25%: ${{fmt(B[i][2])}}<br>5%: ${{fmt(B[i][1])}}`)}});
}}
desenhar();let rt;addEventListener('resize',()=>{{clearTimeout(rt);rt=setTimeout(desenhar,150)}});
matchMedia('(prefers-color-scheme: dark)').addEventListener('change',desenhar);
</script></body></html>"##,
        gerado = chrono::Local::now().format("%d/%m/%Y %H:%M"),
        fonte = fonte_dados,
        decisor = cfg.estrategia.decisor,
        cap = brl(c.capital_inicial),
        risco = pctf(c.risco_por_trade_pct),
        lim = lim,
        maxc = c.max_contratos,
        marg = brl(c.margem_por_contrato_brl),
        custo = brl(c.custo_por_contrato_brl),
        slip = c.slippage_pts,
        sa = cfg.estrategia.stop_atr_mult,
        smin = cfg.estrategia.stop_min_pts,
        smax = cfg.estrategia.stop_max_pts,
        rr = cfg.estrategia.alvo_rr,
        capf = brl(s.capital_final),
        ret = pctf(s.retorno_pct),
        cagr = pctf(s.cagr_pct),
        dd = pctf(s.max_dd_pct),
        ntr = s.trades,
        tpd = s.trades_por_dia,
        acerto = pctf(s.acerto_pct),
        pf = if s.profit_factor.is_finite() { s.profit_factor } else { 99.0 },
        exp = brl(s.expectativa_brl),
        expr = s.expectativa_r,
        dlim = s.dias_limite,
        preg = s.pregoes,
        sharpe = s.sharpe_anual,
        rod = cfg.simulacao.monte_carlo_rodadas,
        curva = serde_json::to_string(&curva).unwrap(),
        mc_json = serde_json::to_string(&mc_json).unwrap(),
        cap0 = c.capital_inicial,
        bloco_custo = bloco_custo,
    )
}
