"use strict";
// Editor de pintura de uniformes (molde de frente e costas + prévia nos quadros do jogo).
// Usado em cada uniforme do editor de times (times.js).
// O molde (20x29 px por vista, tamanho real do jogo, com as mangas abertas na horizontal)
// vem do servidor junto com todos os quadros de animação; cada pixel de uniforme de um
// quadro aponta para um pixel do molde (vista, x, y) e para o tom (escuro/médio/claro) que
// o jogo usaria ali. A prévia gira o jogador nas 8 direções com a corrida do próprio jogo.
//
// Uso: o anfitrião põe <div data-kp="tools|canvases|colors|bar|hero"></div> onde quiser
// dentro de `root` e chama KitPaint.create(root, opts). Cada parte é opcional, menos
// tools e canvases. opts:
//   skin(v)      16 cores (#rrggbb ou null) da CLUT da variação v (0/1) de pele
//   skinLabels   nomes das duas variações no seletor (padrão: clara/escura)
//   active()     a instância está visível (anima a prévia e recebe os atalhos)
//   onChange()   chamado a cada mudança da pintura ou das cores
//   zoom         zoom inicial do molde (padrão 16)
//   head(v)      16 cores da paleta da cabeça (acabamento e número da camisa) na variação v
//   trim()       tile-base do acabamento do time (0 = sem acabamento)
const KitPaint = (() => {
  const CW = 60, CH = 68, AX = 29, AY = 51;           // célula da prévia e âncora do quadro
  const GROUPS = [["camisa", "Camisa", [0, 1, 2]], ["calcao", "Calção", [3, 4, 5]], ["meiao", "Meião", [6, null, 7]]];
  const SLOTS = [["camisa", [0, 1, 2]], ["calcao", [3, 4, 5]], ["meiao", [6, 7, 7]]];
  const TONES = ["escuro", "médio", "claro"];

  const hex2rgb = (h) => [parseInt(h.slice(1, 3), 16), parseInt(h.slice(3, 5), 16), parseInt(h.slice(5, 7), 16)];
  const rgb2hex = (r, g, b) => "#" + [r, g, b].map((v) => Math.max(0, Math.min(255, Math.round(v))).toString(16).padStart(2, "0")).join("");
  const to15 = (h) => { const [r, g, b] = hex2rgb(h); const q = (v) => (v >> 3) << 3 | (v >> 5); return rgb2hex(q(r), q(g), q(b)); };
  const scale = (h, f) => { const [r, g, b] = hex2rgb(h); return to15(rgb2hex(r * f, g * f, b * f)); };
  const b64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
  const partOf = (m) => (m === 1 ? "camisa" : m === 2 ? "calcao" : m >= 3 ? "meiao" : null);
  const codesOf = (g) => (g === "camisa" ? [1] : g === "calcao" ? [2] : [3, 4]);

  // ------------------------------------------------------------ dados (uma vez só)
  let data = null, loading = null;
  function load() {
    if (data) return Promise.resolve(data);
    return loading ||= api("GET", "/api/kits/sprites").then((s) => {
      const frames = s.frames.map((f) => {
        const kit = b64(f.kit), n = kit.length / 5, km = new Array(n);
        for (let i = 0; i < n; i++) {
          const o = i * 5;
          km[i] = [kit[o] | kit[o + 1] << 8, kit[o + 2] >> 4, kit[o + 2] & 15, kit[o + 3], kit[o + 4]];
        }
        return { x: f.x, y: f.y, w: f.w, h: f.h, view: f.view, idx: b64(f.idx), km, dyn: f.dyn || [] };
      });
      const bits = (v) => (v || []).map((rows) => rows.map((row) => [...row].map(Number)));
      data = { tpl: s.template, anims: s.anims, turn: s.turn || [], frames,
               mask: s.template.mask.map((row) => [...row].map(Number)),
               reach: bits(s.template.reach), trim: bits(s.template.trim),
               dyn: s.dyn ? { tab: s.dyn.trim_tab, number: s.dyn.number, num: b64(s.dyn.num),
                              trim: Object.fromEntries(Object.entries(s.dyn.trim).map(([k, v]) => [k, b64(v)])) } : null };
      return data;
    }).finally(() => { loading = null; });
  }

  // ------------------------------------------------------------ marcação
  const MARKUP = {
    tools: (o) => `
      <div class="row kit-tools">
        <span class="seg" data-k="tools">
          <button data-tool="lapis" class="on" title="Lápis (L)">Lápis</button>
          <button data-tool="balde" title="Balde: pinta a área da mesma cor (B). Shift: a peça inteira">Balde</button>
          <button data-tool="pipeta" title="Conta-gotas (I)">Conta-gotas</button>
        </span>
        <input type="color" data-k="color" value="#d02020" title="Cor do pincel">
        <span data-k="recent" class="kit-recent"></span>
      </div>
      <div class="row kit-tools">
        <label class="inline"><input type="checkbox" data-k="mirror" checked> Espelhar</label>
        <button type="button" data-k="undo" title="Ctrl+Z">Desfazer</button>
        <button type="button" data-k="redo" title="Ctrl+Y">Refazer</button>
        <button type="button" data-k="copy" title="Copia a frente para as costas">Frente → costas</button>
        <label class="inline">Zoom <select data-k="tzoom">${[8, 10, 12, 16, 20].map((z) =>
          `<option${z === (o.zoom || 16) ? " selected" : ""}>${z}</option>`).join("")}</select></label>
      </div>`,
    canvases: () => `
      <div class="kit-canvases">
        <figure><canvas data-k="tpl0"></canvas><figcaption>Frente</figcaption></figure>
        <figure><canvas data-k="tpl1"></canvas><figcaption>Costas</figcaption></figure>
      </div>`,
    colors: () => `
      <div data-k="colors" class="kit-colors"></div>
      <label class="inline"><input type="checkbox" data-k="auto" checked> Atualizar a partir da pintura</label>`,
    bar: (o) => `
      <div class="row kit-tools">
        <span class="seg" data-k="mode">
          <button type="button" data-mode="estampa" class="on" title="A pintura completa: é o que aparece no OpenGL com as texturas HD">Estampa</button>
          <button type="button" data-mode="jogo" title="Só as 8 cores: é o que aparece nos renderizadores sem texturas HD">Cores do jogo</button>
        </span>
        <label class="inline">${o.skinTitle || "Pele"} <select data-k="skin">${(o.skinLabels || ["clara", "escura"]).map((l, i) =>
          `<option value="${i}">${l}</option>`).join("")}</select></label>
      </div>`,
    hero: () => `
      <div class="kit-hero">
        <figure>
          <canvas data-k="spin" width="${CW}" height="${CH}" title="Arraste para os lados para girar"></canvas>
          <figcaption data-k="dir">De frente</figcaption>
          <div class="row kit-spin">
            <button type="button" data-k="left" title="Girar para a esquerda">◀</button>
            <button type="button" data-k="play" title="Pausar ou continuar o giro">Pausar</button>
            <button type="button" data-k="right" title="Girar para a direita">▶</button>
          </div>
        </figure>
        <p class="muted small" data-k="info"></p>
      </div>`,
  };

  const all = new Set();
  let focus = null, heroTick = 0;
  setInterval(() => { heroTick++; for (const p of all) if (p.active()) p.drawHero(true); }, 160);
  document.addEventListener("keydown", (e) => {
    const p = focus;
    if (!p || !p.active() || /INPUT|SELECT|TEXTAREA/.test(e.target.tagName)) return;
    if (e.ctrlKey && e.key.toLowerCase() === "z") { e.preventDefault(); p.undo(); }
    else if (e.ctrlKey && e.key.toLowerCase() === "y") { e.preventDefault(); p.redo(); }
    else if (!e.ctrlKey && !e.altKey && "lbi".includes(e.key.toLowerCase())) p.setTool({ l: "lapis", b: "balde", i: "pipeta" }[e.key.toLowerCase()]);
  });

  // ------------------------------------------------------------ instância
  function create(root, opts = {}) {
    for (const el of root.querySelectorAll("[data-kp]")) el.innerHTML = MARKUP[el.dataset.kp](opts);
    const q = (k) => root.querySelector(`[data-k="${k}"]`);
    const S = {
      D: [null, null], colors: Array(8).fill("#808080"), base: {},
      tool: "lapis", mode: "estampa", undo: [], redo: [], recent: [],
    };
    const self = {
      active: opts.active || (() => root.offsetParent !== null),
    };
    const tpl = () => data.tpl, mask = () => data.mask;

    function blank() { return mask().map((row) => row.map((m) => (m ? "#808080" : null))); }
    function fillPart(D, codes, color, rows) {
      for (let y = 0; y < tpl().h; y++) for (let x = 0; x < tpl().w; x++)
        if (codes.includes(mask()[y][x]) && (!rows || rows.includes(y))) D[y][x] = color;
    }
    const ring = () => [tpl().parts.meiao_e[1], tpl().parts.meiao_e[1] + 1];   // faixa do meião = tons da camisa
    function plainDesign(colors) {
      return [0, 1].map(() => {
        const D = blank();
        fillPart(D, [1], colors[2]); fillPart(D, [2], colors[5]); fillPart(D, [3, 4], colors[7]);
        fillPart(D, [3, 4], colors[2], ring());
        return D;
      }).map((D, v) => { forTrim(v, (x, y) => { D[y][x] = colors[5]; }); return D; });
    }
    // gola e punhos: pixels da camisa que o jogo desenha com os tons do calção
    function forTrim(v, fn) {
      const T = data.trim[v]; if (!T) return;
      for (let y = 0; y < tpl().h; y++) for (let x = 0; x < tpl().w; x++) if (T[y][x]) fn(x, y);
    }
    const isTrim = (v, x, y) => !!data.trim[v]?.[y]?.[x];
    function dominant(group) {
      const codes = codesOf(group), rg = group === "meiao" ? ring() : [];
      const n = {};
      S.D.forEach((D, v) => { for (let y = 0; y < tpl().h; y++) for (let x = 0; x < tpl().w; x++)
        if (codes.includes(mask()[y][x]) && !rg.includes(y) && !(group === "camisa" && isTrim(v, x, y)))
          n[D[y][x]] = (n[D[y][x]] || 0) + 1; });
      return Object.entries(n).sort((a, b) => b[1] - a[1])[0]?.[0] || "#808080";
    }

    // ---- carregar / ler
    self.load = ({ colors, D }) => {
      S.colors = colors.map(to15);
      if (D) {
        S.D = D.map((v) => v.map((r) => [...r]));
        S.base = {}; for (const [g] of GROUPS) S.base[g] = dominant(g);
      } else {
        S.D = plainDesign(S.colors);
        S.base = { camisa: S.colors[2], calcao: S.colors[5], meiao: S.colors[7] };
      }
      S.undo = []; S.redo = [];
      renderColors(); drawTemplates(); self.render();
    };
    self.colors = () => [...S.colors];
    self.design = () => ({ frente: S.D[0].map((r) => [...r]), costas: S.D[1].map((r) => [...r]) });
    // Sem desenho próprio: a pintura é só cada peça na sua cor (o que as cores sozinhas já mostram).
    self.isPlain = () => JSON.stringify(S.D) === JSON.stringify(plainDesign(S.colors));

    // ---- molde
    function drawTemplates() {
      if (!data || !S.D[0]) return;
      const z = +q("tzoom").value, W = tpl().w, H = tpl().h, M = mask();
      for (const v of [0, 1]) {
        const cv = q("tpl" + v), g = cv.getContext("2d");
        cv.width = W * z; cv.height = H * z;
        for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
          const c = S.D[v][y][x];
          g.fillStyle = c || ((x + y) % 2 ? "#3a3f4b" : "#30343e"); g.fillRect(x * z, y * z, z, z);
          if (M[y][x] && data.reach[v]?.[y] && !data.reach[v][y][x]) {   // não aparece em nenhum quadro do jogo
            g.strokeStyle = "rgba(0,0,0,.45)"; g.lineWidth = 1; g.beginPath();
            g.moveTo(x * z, y * z + z); g.lineTo(x * z + z, y * z); g.stroke();
          }
        }
        g.strokeStyle = "rgba(0,0,0,.18)"; g.lineWidth = 1; g.beginPath();
        for (let x = 1; x < W; x++) { g.moveTo(x * z + .5, 0); g.lineTo(x * z + .5, H * z); }
        for (let y = 1; y < H; y++) { g.moveTo(0, y * z + .5); g.lineTo(W * z, y * z + .5); }
        g.stroke();
        // contorno de cada peça
        g.strokeStyle = "rgba(255,255,255,.75)"; g.lineWidth = 2; g.beginPath();
        const at = (xx, yy) => (yy >= 0 && yy < H && xx >= 0 && xx < W ? M[yy][xx] : 0);
        for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) {
          const m = M[y][x]; if (!m) continue;
          if (at(x, y - 1) !== m) { g.moveTo(x * z, y * z); g.lineTo(x * z + z, y * z); }
          if (at(x, y + 1) !== m) { g.moveTo(x * z, y * z + z); g.lineTo(x * z + z, y * z + z); }
          if (at(x - 1, y) !== m) { g.moveTo(x * z, y * z); g.lineTo(x * z, y * z + z); }
          if (at(x + 1, y) !== m) { g.moveTo(x * z + z, y * z); g.lineTo(x * z + z, y * z + z); }
        }
        g.stroke();
      }
    }

    function snapshot() {
      S.undo.push({ D: S.D.map((d) => d.map((r) => [...r])), colors: [...S.colors] });
      if (S.undo.length > 100) S.undo.shift();
      S.redo = [];
    }
    function restore(s) { S.D = s.D; S.colors = s.colors; renderColors(); drawTemplates(); self.render(); opts.onChange?.(); }
    self.undo = () => { const s = S.undo.pop(); if (s) { S.redo.push({ D: S.D, colors: S.colors }); restore(s); } };
    self.redo = () => { const s = S.redo.pop(); if (s) { S.undo.push({ D: S.D, colors: S.colors }); restore(s); } };
    self.setTool = (t) => { S.tool = t; q("tools").querySelectorAll("button").forEach((b) => b.classList.toggle("on", b.dataset.tool === t)); };
    q("undo").onclick = self.undo;
    q("redo").onclick = self.redo;
    q("copy").onclick = () => { snapshot(); S.D[1] = S.D[0].map((r) => [...r]); changed(); };

    function setPx(v, x, y, c) {
      const M = mask();
      if (!M[y] || !M[y][x]) return;
      S.D[v][y][x] = c;
      if (q("mirror").checked) { const mx = tpl().w - 1 - x; if (M[y][mx]) S.D[v][y][mx] = c; }
    }
    function flood(v, x, y, c, whole) {
      const M = mask(), code = M[y][x], from = S.D[v][y][x];
      if (!code) return;
      const sameGroup = (m) => (code >= 3 ? m >= 3 : m === code);
      if (whole) { fillPart(S.D[v], code >= 3 ? [3, 4] : [code], c); return; }
      if (from === c) return;
      const st = [[x, y]], seen = new Set();
      while (st.length) {
        const [px, py] = st.pop(), key = py * 64 + px;
        if (seen.has(key) || py < 0 || py >= tpl().h || px < 0 || px >= tpl().w) continue;
        seen.add(key);
        if (S.D[v][py][px] !== from || !sameGroup(M[py][px])) continue;
        setPx(v, px, py, c);
        st.push([px + 1, py], [px - 1, py], [px, py + 1], [px, py - 1]);
      }
    }
    function useColor(c) {
      q("color").value = c;
      S.recent = [c, ...S.recent.filter((x) => x !== c)].slice(0, 10);
      q("recent").innerHTML = S.recent.map((x) => `<button type="button" data-c="${x}" style="background:${x}" title="${x}"></button>`).join("");
    }
    q("recent").onclick = (e) => { const c = e.target.dataset?.c; if (c) q("color").value = c; };
    q("tools").onclick = (e) => { const t = e.target.dataset?.tool; if (t) self.setTool(t); };
    q("tzoom").onchange = drawTemplates;
    root.addEventListener("pointerdown", () => { focus = self; }, true);

    for (const v of [0, 1]) {
      const cv = q("tpl" + v);
      const cell = (e) => {
        const r = cv.getBoundingClientRect();
        return [Math.floor((e.clientX - r.left) / r.width * tpl().w), Math.floor((e.clientY - r.top) / r.height * tpl().h)];
      };
      let down = false;
      cv.addEventListener("pointerdown", (e) => {
        if (!data || !S.D[0]) return;
        const [x, y] = cell(e); if (!mask()[y] || !mask()[y][x]) return;
        const c = q("color").value;
        if (S.tool === "pipeta") { useColor(S.D[v][y][x]); return; }
        snapshot(); useColor(c);
        if (S.tool === "balde") { flood(v, x, y, c, e.shiftKey); changed(); return; }
        down = true; try { cv.setPointerCapture(e.pointerId); } catch {} setPx(v, x, y, c); changed(true);
      });
      cv.addEventListener("pointermove", (e) => {
        if (!down) return;
        const [x, y] = cell(e); setPx(v, x, y, q("color").value); changed(true);
      });
      const up = () => { if (down) { down = false; changed(); } };
      cv.addEventListener("pointerup", up); cv.addEventListener("pointercancel", up);
    }

    // ---- cores do jogo
    function autoColors() {
      if (q("auto") && !q("auto").checked) return;
      const f = tpl().shade;
      for (const [g, , slots] of GROUPS) {
        const d = dominant(g);
        if (S.base[g] === d) continue;   // mantém os tons ajustados à mão enquanto a cor principal não mudar
        S.base[g] = d;
        const light = to15(d);
        if (g === "meiao") { S.colors[6] = scale(light, f.meiao[0]); S.colors[7] = light; }
        else { S.colors[slots[0]] = scale(light, f[g][0]); S.colors[slots[1]] = scale(light, f[g][1]); S.colors[slots[2]] = light; }
      }
      renderColors();
    }
    function renderColors() {
      const el = q("colors"); if (!el) return;
      let h = `<span></span>${TONES.map((t) => `<span class="tone">${t}</span>`).join("")}`;
      for (const [, label, slots] of GROUPS) {
        h += `<span class="lbl">${label}</span>` + slots.map((s) => (s === null ? "<span></span>"
          : `<input type="color" data-i="${s}" value="${S.colors[s]}" title="${label}: tom ${TONES[slots.indexOf(s)]}">`)).join("");
      }
      el.innerHTML = h;
    }
    // Trocar o tom claro de uma peça também repinta, no molde, os pixels que tinham a cor antiga
    // (assim a estampa acompanha a cor escolhida aqui).
    function recolor(i, old, c) {
      const g = SLOTS.find(([, s]) => s[2] === i)?.[0]; if (!g || old === c) return;
      const codes = codesOf(g), rg = ring(), M = mask();
      S.D.forEach((D, v) => { for (let y = 0; y < tpl().h; y++) for (let x = 0; x < tpl().w; x++) {
        const m = M[y][x], trim = isTrim(v, x, y);
        const inPart = codes.includes(m) && !(g === "meiao" && rg.includes(y)) && !(g === "camisa" && trim);
        const inRing = g === "camisa" && m >= 3 && rg.includes(y);
        const inTrim = g === "calcao" && trim;
        if ((inPart || inRing || inTrim) && D[y][x] && to15(D[y][x]) === old) D[y][x] = c;
      } });
      S.base[g] = dominant(g);
    }
    if (q("colors")) {
      let before = null;
      q("colors").addEventListener("focusin", () => { before = null; });
      q("colors").addEventListener("input", (e) => {
        const i = e.target.dataset?.i; if (i === undefined) return;
        if (!before) { snapshot(); before = true; }
        const old = S.colors[+i], c = to15(e.target.value);
        S.colors[+i] = c; recolor(+i, old, c);
        drawTemplates(); self.render(); opts.onChange?.();
      });
      q("colors").addEventListener("change", (e) => { if (e.target.dataset?.i !== undefined) { before = null; renderColors(); } });
    }

    let pending = 0;
    function changed(light) {
      drawTemplates();
      if (!light) autoColors();
      cancelAnimationFrame(pending); pending = requestAnimationFrame(self.render);
      opts.onChange?.();
    }

    // ---- prévia
    function palette() {
      const v = q("skin") ? +q("skin").value : 0;
      const pal = (opts.skin?.(v) || Array(16).fill(null)).map((c) => (c ? hex2rgb(c) : null));
      for (let i = 0; i < 8; i++) pal[7 + i] = hex2rgb(S.colors[i]);
      return pal;
    }
    // Mesma regra do gerador de texturas (kits.kit_color): a cor clara de uma peça do jogo
    // usa os tons exatos do jogo; outras cores são escurecidas pelas proporções médias.
    function kitColor(hex, code, shade) {
      const p = to15(hex), sh = tpl().shade;
      for (const [, s] of SLOTS) if (S.colors[s[2]] === p) return hex2rgb(S.colors[s[shade]]);
      const fac = sh[partOf(code)][shade] ?? 1, [r, g, b] = hex2rgb(hex);
      return [r * fac, g * fac, b * fac];
    }
    function paintFrame(img, W, ox, oy, f, pal, flip) {
      const d = img.data, M = mask();
      const kitc = S.mode === "estampa" ? new Map(f.km.map(([pos, side, shade, tx, ty]) => {
        const c = S.D[side][ty][flip ? tpl().w - 1 - tx : tx];   // espelhado: o plugin usa a textura invertida
        return [pos, c ? kitColor(c, M[ty][tx], shade) : null];
      })) : null;
      for (let y = 0; y < f.h; y++) for (let x = 0; x < f.w; x++) {
        const p = y * f.w + x, i = f.idx[p]; if (!i) continue;
        const X = ox + (flip ? AX - 1 - (f.x + x) : AX + f.x + x), Y = oy + AY + f.y + y;
        if (X < ox || X >= ox + CW || Y < oy || Y >= oy + CH) continue;
        const c = (kitc && kitc.get(p)) || pal[i]; if (!c) continue;
        const o = (Y * W + X) * 4;
        d[o] = c[0]; d[o + 1] = c[1]; d[o + 2] = c[2]; d[o + 3] = 255;
      }
      paintDyn(img, W, ox, oy, f, pal, flip);
    }
    // Peças dinâmicas do jogo por cima do corpo: o acabamento do time (gola/peito/ombros) e
    // o número da camisa, com a paleta da cabeça do uniforme.
    function paintDyn(img, W, ox, oy, f, pal, flip) {
      const dy = data.dyn; if (!dy || !f.dyn.length) return;
      const v = q("skin") ? +q("skin").value : 0;
      const head = (opts.head?.(v) || []).map((c) => (c ? hex2rgb(c) : null));
      const base = opts.trim ? opts.trim() : 0, d = img.data;
      for (const [fl, px, py, t] of f.dyn) {
        let tile = null;
        if (t >= 0x18 && t < 0x20) { if (!base || !dy.trim[base]) continue; tile = dy.trim[base].subarray((t & 7) * 64, (t & 7) * 64 + 64); }
        else if (t >= 0x20 && t < 0x26) tile = dy.num.subarray((t - 0x20) * 64, (t - 0x20) * 64 + 64);
        if (!tile) continue;
        const P = (fl & 15) === 0 ? head : pal, fx = fl & 0x80, fy = fl & 0x40;
        for (let y = 0; y < 8; y++) for (let x = 0; x < 8; x++) {
          const i = tile[(fy ? 7 - y : y) * 8 + (fx ? 7 - x : x)]; if (!i) continue;
          const c = P[i]; if (!c) continue;
          const X = ox + (flip ? AX - 1 - (px + x) : AX + px + x), Y = oy + AY + py + y;
          if (X < ox || X >= ox + CW || Y < oy || Y >= oy + CH) continue;
          const o = (Y * W + X) * 4;
          d[o] = c[0]; d[o + 1] = c[1]; d[o + 2] = c[2]; d[o + 3] = 255;
        }
      }
    }
    self.render = () => {
      if (!data || !S.D[0]) return;
      if (q("info")) q("info").textContent =
        (S.mode === "estampa" ? "Estampa: o que o jogo mostra no renderizador OpenGL, com o mod HD Texture Packs ligado."
          : "Cores do jogo: o que aparece nos outros renderizadores (só as 8 cores).");
      self.drawHero();
    };
    // Giro: as 8 direções do jogo (0 = direita, 2 = de frente, 6 = de costas), cada uma com
    // a corrida do jogo; as direções 3-5 são quadros espelhados, como o jogo faz.
    const DIRS = ["De lado (direita)", "Três quartos de frente", "De frente", "Três quartos de frente",
      "De lado (esquerda)", "Três quartos de costas", "De costas", "Três quartos de costas"];
    const spin = { dir: 2, playing: true, ticks: 0 };
    const turnStep = (d) => { spin.dir = (spin.dir + d + 8) % 8; spin.ticks = 0; self.drawHero(); };
    self.drawHero = (tick) => {
      if (!data || !S.D[0] || !q("spin")) return;
      if (tick && spin.playing && ++spin.ticks >= 7) { spin.ticks = 0; spin.dir = (spin.dir + 1) % 8; }
      const t = data.turn[spin.dir];
      let seq = t?.frames, flip = !!t?.flip;
      if (!seq?.length) {   // sem tabela de direções: frente/costas
        const name = spin.dir >= 5 ? "costas" : "frente";
        seq = data.anims[name] || data.frames.map((f, i) => (f.view === name ? i : -1)).filter((i) => i >= 0).slice(0, 6);
        flip = false;
      }
      if (!seq.length) return;
      const f = data.frames[seq[heroTick % seq.length]], cv = q("spin"), g = cv.getContext("2d");
      const img = g.createImageData(CW, CH);
      paintFrame(img, CW, 0, 0, f, palette(), flip);
      g.putImageData(img, 0, 0);
      q("dir").textContent = DIRS[spin.dir];
    };
    if (q("spin")) {
      q("left").onclick = () => turnStep(-1);
      q("right").onclick = () => turnStep(1);
      q("play").onclick = () => { spin.playing = !spin.playing; q("play").textContent = spin.playing ? "Pausar" : "Girar"; };
      let dragX = null;
      const cv = q("spin");
      cv.addEventListener("pointerdown", (e) => { dragX = e.clientX; try { cv.setPointerCapture(e.pointerId); } catch {} });
      cv.addEventListener("pointermove", (e) => {
        if (dragX === null) return;
        const step = Math.trunc((e.clientX - dragX) / 24);
        if (step) { dragX += step * 24; turnStep(-step); }
      });
      const end = () => { dragX = null; };
      cv.addEventListener("pointerup", end); cv.addEventListener("pointercancel", end);
    }
    if (q("mode")) q("mode").onclick = (e) => {
      const m = e.target.dataset?.mode; if (!m) return;
      S.mode = m; q("mode").querySelectorAll("button").forEach((b) => b.classList.toggle("on", b.dataset.mode === m)); self.render();
    };
    q("skin")?.addEventListener("change", self.render);
    self.destroy = () => { all.delete(self); if (focus === self) focus = null; };

    all.add(self);
    return self;
  }

  return { load, create, get data() { return data; } };
})();
