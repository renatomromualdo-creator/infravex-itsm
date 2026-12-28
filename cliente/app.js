/* Área do cliente Infravex: consulta, abertura de chamados e conversa com a Infravex. Quem decide o que aparece e o que é aceito é o servidor. */
'use strict';
(() => {
const API_URL = 'https://script.google.com/macros/s/AKfycbyHf9XI8n27J9DZlzi9OZSdT__EeJr-mDB-UoPGzK46uGZdrenduff588SxYuRpQ9PWOA/exec';
const CH = 'infravex-cliente-sessao';
const raiz = document.getElementById('app');
if (window.top !== window.self) { raiz.textContent = 'Abra a área do cliente diretamente no navegador.'; return; }

const $ = s => raiz.querySelector(s), $$ = s => [...raiz.querySelectorAll(s)];
const h = v => String(v ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const p2 = n => String(n).padStart(2, '0');
const LOGO = '<img src="logo.webp" alt="Infravex Tecnologia">';

/* ---------- sessão e servidor ---------- */
const sessao = () => { try { return sessionStorage.getItem(CH) || localStorage.getItem(CH) || ''; } catch (e) { return ''; } };
const sairLocal = () => { try { sessionStorage.removeItem(CH); localStorage.removeItem(CH); } catch (e) {} };
const enviar = corpo => fetch(API_URL, { method: 'POST', headers: { 'Content-Type': 'text/plain;charset=utf-8' }, body: JSON.stringify(corpo) }).then(r => r.json());
async function pedir(fn, ...args) {
  const r = await enviar({ sess: sessao(), fn, args });
  if (r.erro === 'sessao' || r.erro === 'permissao') {
    sairLocal(); D = null;
    telaLogin(r.erro === 'sessao' ? 'Sua sessão terminou. Entre de novo.' : 'Este usuário não tem acesso à área do cliente.');
    throw new Error('sessao');
  }
  if (r.erro) throw new Error(r.erro);
  return r.r;
}
const aparelho = () => { const u = navigator.userAgent;
  return (/Android/.test(u) ? 'Android' : /iPhone|iPad/.test(u) ? 'iPhone/iPad' : /Windows/.test(u) ? 'Windows' : /Mac/.test(u) ? 'Mac' : 'Navegador') + ' • área do cliente'; };

/* ---------- entrada ---------- */
function telaLogin(msg, usuario) {
  raiz.innerHTML = `<div class="entrada"><form novalidate>${LOGO}<h1>Área do cliente</h1><p>Acompanhe a saúde da sua loja e os seus chamados.</p>
    <label>Usuário<input type="text" id="u" name="username" autocomplete="username" autocapitalize="none" spellcheck="false" maxlength="40"></label>
    <label>Senha<input type="password" id="s" name="password" autocomplete="current-password" maxlength="200"></label>
    <label class="marca"><input type="checkbox" id="pub"> Computador compartilhado (sai ao fechar a aba)</label>
    <p class="aviso" role="alert"></p><button class="botao" type="submit">Entrar</button>
    <p class="pe">Esqueceu a senha? Peça um novo link de acesso à Infravex.</p></form></div>`;
  const av = $('.aviso'), b = $('.botao');
  av.textContent = msg || ''; if (usuario) { $('#u').value = usuario; $('#s').focus(); } else $('#u').focus();
  $('form').onsubmit = async ev => {
    ev.preventDefault();
    const u = $('#u').value.trim(), s = $('#s').value, pub = $('#pub').checked;
    if (!u || !s) { av.textContent = 'Preencha usuário e senha.'; return; }
    b.disabled = true; b.textContent = 'Entrando…'; av.textContent = '';
    try {
      const r = await enviar({ fn: 'login', u, s, ap: aparelho(), pub });
      if (r.ok && r.r.papel === 'cliente') {
        sairLocal(); try { (pub ? sessionStorage : localStorage).setItem(CH, r.r.token); } catch (e) {}
        abrir(); return;
      }
      if (r.ok) { if (r.r.token) enviar({ sess: r.r.token, fn: 'sair', args: [] }).catch(() => {}); av.textContent = 'Este usuário não é de cliente. Use o app da Infravex.'; }
      else av.textContent = r.erro === 'bloqueado' ? 'Muitas tentativas com erro. Aguarde 15 minutos.' : r.erro === 'login' ? 'Usuário ou senha incorretos.' : 'Não foi possível entrar agora. Tente de novo em instantes.';
    } catch (e) { av.textContent = 'Sem conexão. Verifique a internet e tente de novo.'; }
    if (b.isConnected) { b.disabled = false; b.textContent = 'Entrar'; $('#s').value = ''; }
  };
}
async function telaConvite(t) {
  raiz.innerHTML = `<div class="entrada"><div class="cx">${LOGO}<p>Conferindo o link…</p></div></div>`;
  let r; try { r = await enviar({ fn: 'conviteInfo', t }); } catch (e) { r = { erro: 'rede' }; }
  if (!r.ok) {
    raiz.innerHTML = `<div class="entrada"><div class="cx">${LOGO}<h1>${r.erro === 'rede' ? 'Sem conexão' : 'Link inválido ou vencido'}</h1><p>${r.erro === 'rede' ? 'Verifique a internet e abra o link de novo.' : 'Ele vale por 1 hora e só pode ser usado uma vez. Peça um novo à Infravex.'}</p><button class="botao" type="button">Já tenho senha</button></div></div>`;
    $('.botao').onclick = () => telaLogin(); return;
  }
  const u = r.r.u;
  raiz.innerHTML = `<div class="entrada"><form novalidate>${LOGO}<h1>Crie a sua senha</h1><p>Olá, ${h(r.r.nome)}. O seu usuário é <b>${h(u)}</b>.</p>
    <input class="esc" type="text" name="username" autocomplete="username" value="${h(u)}" readonly tabindex="-1" aria-hidden="true">
    <label>Senha nova<input type="password" id="n1" autocomplete="new-password" maxlength="72"></label>
    <label>Repita a senha<input type="password" id="n2" autocomplete="new-password" maxlength="72"></label>
    <p class="pe">Use 10 ou mais caracteres, misturando 3 tipos: minúsculas, maiúsculas, números e símbolos. Também vale uma frase com 16 ou mais.</p>
    <p class="aviso" role="alert"></p><button class="botao" type="submit">Criar senha</button></form></div>`;
  const av = $('.aviso'), b = $('.botao'); $('#n1').focus();
  $('form').onsubmit = async ev => {
    ev.preventDefault();
    const s = $('#n1').value;
    if (s !== $('#n2').value) { av.textContent = 'As senhas não são iguais.'; return; }
    b.disabled = true; b.textContent = 'Salvando…'; av.textContent = '';
    try {
      const x = await enviar({ fn: 'definirSenha', t, s, ap: aparelho() });
      if (x.ok) { telaLogin('', u); $('.entrada p').textContent = 'Senha criada. Agora é só entrar.'; return; }
      av.textContent = x.erro === 'fraca' ? x.msg : x.erro === 'convite' ? 'Este link venceu ou já foi usado. Peça um novo à Infravex.' : 'Não foi possível salvar agora. Tente de novo.';
    } catch (e) { av.textContent = 'Sem conexão. Tente de novo.'; }
    b.disabled = false; b.textContent = 'Criar senha';
  };
}

/* ---------- dados ---------- */
let D = null, LOJA = '', ABA = 'resumo', PER = '24h', FILT = 'abertos', BUSCA = '', DELTA = 0, FALHA = '', CHEIO = 0, OCUP = false;
const agora = () => Date.now() + DELTA;
async function carregar() { const r = await pedir('portal'); D = r; DELTA = r.agora - Date.now(); CHEIO = Date.now(); FALHA = ''; if (LOJA && !D.lojas.some(l => l.id === LOJA)) LOJA = ''; if (!LOJA && D.lojas.length === 1) LOJA = D.lojas[0].id; }
async function abrir() {
  raiz.innerHTML = '<p class="espera">Carregando os dados da sua loja…</p>';
  try { await carregar(); desenhar(); }
  catch (e) {
    if (e.message === 'sessao') return;
    raiz.innerHTML = '<div class="espera"><p>Não foi possível carregar agora.</p><div class="filtros"><button type="button" id="dn">Tentar de novo</button></div></div>';
    $('#dn').onclick = abrir;
  }
}
async function atualizar() {
  if (!D || document.hidden || OCUP) return;
  OCUP = true;
  try {
    if (Date.now() - CHEIO > 5 * 60000) await carregar();
    else { const r = await pedir('portalAgora'); if (D) { DELTA = r.agora - Date.now(); D.lojas.forEach(l => { if (r.pulsos[l.id]) l.pulso = r.pulsos[l.id]; }); FALHA = ''; } }
  } catch (e) { if (e.message !== 'sessao') FALHA = 'Sem conexão com o servidor: mostrando a última leitura.'; }
  OCUP = false;
  // não redesenha enquanto a pessoa digita ou lê o gráfico
  if (D && $('main') && CONV) { atualizarConversa(); return; }
  if (D && $('main') && !$('.novo') && !(document.activeElement && document.activeElement.id === 'busca') && !$('.graf svg:hover')) desenhar();
}
setInterval(atualizar, 60000);
document.addEventListener('visibilitychange', () => { if (!document.hidden) atualizar(); });

/* ---------- textos ---------- */
const dur = m => m < 60 ? Math.round(m) + ' min' : Math.floor(m / 60) + ' h' + (Math.round(m % 60) ? ' ' + Math.round(m % 60) + ' min' : '');
const pct = v => (v >= 99.995 ? '100' : v.toFixed(v >= 99 ? 2 : 1)).replace('.', ',') + '%';
const dt = s => { const d = new Date(s); return isNaN(d) ? '' : `${p2(d.getDate())}/${p2(d.getMonth() + 1)}/${d.getFullYear()} ${p2(d.getHours())}:${p2(d.getMinutes())}`; };
const ha = m => m < 1.5 ? 'agora' : m < 2880 ? 'há ' + dur(m) : 'há ' + Math.round(m / 1440) + ' dias';
const comp = c => c.split('-').reverse().join('/');
const nomeLoja = l => l.cliente && l.cliente !== l.nome ? l.cliente + ' — ' + l.nome : l.nome;
const plural = (n, a, b) => n + ' ' + (n === 1 ? a : b);

/* ---------- estado da internet ---------- */
function leitura(l) { const a = l.leitura, p = l.pulso; return p && (!a || p.t >= a.t) ? { ...p, lim: 4 } : a ? { ...a, lim: 11 } : null; }
function estado(l) {
  if (!l.vigia) return { c: 'n', t: 'Sem monitoramento', s: 'Esta loja ainda não tem o monitoramento instalado.' };
  const x = leitura(l), m = (agora() - (x ? x.t : Date.parse(l.vigia.sinal))) / 6e4;
  if (m > (x ? x.lim : 11)) return l.vigia.desl ? { c: 'n', t: 'Desligado', s: `Fora do horário da loja ou computador desligado. Última leitura ${ha(m)}.`, x, m }
    : { c: 'bad', t: 'Sem comunicação', s: `Última leitura ${ha(m)}: pode ser queda de internet, falta de energia ou computador desligado.`, x, m };
  if (!x) return { c: 'ok', t: 'Online', s: '', m, vivo: false };
  if (!x.net) return { c: 'bad', t: 'Sem internet', s: '', x, m, vivo: true };
  const cai = (x.lk || []).filter(k => k[1] === 'off').map(k => (l.links.find(y => y.id === k[0]) || {}).nome).filter(Boolean);
  if (cai.length) return { c: 'warn', t: 'Link fora do ar', s: `${cai.join(' e ')} fora do ar. A loja segue com internet pelo outro link.`, x, m, vivo: true };
  if (x.perda >= 20) return { c: 'warn', t: 'Instável', s: 'A conexão está falhando neste momento.', x, m, vivo: true };
  return { c: 'ok', t: 'Online', s: '', x, m, vivo: true };
}
function equipamentos(l, e) {
  const lidos = new Map(((e.x && e.x.eq) || []).map(x => [x[0], x])), ord = { off: 0, nome: 1, ok: 2, sem: 3 };
  return l.equip.map(a => { const x = e.vivo ? lidos.get(a.id) : null; return { a, k: x ? x[1] : 'sem' }; })
    .sort((x, y) => ord[x.k] - ord[y.k] || x.a.nome.localeCompare(y.a.nome));
}
const EQ = { ok: ['ok', 'online'], off: ['bad', 'offline'], nome: ['warn', 'não localizado'], sem: ['n', 'sem leitura'] };

/* ---------- gráfico ---------- */
const PERS = { '1h': [60, 'na última hora'], '24h': [1440, 'nas últimas 24 h'], '7d': [10080, 'nos últimos 7 dias'] };
const COR = { ok: '#0aac23', warn: '#fbb315', bad: '#dc3c3d' };
function pontos(l, lk) {
  const fim = Math.floor(agora() / 6e4), ini = fim - PERS[PER][0];
  const base = ((lk ? l.hist.lks[lk] : l.hist.lk) || []).filter(x => x[0] + 5 > ini).map(x => ({ t: x[0], ms: x[1], max: x[2], perda: x[3], n: x[4], off: x[5], d: 5 }));
  const mem = l.pulso ? (lk ? (l.pulso.ml || {})[lk] : l.pulso.m) || [] : [];
  if (PER === '1h' && mem.length) {
    const m = mem.filter(x => x[0] >= ini).map(x => ({ t: x[0], ms: x[1], max: x[1], perda: Math.max(0, x[2]), n: 1, off: x[3] ? 0 : 1, d: 1 }));
    const t0 = m.length ? m[0].t : Infinity, tem = new Set(m.map(x => x.t - x.t % 5));
    return { ini, fim, pts: base.filter(x => x.t + 5 <= t0 || !tem.has(x.t)).concat(m).sort((a, b) => a.t - b.t) };
  }
  if (PER !== '7d') return { ini, fim, pts: base };
  const g = {};
  base.forEach(x => { const k = x.t - x.t % 30, o = g[k] = g[k] || { t: k, max: -1, perda: 0, n: 0, off: 0, d: 30, s: 0, c: 0 };
    if (x.ms >= 0) { const w = x.n - x.off || 1; o.s += x.ms * w; o.c += w; o.max = Math.max(o.max, x.max); }
    o.perda = (o.perda * o.n + x.perda * x.n) / ((o.n + x.n) || 1); o.n += x.n; o.off += x.off; });
  return { ini, fim, pts: Object.values(g).map(o => ({ ...o, ms: o.c ? Math.round(o.s / o.c) : -1, perda: Math.round(o.perda) })).sort((a, b) => a.t - b.t) };
}
const disponivel = pts => { let n = 0, o = 0; pts.forEach(x => { n += x.n; o += x.off; }); return n ? 100 * (1 - o / n) : null; };
const classe = x => x.off >= x.n ? 'bad' : x.off > 0 || x.perda >= 20 ? 'warn' : 'ok';
function grafico(el, l, lk) {
  const { ini, fim, pts } = pontos(l, lk), W = Math.max(240, el.clientWidth), H = 140, L = 34, R = 6, T = 8, pw = W - L - R, ph = H - T - 34;
  if (!pts.length) { el.innerHTML = '<p class="nota">Ainda sem medições neste período.</p>'; return; }
  const maior = Math.max(...pts.map(p => p.ms), 10), topo = [20, 40, 60, 100, 200, 400, 600, 1000, 2000, 4000, 10000].find(v => maior <= v) || maior;
  const x = t => L + pw * Math.min(1, Math.max(0, (t - ini) / (fim - ini))), y = v => T + ph * (1 - Math.min(1, v / topo)), xc = p => x(p.t + p.d / 2), f = n => n.toFixed(1);
  const segs = []; let s = null, ant = null;
  pts.forEach(p => { if (p.ms < 0) { s = null; ant = null; return; } if (!s || p.t - ant.t > (ant.d + p.d) * 1.3) { s = []; segs.push(s); } s.push(p); ant = p; });
  const linhas = segs.map(g => { if (g.length === 1) return `<circle cx="${f(xc(g[0]))}" cy="${f(y(g[0].ms))}" r="2" fill="#3987e5"/>`;
    const d = g.map((p, i) => (i ? 'L' : 'M') + f(xc(p)) + ' ' + f(y(p.ms))).join('');
    return `<path d="${d}L${f(xc(g[g.length - 1]))} ${T + ph}L${f(xc(g[0]))} ${T + ph}Z" fill="#3987e5" opacity=".14"/><path d="${d}" fill="none" stroke="#3987e5" stroke-width="2" stroke-linejoin="round" stroke-linecap="round"/>`; }).join('');
  const grade = [0, .5, 1].map(k => `<line x1="${L}" x2="${W - R}" y1="${f(y(topo * k))}" y2="${f(y(topo * k))}" stroke="#24304c"/><text x="${L - 6}" y="${f(y(topo * k) + 3.5)}" text-anchor="end">${Math.round(topo * k)}</text>`).join('');
  const nx = W < 380 ? 3 : 5; let eixo = '';
  for (let i = 0; i < nx; i++) { const t = ini + (fim - ini) * i / (nx - 1), d = new Date(t * 6e4);
    eixo += `<text x="${f(x(t))}" y="${H - 2}" text-anchor="${i === 0 ? 'start' : i === nx - 1 ? 'end' : 'middle'}">${i === nx - 1 ? 'agora' : PER === '7d' ? p2(d.getDate()) + '/' + p2(d.getMonth() + 1) : p2(d.getHours()) + ':' + p2(d.getMinutes())}</text>`; }
  const yf = T + ph + 7, faixa = `<rect x="${L}" y="${yf}" width="${pw}" height="8" rx="2" fill="#24304c"/>` + pts.map(p => { const a = x(p.t), b = x(p.t + p.d); return b - a > .05 ? `<rect x="${f(a)}" y="${yf}" width="${f(Math.max(classe(p) === 'ok' ? .5 : 2, b - a + .3))}" height="8" fill="${COR[classe(p)]}"/>` : ''; }).join('');
  el.innerHTML = `<svg width="${W}" height="${H}" role="img" aria-label="Tempo de resposta da internet ${PERS[PER][1]}">${grade}${linhas}${faixa}${eixo}<line class="mira" visibility="hidden" y1="${T}" y2="${T + ph + 15}" stroke="#8fa0c4"/></svg><div class="dica" hidden></div>`;
  const svg = el.firstChild, dica = el.lastChild, mira = svg.querySelector('.mira');
  svg.onpointermove = e => {
    const px = e.clientX - svg.getBoundingClientRect().left; let m = pts[0]; pts.forEach(p => { if (Math.abs(xc(p) - px) < Math.abs(xc(m) - px)) m = p; });
    const cx = xc(m); mira.setAttribute('x1', cx); mira.setAttribute('x2', cx); mira.setAttribute('visibility', 'visible');
    dica.innerHTML = `<b>${m.ms < 0 ? 'Fora do ar' : m.ms + ' ms'}</b>${m.off ? `<span>fora do ar: ${m.off} de ${m.n} min</span>` : ''}<span>${dt(m.t * 6e4)}</span>`;
    dica.hidden = false; dica.style.left = Math.min(W - dica.offsetWidth - 4, Math.max(0, cx + 12 > W - dica.offsetWidth ? cx - dica.offsetWidth - 12 : cx + 12)) + 'px';
  };
  svg.onpointerleave = () => { dica.hidden = true; mira.setAttribute('visibility', 'hidden'); };
}

/* ---------- telas ---------- */
function anel(s) { const c = { ok: '#16803c', warn: '#d07a00', bad: '#c62828' }[s.nivel], p = 2 * Math.PI * 26;
  return `<svg width="64" height="64" viewBox="0 0 64 64" role="img" aria-label="Saúde ${s.nota} de 100"><circle cx="32" cy="32" r="26" fill="none" stroke="#e8ecf4" stroke-width="7"/><circle cx="32" cy="32" r="26" fill="none" stroke="${c}" stroke-width="7" stroke-linecap="round" stroke-dasharray="${(p * s.nota / 100).toFixed(1)} ${p.toFixed(1)}" transform="rotate(-90 32 32)"/><text x="32" y="38" text-anchor="middle">${s.nota}</text></svg>`; }
const abertos = l => l.chamados.filter(t => t.status !== 'Resolvido');
const mesPct = m => m && m.m ? pct(Math.max(0, 100 * (1 - m.d / m.m))) : '—';
const SLA = { ok: ['ok', 'no prazo'], pausado: ['warn', 'prazo pausado'], estourado: ['bad', 'fora do prazo'] };
const stCls = s => s === 'Resolvido' ? 'ok' : s === 'Recebido' ? 'info' : /^Aguardando/.test(s) ? 'warn' : s === 'Em andamento' ? 'info' : 'n';

function visaoGeral() {
  return `<div class="cab"><div><h1>Suas lojas</h1><p class="sub">Toque em uma loja para ver os detalhes.</p></div></div><div class="lojas">${D.lojas.map(l => { const e = estado(l), n = abertos(l).length;
    return `<button type="button" class="loja" data-loja="${h(l.id)}"><span class="saude">${anel(l.saude)}<span><span class="nm">${h(nomeLoja(l))}</span><span class="t-${l.saude.nivel}">${h(l.saude.texto)}</span></span></span><span class="ln"><span class="tag g-${e.c}">Internet: ${h(e.t)}</span><span>${n ? plural(n, 'chamado em aberto', 'chamados em aberto') : 'nenhum chamado em aberto'}</span></span></button>`; }).join('')}</div>`;
}
function telaResumo(l, e) {
  const ab = abertos(l), eq = equipamentos(l, e), on = eq.filter(x => x.k === 'ok').length, off = eq.filter(x => x.k === 'off').length, q = l.quedas.slice(0, 5);
  return `<div class="cards">
    <div class="card larga saude">${anel(l.saude)}<div class="num"><span>Saúde da loja</span><b class="t-${l.saude.nivel}">${h(l.saude.texto)}</b></div></div>
    <div class="card num"><span>Internet agora</span><b class="t-${e.c}">${h(e.t)}</b><i>${l.vigia && e.m != null ? 'leitura ' + ha(e.m) : ''}</i></div>
    <div class="card num"><span>Internet disponível</span><b>${l.vigia ? mesPct(l.vigia.mes) : '—'}</b><i>em ${comp(D.comp)}</i></div>
    <div class="card num"><span>Chamados em aberto</span><b>${ab.length}</b><i>${ab.length ? (ab.filter(t => t.sla === 'estourado').length ? plural(ab.filter(t => t.sla === 'estourado').length, 'fora do prazo', 'fora do prazo') : 'todos no prazo') : 'tudo em dia'}</i></div></div>
   ${e.s ? `<p class="erro">${h(e.s)}</p>` : ''}
   ${l.chamados.filter(temNova).map(t => `<p class="certo"><button type="button" data-conv="${h(t.id)}">Nova resposta da Infravex no chamado ${t.num ? '#' + h(t.num) : h(t.titulo)}</button></p>`).join('')}
   <div class="abrir"><span>${l.visitas.proximas.length ? 'Próxima visita: <b>' + h(quandoV(l.visitas.proximas[0])) + '</b> (' + h(l.visitas.proximas[0].tipo.toLowerCase()) + ')' : ''}</span><button type="button" class="botao" data-novo>+ Abrir chamado</button></div>
   <div class="duas"><section class="card"><h2>O que está pesando na saúde</h2>${l.saude.motivos.length ? `<ul class="motivos">${l.saude.motivos.map(m => `<li>${h(m)}</li>`).join('')}</ul>` : '<p class="sub">Nada a observar neste mês.</p>'}</section>
   <section class="card"><h2>Equipamentos</h2>${eq.length ? (e.vivo ? `<p class="sub">${on} de ${eq.length} online${off ? `, ${off} offline` : ''}.</p>${off ? `<ul class="motivos">${eq.filter(x => x.k === 'off').map(x => `<li>${h(x.a.nome)}</li>`).join('')}</ul>` : ''}` : '<p class="sub">Sem leitura neste momento.</p>') : '<p class="sub">Nenhum equipamento monitorado.</p>'}</section>
   <section class="card"><h2>Chamados em aberto</h2>${ab.length ? `<ul class="mini">${ab.slice(0, 5).map(t => `<li><span>${t.num ? '#' + h(t.num) + ' ' : ''}${h(t.titulo)}</span><span>${h(t.status)}</span></li>`).join('')}</ul>` : '<p class="sub">Nenhum chamado em aberto.</p>'}</section>
   <section class="card"><h2>Últimas quedas de internet</h2>${q.length ? `<ul class="mini">${q.map(x => `<li><span>${dt(x.ini)}${x.link ? ' • ' + h(x.link) : ''}</span><span>${dur(x.min)}</span></li>`).join('')}</ul>` : `<p class="sub">${l.vigia ? 'Nenhuma queda registrada nos últimos 90 dias.' : 'Sem monitoramento nesta loja.'}</p>`}</section></div>`;
}
function telaMonitor(l, e) {
  if (!l.vigia) return `<div class="card vazio">${h(e.s)}</div>`;
  const eq = equipamentos(l, e), on = eq.filter(x => x.k === 'ok').length, d = disponivel(pontos(l).pts), x = e.vivo ? e.x : null;
  const lidos = new Map(((x && x.lk) || []).map(k => [k[0], k]));
  const cab = (nome, cls, txt, uso) => `<div class="tit"><b>${h(nome)}</b>${uso ? '<span class="uso">em uso</span>' : ''}<span class="pil p-${cls}">${h(txt)}</span></div>`;
  const meds = (ms, perda, disp, mes) => `<div class="meds">${ms >= 0 ? `<span><b>${ms} ms</b> resposta</span>` : ''}${perda >= 0 ? `<span><b>${perda}%</b> falhas</span>` : ''}<span><b>${disp == null ? '—' : pct(disp)}</b> disponível ${PERS[PER][1]}</span><span><b>${mesPct(mes)}</b> em ${comp(D.comp)}</span></div>`;
  return `<div class="mon"><div class="barra"><div class="seg" role="group" aria-label="Período">${Object.keys(PERS).map(p => `<button type="button" data-per="${p}" aria-pressed="${p === PER}">${p}</button>`).join('')}</div><span>Leitura ${e.m == null ? '—' : ha(e.m)}. Atualiza sozinho a cada minuto.</span></div>
   <section class="bloco">${cab('Internet da loja', e.c, e.t)}${e.s ? `<p class="nota">${h(e.s)}</p>` : ''}${meds(x && x.net ? x.ms : -1, x ? x.perda : -1, d, l.vigia.mes)}<div class="graf" data-g=""></div></section>
   ${l.links.map(k => { const r = lidos.get(k.id), s = !r || r[1] === 'rota' ? ['n', 'sem leitura'] : r[1] === 'off' ? ['bad', 'fora do ar'] : r[3] >= 20 ? ['warn', 'instável'] : ['ok', 'no ar'];
     return `<section class="bloco">${cab('Link ' + k.nome, s[0], s[1], r && r[1] === 'ok' && x.uso === k.id)}${meds(r && r[1] === 'ok' ? r[2] : -1, r && r[1] !== 'rota' ? r[3] : -1, disponivel(pontos(l, k.id).pts), k.mes)}<div class="graf" data-g="${h(k.id)}"></div></section>`; }).join('')}
   ${eq.length ? `<section class="bloco"><div class="tit"><b>Equipamentos</b><span>${e.vivo ? `${on} de ${eq.length} online` : 'sem leitura agora'}</span></div><div class="eqs">${eq.map(({ a, k }) => `<div class="eq e-${EQ[k][0]}" title="${h(a.nome)}"><b>${h(a.nome)}</b><span>${EQ[k][1]}</span></div>`).join('')}</div></section>` : ''}
   <div class="leg"><span class="c-ok">No ar</span><span class="c-warn">Instável ou queda parcial</span><span class="c-bad">Fora do ar</span><span>Sem medição</span></div></div>
   ${l.quedas.length ? `<section class="card quedas"><h2>Quedas dos últimos 90 dias</h2><ul class="mini">${l.quedas.map(q => `<li><span>${dt(q.ini)}${q.link ? ' • link ' + h(q.link) : q.op ? ' • falha da operadora' : ' • energia, roteador ou cabo'}</span><span>${dur(q.min)}</span></li>`).join('')}</ul></section>` : ''}`;
}
function listaChamados(l) {
  const b = BUSCA.toLowerCase();
  const v = l.chamados.filter(t => (FILT === 'todos' || (FILT === 'abertos') === (t.status !== 'Resolvido')) && (!b || (t.num + ' ' + t.titulo + ' ' + t.categoria).toLowerCase().includes(b)));
  if (!v.length) return `<div class="card vazio">${b ? 'Nenhum chamado encontrado.' : FILT === 'abertos' ? 'Nenhum chamado em aberto.' : 'Nenhum chamado neste filtro.'}</div>`;
  return v.map(t => `<article class="ch"><div class="l1"><b>${t.num ? '#' + h(t.num) + ' ' : ''}${h(t.titulo)}</b><span class="tag g-${stCls(t.status)}">${h(t.status)}</span><span class="tag g-${SLA[t.sla][0]}">${SLA[t.sla][1]}</span></div>
    <div class="l2">${h(t.natureza)} • ${h(t.categoria)} • prioridade ${h(t.prioridade.toLowerCase())} • ${t.tipo === 'Visita' ? 'visita na loja' : 'atendimento remoto'}</div>
    <div class="l2">Aberto em ${dt(t.abertura)}${t.resolucao ? ' • resolvido em ' + dt(t.resolucao) : ''}</div>
    ${t.descricao || t.solucao ? `<dl>${t.descricao ? `<dt>Descrição</dt><dd>${h(t.descricao)}</dd>` : ''}${t.solucao ? `<dt>Solução</dt><dd>${h(t.solucao)}</dd>` : ''}</dl>` : ''}
    ${t.pode || t.msgs.length ? `<div class="cvb"><button type="button" data-conv="${h(t.id)}">${t.msgs.length ? `Ver conversa (${t.msgs.length})` : 'Conversar com a Infravex'}</button>${temNova(t) ? '<span class="tag g-bad">nova resposta</span>' : ''}</div>` : ''}</article>`).join('');
}
const telaChamados = l => NOVO ? telaNovo(l) : chConv(l) ? telaConversa(l, chConv(l)) : `<div class="abrir"><button type="button" class="botao" data-novo>+ Abrir chamado</button></div>${ENVIADO ? '<p class="certo" role="status">Chamado enviado. A Infravex já foi avisada e o número aparece aqui em breve.' + (ENVIADO === true ? '' : ' Mas faltaram fotos: ' + h(ENVIADO) + ' Envie de novo pela conversa do chamado.') + '</p>' : ''}<div class="filtros">${[['abertos', 'Em aberto'], ['resolvidos', 'Resolvidos'], ['todos', 'Todos']].map(([k, t]) => `<button type="button" data-f="${k}" aria-pressed="${k === FILT}">${t}</button>`).join('')}<input id="busca" type="search" placeholder="Buscar por número ou assunto" aria-label="Buscar chamado" value="${h(BUSCA)}"></div><div id="lista">${listaChamados(l)}</div><p class="sub">Mostra os chamados em aberto e os dos últimos 12 meses.</p>`;

/* ---------- abrir chamado ---------- */
const CATS = ['Rede / Internet', 'Wi-Fi', 'Equipamentos', 'Impressoras', 'Sistema / PDV', 'Usuários / Acessos', 'Backup', 'Firewall / Segurança', 'Outros'];
let NOVO = null, ENVIADO = false; // rascunho fica na memória: não se perde se a sessão vencer
const novoRef = () => [...crypto.getRandomValues(new Uint8Array(16))].map(b => b.toString(16).padStart(2, '0')).join('');
function abrirNovo() { ABA = 'chamados'; ENVIADO = false; CONV = null; NOVO = NOVO || { ref: novoRef(), fotos: [], titulo: '', categoria: '', texto: '', contato: '', parada: false }; desenhar(); window.scrollTo(0, 0); const t = $('#n-tit'); if (t) t.focus(); }
function telaNovo(l) {
  const n = NOVO;
  return `<form class="card novo" novalidate><h2>Abrir chamado</h2><p class="sub">${h(nomeLoja(l))}</p>
    <label>Assunto<input type="text" id="n-tit" maxlength="100" value="${h(n.titulo)}" placeholder="Ex.: impressora da cozinha não imprime"></label>
    <label>Tipo de problema<select id="n-cat"><option value="">Escolha</option>${CATS.map(c => `<option ${c === n.categoria ? 'selected' : ''}>${h(c)}</option>`).join('')}</select></label>
    <label>O que está acontecendo?<textarea id="n-tex" maxlength="2000" rows="5" placeholder="Desde quando, em qual equipamento e se aparece alguma mensagem">${h(n.texto)}</textarea></label>
    <label>Com quem falar na loja (opcional)<input type="text" id="n-con" maxlength="80" value="${h(n.contato)}" placeholder="Nome e telefone"></label>
    <label class="marca"><input type="checkbox" id="n-par" ${n.parada ? 'checked' : ''}> <span><b>A loja está parada</b><br>Marque só se não dá para vender ou atender.</span></label>
    ${campoFotos()}
    <p class="sub">Não escreva senhas aqui.</p><p class="aviso" role="alert"></p>
    <div class="acoes"><button type="submit" class="botao">Enviar chamado</button><button type="button" id="n-can">Cancelar</button></div></form>`;
}
function ligarNovo(l) {
  const f = $('.novo'); if (!f) return;
  const av = $('.novo .aviso'), b = $('.novo .botao');
  ligarFotos(NOVO.fotos, av, 4);
  f.oninput = () => { if (!NOVO) return; NOVO.titulo = $('#n-tit').value; NOVO.categoria = $('#n-cat').value; NOVO.texto = $('#n-tex').value; NOVO.contato = $('#n-con').value; NOVO.parada = $('#n-par').checked; };
  $('#n-can').onclick = () => { if ((NOVO.titulo || NOVO.texto || NOVO.fotos.length) && !confirm('Descartar este chamado?')) return; NOVO = null; desenhar(); };
  f.onsubmit = async ev => {
    ev.preventDefault(); f.oninput();
    const n = NOVO;
    if (n.titulo.trim().length < 4) { av.textContent = 'Escreva o assunto do chamado.'; $('#n-tit').focus(); return; }
    if (!n.categoria) { av.textContent = 'Escolha o tipo de problema.'; $('#n-cat').focus(); return; }
    if (n.texto.trim().length < 5) { av.textContent = 'Conte o que está acontecendo.'; $('#n-tex').focus(); return; }
    b.disabled = true; b.textContent = 'Enviando…'; av.textContent = '';
    try {
      const ab = await pedir('abrirChamado', { ref: n.ref, loja: l.id, titulo: n.titulo, categoria: n.categoria, texto: n.texto, contato: n.contato, parada: n.parada });
      let falta = '';
      while (n.fotos.length) { b.textContent = 'Enviando fotos…';
        try { await pedir('enviarMensagem', { ref: n.fotos[0].ref, t: ab.id, texto: '', foto: n.fotos[0].b }); n.fotos.shift(); } catch (e) { if (e.message === 'sessao') return; falta = erroTxt(e, 'Não foi possível enviar todas as fotos.'); break; } }
      pedir('avisar').catch(() => {}); // alerta para a Infravex, sem fazer o cliente esperar
      NOVO = null; ENVIADO = falta || true; FILT = 'abertos'; BUSCA = '';
      try { await carregar(); } catch (e) { if (e.message === 'sessao') return; }
      desenhar(); window.scrollTo(0, 0); return;
    } catch (e) {
      if (e.message === 'sessao') return;
      av.textContent = /^msg:/.test(e.message) ? e.message.slice(4) : e.message === 'limite' ? 'Muitos pedidos seguidos. Aguarde um minuto e tente de novo.' : 'Não foi possível enviar agora. Tente de novo: o chamado não será duplicado.';
    }
    b.disabled = false; b.textContent = 'Enviar chamado';
  };
}

/* ---------- fotos ---------- */
// Reduz e grava como JPEG novo: fica leve e perde os dados escondidos do arquivo (local, aparelho). O servidor confere de novo.
async function fotoReduzir(f) {
  let im; try { im = await createImageBitmap(f, { imageOrientation: 'from-image' }); } catch (e) { throw new Error('msg:Não foi possível abrir esta imagem. Use uma foto JPG ou PNG.'); }
  try {
    for (const [lado, q] of [[1600, .8], [1400, .7], [1200, .6], [1000, .5], [800, .45]]) {
      const k = Math.min(1, lado / Math.max(im.width, im.height)), c = document.createElement('canvas'); c.width = Math.max(1, Math.round(im.width * k)); c.height = Math.max(1, Math.round(im.height * k));
      const x = c.getContext('2d'); x.fillStyle = '#fff'; x.fillRect(0, 0, c.width, c.height); x.drawImage(im, 0, 0, c.width, c.height);
      const b = c.toDataURL('image/jpeg', q).split(',')[1]; if (b && b.length <= 340000) return b;
    }
  } finally { im.close(); }
  throw new Error('msg:Esta foto é grande demais.');
}
const fotoUrl = b64 => URL.createObjectURL(new Blob([Uint8Array.from(atob(b64), c => c.charCodeAt(0))], { type: 'image/jpeg' }));
const FOTOS = new Map();
const erroTxt = (e, padrao) => /^msg:/.test(e.message) ? e.message.slice(4) : e.message === 'limite' ? 'Muitos pedidos seguidos. Aguarde um minuto e tente de novo.' : padrao;
/* escolher fotos: guarda em "lista" ({ ref, b, u }) */
const campoFotos = () => `<div class="fotos"></div><label class="anexar">Adicionar foto<input type="file" class="arqs" accept="image/jpeg,image/png,image/webp" multiple></label>`;
function ligarFotos(lista, av, max) {
  const cx = $('.fotos'), inp = $('.arqs');
  const pinta = () => { cx.innerHTML = lista.map((f, i) => `<span><img alt="Foto ${i + 1}" src="${f.u}"><button type="button" data-r="${i}" aria-label="Remover foto ${i + 1}">✕</button></span>`).join('');
    cx.querySelectorAll('[data-r]').forEach(b => b.onclick = () => { URL.revokeObjectURL(lista[+b.dataset.r].u); lista.splice(+b.dataset.r, 1); pinta(); }); };
  inp.onchange = async () => { const fs = [...inp.files]; inp.value = '';
    for (const f of fs) { if (lista.length >= max) { av.textContent = `No máximo ${max} fotos por vez.`; break; }
      try { av.textContent = 'Preparando a foto…'; const b = await fotoReduzir(f); lista.push({ ref: novoRef(), b, u: fotoUrl(b) }); av.textContent = ''; if (cx.isConnected) pinta(); } catch (e) { av.textContent = erroTxt(e, 'Não foi possível usar esta foto.'); } } };
  pinta(); return pinta;
}
function fotoGrande(u) {
  const d = document.createElement('div'); d.className = 'grande'; d.innerHTML = '<img alt="Foto da conversa"><button type="button">Fechar</button>'; d.querySelector('img').src = u;
  const f = () => { d.remove(); document.removeEventListener('keydown', k); }, k = e => { if (e.key === 'Escape') f(); };
  d.onclick = f; document.addEventListener('keydown', k); document.body.appendChild(d); d.querySelector('button').focus();
}

/* ---------- conversa no chamado ---------- */
const CV = 'infravex-cliente-vistas';
let CONV = null; // { t, texto, ref, fotos }
const vistas = () => { try { return JSON.parse(localStorage.getItem(CV)) || {}; } catch (e) { return {}; } };
const ultima = t => t.msgs.filter(m => m.de === 'e').reduce((a, m) => m.em > a ? m.em : a, '');
const temNova = t => ultima(t) > (vistas()[t.id] || '');
function marcarVista(t) { const u = ultima(t); if (u && temNova(t)) { const v = vistas(); v[t.id] = u; try { localStorage.setItem(CV, JSON.stringify(Object.fromEntries(Object.entries(v).slice(-300)))); } catch (e) {} } }
const chConv = l => CONV && l.chamados.find(t => t.id === CONV.t);
function abrirConversa(id) { ABA = 'chamados'; NOVO = null; ENVIADO = false; CONV = { t: id, texto: '', ref: novoRef(), fotos: [] }; desenhar(); window.scrollTo(0, 0); }
const msgsHtml = t => t.msgs.length ? t.msgs.map(m => `<div class="msg ${m.de === 'c' ? 'eu' : ''}"><span class="q">${h(m.nome)} • ${dt(m.em)}</span>${m.texto ? `<span class="tx">${h(m.texto)}</span>` : ''}${m.foto ? `<button type="button" class="ft" data-foto="${h(m.id)}">Carregando a foto…</button>` : ''}</div>`).join('') : '<p class="sub">Nenhuma mensagem ainda. Escreva abaixo para falar com a Infravex sobre este chamado.</p>';
function telaConversa(l, t) {
  return `<section class="card conversa"><button type="button" id="cv-volta">‹ Voltar aos chamados</button><h2>${t.num ? '#' + h(t.num) + ' ' : ''}${h(t.titulo)}</h2><p class="sub"><span class="tag g-${stCls(t.status)}">${h(t.status)}</span> Aberto em ${dt(t.abertura)}</p>
    <div class="msgs" tabindex="0" aria-label="Mensagens">${msgsHtml(t)}</div>
    ${t.pode ? `<form novalidate><label>Sua mensagem<textarea id="cv-tx" maxlength="2000" rows="3">${h(CONV.texto)}</textarea></label>${campoFotos()}<p class="sub">Não escreva senhas aqui.</p><p class="aviso" role="alert"></p><div class="acoes"><button type="submit" class="botao">Enviar</button></div></form>` : '<p class="sub">Este chamado foi encerrado. Se precisar, abra um novo chamado.</p>'}</section>`;
}
function verFotos(t) {
  $$('.msgs [data-foto]').forEach(b => { const id = b.dataset.foto;
    const mostra = u => { b.innerHTML = '<img alt="Foto enviada">'; b.firstChild.onload = () => { const c = b.closest('.msgs'); if (c && !c.dataset.solto) c.scrollTop = c.scrollHeight; }; b.firstChild.src = u; b.onclick = () => fotoGrande(u); };
    const falha = () => { b.textContent = 'Ver foto'; b.onclick = busca; };
    const busca = () => { b.textContent = 'Carregando a foto…'; b.onclick = null; if (!FOTOS.has(id)) FOTOS.set(id, pedir('fotoMensagem', { t: t.id, m: id }).then(fotoUrl)); FOTOS.get(id).then(mostra).catch(() => { FOTOS.delete(id); falha(); }); };
    if (FOTOS.has(id) || [...$$('.msgs [data-foto]')].slice(-8).includes(b)) busca(); else falha(); });
}
function pintarMsgs(t) { const m = $('.msgs'); if (!m) return; delete m.dataset.solto; m.innerHTML = msgsHtml(t); m.scrollTop = m.scrollHeight; verFotos(t); marcarVista(t); }
async function atualizarConversa() {
  const l = D && D.lojas.find(x => x.id === LOJA), t = l && chConv(l); if (!t) return;
  try { const r = await pedir('mensagens', { t: t.id }); if (!CONV || CONV.t !== t.id) return; const mudou = r.msgs.map(m => m.id).join() !== t.msgs.map(m => m.id).join(); t.msgs = r.msgs; if (t.pode !== r.pode) { t.pode = r.pode; desenhar(); } else if (mudou) pintarMsgs(t); } catch (e) {}
}
function ligarConversa(l) {
  const t = chConv(l); if (!t || !$('.conversa')) return;
  $('#cv-volta').onclick = () => { if (CONV && (CONV.texto.trim() || CONV.fotos.length) && !confirm('Descartar a mensagem que você não enviou?')) return; CONV = null; desenhar(); };
  const m = $('.msgs'); m.onwheel = m.ontouchmove = () => { m.dataset.solto = 1; }; m.scrollTop = m.scrollHeight; verFotos(t); marcarVista(t);
  const f = $('.conversa form'); if (!f) return;
  const av = $('.conversa .aviso'), b = $('.conversa .botao'), pinta = ligarFotos(CONV.fotos, av, 4), c = CONV;
  $('#cv-tx').oninput = () => { c.texto = $('#cv-tx').value; };
  f.onsubmit = async ev => {
    ev.preventDefault();
    if (!c.texto.trim() && !c.fotos.length) { av.textContent = 'Escreva uma mensagem ou escolha uma foto.'; return; }
    b.disabled = true; b.textContent = 'Enviando…'; av.textContent = '';
    try {
      // a primeira foto leva o texto; cada envio tem um código próprio, então tentar de novo não duplica
      do {
        const ft = c.fotos[0], r = await pedir('enviarMensagem', { ref: ft ? ft.ref : c.ref, t: t.id, texto: c.texto, ...(ft ? { foto: ft.b } : {}) });
        t.msgs = r.msgs; c.texto = ''; c.ref = novoRef();
        if (ft) { FOTOS.set(r.id, Promise.resolve(ft.u)); c.fotos.shift(); }
        if (CONV === c && f.isConnected) { $('#cv-tx').value = ''; pinta(); pintarMsgs(t); }
      } while (c.fotos.length);
      pedir('avisar').catch(() => {}); // alerta para a Infravex, sem fazer o cliente esperar
    } catch (e) { if (e.message === 'sessao') return; av.textContent = erroTxt(e, 'Não foi possível enviar agora. Tente de novo: a mensagem não será duplicada.'); }
    b.disabled = false; b.textContent = 'Enviar';
  };
}

/* ---------- visitas ---------- */
const diaV = s => { const d = new Date(s + 'T12:00'); return ['dom', 'seg', 'ter', 'qua', 'qui', 'sex', 'sáb'][d.getDay()] + ', ' + p2(d.getDate()) + '/' + p2(d.getMonth() + 1) + '/' + d.getFullYear(); };
const quandoV = v => diaV(v.data) + (v.hora ? ' às ' + v.hora : '');
function telaVisitas(l) {
  const p = l.visitas.proximas, f = l.visitas.feitas;
  return `<div class="duas"><section class="card"><h2>Próximas visitas</h2>${p.length ? `<ul class="mini">${p.map(v => `<li><span><b>${h(quandoV(v))}</b></span><span>${h(v.tipo)}</span></li>`).join('')}</ul>` : '<p class="sub">Nenhuma visita agendada no momento.</p>'}</section>
    <section class="card"><h2>Visitas realizadas</h2>${f.length ? `<ul class="mini">${f.map(v => `<li><span><b>${v.data ? h(diaV(v.data)) : 'Mês de ' + h(comp(v.comp))}</b>${v.itens.map(i => `<br>${h(i)}`).join('')}</span><span>${h(v.tipo)}</span></li>`).join('')}</ul>` : '<p class="sub">Nenhuma visita registrada nos últimos 12 meses.</p>'}</section></div>`;
}

const ligarLista = () => $$('[data-conv]').forEach(b => b.onclick = () => abrirConversa(b.dataset.conv));
function desenhar() {  const y = window.scrollY, l = D.lojas.find(x => x.id === LOJA), varias = D.lojas.length > 1;
  const tel = String(D.contato.telefone || '').replace(/\D/g, ''), em = D.contato.email;
  let corpo;
  if (!D.lojas.length) corpo = '<div class="card vazio">Nenhuma loja liberada para este usuário. Fale com a Infravex.</div>';
  else if (!l) corpo = visaoGeral();
  else {
    const e = estado(l);
    corpo = `<div class="cab"><div><h1>${h(nomeLoja(l))}</h1><p class="sub">Infraestrutura acompanhada pela Infravex</p></div>${varias ? `<select id="sel" aria-label="Loja"><option value="">Todas as lojas</option>${D.lojas.map(x => `<option value="${h(x.id)}" ${x.id === LOJA ? 'selected' : ''}>${h(nomeLoja(x))}</option>`).join('')}</select>` : ''}</div>
     <div class="abas" role="tablist">${[['resumo', 'Resumo'], ['monitor', 'Monitoramento'], ['chamados', 'Chamados'], ['visitas', 'Visitas']].map(([k, t]) => `<button type="button" role="tab" data-aba="${k}" aria-selected="${k === ABA}">${t}</button>`).join('')}</div>
     ${ABA === 'monitor' ? telaMonitor(l, e) : ABA === 'chamados' ? telaChamados(l) : ABA === 'visitas' ? telaVisitas(l) : telaResumo(l, e)}`;
  }
  raiz.innerHTML = `<header class="topo"><div class="dentro">${LOGO}<span class="quem">${h(D.nome)}</span><button type="button" id="sair">Sair</button></div></header>
   <main>${FALHA ? `<p class="erro" role="status">${h(FALHA)}</p>` : ''}${corpo}</main>
   <footer>${tel || em ? 'Precisa de ajuda? ' : ''}${tel.length >= 10 ? `<a href="https://wa.me/55${tel}" target="_blank" rel="noopener noreferrer">Fale com a Infravex no WhatsApp</a>` : ''}${tel.length >= 10 && em ? ' ou ' : ''}${em ? `<a href="mailto:${h(em)}">${h(em)}</a>` : ''}</footer>`;
  $('#sair').onclick = () => { enviar({ sess: sessao(), fn: 'sair', args: [] }).catch(() => {}); sairLocal(); D = null; LOJA = ''; ABA = 'resumo'; NOVO = null; CONV = null; ENVIADO = false; FOTOS.forEach(p => p.then(u => URL.revokeObjectURL(u)).catch(() => {})); FOTOS.clear(); telaLogin(); };
  $$('[data-loja]').forEach(b => b.onclick = () => { LOJA = b.dataset.loja; ABA = 'resumo'; desenhar(); window.scrollTo(0, 0); });
  if ($('#sel')) $('#sel').onchange = e => { CONV = null; LOJA = e.target.value; desenhar(); window.scrollTo(0, 0); };
  $$('[data-aba]').forEach(b => b.onclick = () => { if (CONV && (CONV.texto.trim() || CONV.fotos.length) && !confirm('Descartar a mensagem que você não enviou?')) return; CONV = null; ABA = b.dataset.aba; ENVIADO = false; desenhar(); });
  $$('[data-novo]').forEach(b => b.onclick = abrirNovo);
  if (l) { ligarNovo(l); ligarConversa(l); }
  $$('[data-per]').forEach(b => b.onclick = () => { PER = b.dataset.per; desenhar(); });
  $$('[data-f]').forEach(b => b.onclick = () => { FILT = b.dataset.f; desenhar(); });
  if ($('#busca')) $('#busca').oninput = e => { BUSCA = e.target.value; $('#lista').innerHTML = listaChamados(l); ligarLista(); };
  ligarLista();
  $$('.graf').forEach(g => grafico(g, l, g.dataset.g));
  window.scrollTo(0, y);
}
let rz = 0;
window.addEventListener('resize', () => { clearTimeout(rz); rz = setTimeout(() => { const l = D && D.lojas.find(x => x.id === LOJA); if (l) $$('.graf').forEach(g => grafico(g, l, g.dataset.g)); }, 150); });

/* ---------- início ---------- */
function iniciar() {
  const c = /^#convite=([0-9a-f]{64})$/.exec(location.hash);
  // tira o código do endereço e do histórico antes de qualquer outra coisa
  if (location.hash) history.replaceState(null, '', location.pathname);
  if (c) { sairLocal(); telaConvite(c[1]); }
  else if (sessao()) abrir();
  else telaLogin();
}
window.addEventListener('hashchange', () => { if (/^#convite=/.test(location.hash)) iniciar(); });
iniciar();
})();
