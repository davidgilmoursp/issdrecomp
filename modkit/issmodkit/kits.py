"""Uniformes: cores por seleção, sprites dos jogadores e molde de pintura.

Verificado no disco PAL (SLES-00511) e na VRAM de uma partida:

* Cores: ``COIN/COIN_K.DAT`` e ``OPEN/SMAE_B.DAT`` (idênticos; o jogo monta o
  nome em tempo de execução) são contêineres .DAT de 8 entradas. As entradas
  4..7 (8 KB cada, contíguas) formam uma tabela com uma linha de CLUT por
  seleção (512 bytes = 16 paletas de 16 cores), na ordem do elenco (ITA, HOL,
  ENG...). Na partida a linha do time da esquerda vai para a VRAM y=488 e a do
  outro para y=489. Colunas 8/9 = uniforme 1 (pele clara/escura), 11/12 =
  uniforme 2; 0/1/3/4 = cabeça. Índices: 7-9 camisa (escuro, médio, claro),
  10-12 calção, 13-14 meião (escuro, claro), 15 contorno/sombra.
* Sprites: ``STAGE/A_PLAY0..2.DAT`` são folhas 4 bpp lineares de 256 px de
  largura, concatenadas em "páginas" de 256x256 (as páginas 0-7 ficam na VRAM em
  x=512.., tpage 8..15). Os quadros são definidos no executável (região
  0x80160000..0x80178000): ``N`` + N partes ``flags, dx, dy, tile_lo[, tile_hi]``
  (flags bit 5: parte curta de 4 bytes que herda o byte alto do tile anterior;
  bit 4: 16x16, senão 8x8; bits 6/7: espelha y/x; bits 0-3: coluna da CLUT).
  Tile no estilo SNES: 16 caracteres 8x8 por linha, bit 8 = u+128, bit 9 =
  v+128, tile>>10 = página. Tiles >= 0x6000 são peças dinâmicas (cabelo extra,
  números) e não entram aqui. Montador: 0x8001A540.
* Direções: tabelas de 8 ponteiros com o padrão A,B,C,B,A,D,E,D (as metades
  são espelhadas pelo jogo): C = de frente, E = de costas, A = perfil,
  B/D = três quartos.
"""
from __future__ import annotations

import base64
import struct
import threading

from .teams import TEAMS
from .xxh3 import hex16
from .workspace import EXE_HEADER, EXE_LOAD, EXE_NAME, Workspace

KIT_FILES = ("COIN/COIN_K.DAT", "OPEN/SMAE_B.DAT")
SHEET_FILES = ("STAGE/A_PLAY0.DAT", "STAGE/A_PLAY1.DAT", "STAGE/A_PLAY2.DAT")
ROW_BYTES = 512
KIT_COLS = {1: (8, 9), 2: (11, 12)}  # tipo -> colunas (pele clara, pele escura)
KIT_IDX = range(7, 15)                # 8 cores: camisa x3, calção x3, meião x2
N_TEAMS = 42
FRAME_LO, FRAME_HI = 0x80160000, 0x80178000
ANIM_LO, ANIM_HI = 0x80120000, 0x80128000

SHIRT, SHORTS, SOCKS = {7, 8, 9}, {10, 11, 12}, {13, 14}
SHADE = {7: 0, 8: 1, 9: 2, 10: 0, 11: 1, 12: 2, 13: 0, 14: 2}
# proporção média dos tons do jogo em relação ao tom claro (medida nas 42 linhas)
SHADE_FACTORS = {"camisa": (0.65, 0.86, 1.0), "calcao": (0.65, 0.86, 1.0), "meiao": (0.67, 1.0, 1.0)}

# ---- molde (tamanho real no jogo, medido nos quadros) ------------------------
# Uma vista (frente ou costas) tem 20x29 px. A camisa é desenhada "de braços abertos":
# tronco 10x12 no meio e cada manga 5x4 reta na horizontal, saindo do ombro (no jogo as
# mangas ficam caídas ao lado do tronco, com uns 2-3 px de largura e 4-5 de altura; o
# mapeamento gira cada manga para a horizontal, com o punho na ponta e o lado de fora
# do braço em cima). Calção 10x7 e dois meiões 4x8. A gola e os punhos do jogo usam os
# tons do calção (índices 10-12), mas são da camisa: no molde ficam no alto do tronco e
# na ponta das mangas.
TPL_W, TPL_H = 20, 29
SLEEVE_W, SLEEVE_H = 5, 4
PARTS = {
    "camisa": (5, 0, 10, 12),
    "manga_e": (0, 1, SLEEVE_W, SLEEVE_H),
    "manga_d": (15, 1, SLEEVE_W, SLEEVE_H),
    "calcao": (5, 13, 10, 7),
    "meiao_e": (5, 21, 4, 8),
    "meiao_d": (11, 21, 4, 8),
}
PART_CODE = {"camisa": 1, "manga_e": 1, "manga_d": 1, "calcao": 2, "meiao_e": 3, "meiao_d": 4}


def _mask() -> list[list[int]]:
    m = [[0] * TPL_W for _ in range(TPL_H)]
    for part, (x0, y0, w, h) in PARTS.items():
        for y in range(y0, y0 + h):
            for x in range(x0, x0 + w):
                m[y][x] = PART_CODE[part]
    for y in (18, 19):          # vão entre as pernas
        for x in (9, 10):
            m[y][x] = 0
    return m


MASK = _mask()

# Molde antigo (14x29, mangas caídas nas colunas 0-1 e 12-13): pinturas salvas nele são
# convertidas na leitura (upgrade_design).
OLD_W = 14


def upgrade_design(D):
    """Converte uma vista pintada no molde antigo (14 de largura) para o atual. Tronco,
    calção e meiões são copiados; cada manga nova recebe a cor mais usada na manga antiga."""
    if not isinstance(D, list) or not D or not isinstance(D[0], list) or len(D[0]) != OLD_W:
        return D
    out = [[None] * TPL_W for _ in range(TPL_H)]

    def old(x, y):
        return D[y][x] if 0 <= y < len(D) and 0 <= x < len(D[y]) else None

    for y in range(TPL_H):
        for x in range(TPL_W):
            code = MASK[y][x]
            if not code:
                continue
            if code == 1 and x < 5 or code == 1 and x >= 15:
                continue
            out[y][x] = old(x - 3, y)          # tronco, calção e meiões: 5..14 <- 2..11
    for side, cols, x0 in (("e", (0, 1), 0), ("d", (12, 13), 15)):
        votes = {}
        for y in range(1, 5):
            for x in cols:
                c = old(x, y)
                if c:
                    votes[c] = votes.get(c, 0) + 1
        fill = max(votes, key=votes.get) if votes else (out[2][5 if side == "e" else 14] or "#808080")
        for y in range(1, 1 + SLEEVE_H):
            for x in range(x0, x0 + SLEEVE_W):
                out[y][x] = fill
    for y in range(TPL_H):                      # o que sobrar sem cor fica com a vizinha
        for x in range(TPL_W):
            if MASK[y][x] and not out[y][x]:
                out[y][x] = next((out[yy][xx] for yy, xx in ((y, x + 1), (y, x - 1), (y - 1, x), (y + 1, x))
                                  if 0 <= yy < TPL_H and 0 <= xx < TPL_W and MASK[yy][xx] == MASK[y][x] and out[yy][xx]),
                                 "#808080")
    return out


def template_info(an: dict | None = None) -> dict:
    """Molde para o editor. Com a análise dos quadros: ``reach`` = pixels do molde que
    aparecem em algum quadro do jogo (por vista, "0"/"1" por pixel) e ``trim`` = pixels da
    camisa que o jogo desenha com os tons do calção (gola e punhos), que a pintura lisa
    começa com a cor do calção."""
    out = {"w": TPL_W, "h": TPL_H, "mask": ["".join(str(v) for v in r) for r in MASK],
           "parts": {k: list(v) for k, v in PARTS.items()}, "shade": SHADE_FACTORS}
    if an:
        reach = [[[0] * TPL_W for _ in range(TPL_H)] for _ in range(2)]
        for side, tx, ty in an["pagemap"].values():
            for x in (tx, TPL_W - 1 - tx):       # direita e esquerda
                reach[0 if side == "f" else 1][ty][x] = 1
        out["reach"] = [["".join(str(v) for v in r) for r in R] for R in reach]
        out["trim"] = [["".join("1" if (v, x, y) in an["trim"] else "0" for x in range(TPL_W)) for y in range(TPL_H)]
                       for v in (0, 1)]
    return out


# ---- cores --------------------------------------------------------------------
def _table_base(data: bytes) -> int:
    n = struct.unpack_from("<I", data, 0)[0]
    if n != 8:
        raise ValueError("tabela de uniformes com formato inesperado")
    return struct.unpack_from("<I", data, 4 + 4 * 4)[0]


def _clut(data: bytes, team: int, col: int) -> list[int]:
    return list(struct.unpack_from("<16H", data, _table_base(data) + team * ROW_BYTES + col * 32))


def rgb15_to_hex(c: int) -> str:
    r, g, b = c & 31, (c >> 5) & 31, (c >> 10) & 31
    return "#%02x%02x%02x" % (r << 3 | r >> 2, g << 3 | g >> 2, b << 3 | b >> 2)


def hex_to_rgb15(h: str) -> int:
    h = h.lstrip("#")
    r, g, b = int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)
    c = (r >> 3) | (g >> 3) << 5 | (b >> 3) << 10
    return c or 0x8000  # preto opaco (0 seria transparente)


# A aba Uniformes (que gravava cores e pintura num mod) foi retirada: os uniformes agora
# se editam na aba Times. Mods antigos com uniformes pintados continuam valendo: o
# construtor ainda lê _editor/uniformes.json e gera as estampas (install_hd).
def designs(ws: Workspace, mod: str | None) -> dict:
    return (ws.editor_json(mod, "uniformes.json", {}) or {}) if mod else {}


# ---- quadros dos jogadores -------------------------------------------------------
def _exe_off(addr: int) -> int:
    return addr - EXE_LOAD + EXE_HEADER


def parse_frame(exe: bytes, addr: int):
    o = _exe_off(addr)
    if not 0 <= o < len(exe):
        return None
    n = exe[o]
    o += 1
    if not 1 <= n <= 24:
        return None
    parts, hi = [], 0
    for _ in range(n):
        if o + 4 > len(exe):
            return None
        f = exe[o]
        dx, dy = struct.unpack_from("bb", exe, o + 1)
        if f & 0x20:
            tile = exe[o + 3] + hi
            o += 4
        else:
            tile = exe[o + 3] | exe[o + 4] << 8
            hi = exe[o + 4] << 8
            o += 5
        parts.append((f, dx, dy, tile))
    return parts


def _is_player(parts) -> bool:
    """Quadro plausível e com corpo de jogador (peças da coluna 8)."""
    return (all(-64 <= dx < 64 and -96 <= dy < 64 for _, dx, dy, _ in parts)
            and any(f & 15 == 8 and tile < 0x6000 for f, _, _, tile in parts))


def _frame_end(parts, addr: int) -> int:
    """Endereço do próximo quadro (alinhado em 4 bytes)."""
    return (addr + 1 + sum(4 if f & 0x20 else 5 for f, _, _, _ in parts) + 3) & ~3


def _between(exe: bytes, known: list[int]) -> list[tuple[int, int]]:
    """Quadros nas lacunas entre os conhecidos: [(endereço, quadro conhecido anterior)].
    Uma lacuna só vale se a sequência de quadros termina exatamente no próximo conhecido."""
    out = []
    for prev, nxt in zip(known, known[1:]):
        a, chain = _frame_end(parse_frame(exe, prev), prev), []
        while a < nxt and nxt - prev < 0x200:
            p = parse_frame(exe, a)
            if not p:
                break
            chain.append((a, prev))
            a = _frame_end(p, a)
        if a == nxt:
            out += chain
    return out


def _pointers(exe: bytes, lo: int, hi: int) -> dict[int, list[int]]:
    out: dict[int, list[int]] = {}
    words = struct.unpack_from(f"<{(len(exe) - EXE_HEADER) // 4}I", exe, EXE_HEADER)
    for k, v in enumerate(words):
        if lo <= v < hi:
            out.setdefault(v, []).append(EXE_LOAD + 4 * k)
    return out


def _views(exe: bytes, frames: set[int]):
    """Rótulo de direção de cada quadro, pelas tabelas de 8 direções."""
    words = struct.unpack_from(f"<{(len(exe) - EXE_HEADER) // 4}I", exe, EXE_HEADER)

    def word_at(a):
        k = (a - EXE_LOAD) // 4
        return words[k] if 0 <= k < len(words) else 0

    starts, groups = set(), []
    for k in range(len(words) - 8):
        g = words[k:k + 8]
        if not all(ANIM_LO <= v < ANIM_HI for v in g):
            continue
        a, b, c, b2, a2, d, e, d2 = g
        if b == b2 and a == a2 and d == d2 and len({a, b, c, d, e}) == 5:
            groups.append((a, b, c, d, e))
            starts.update(g)
    label, seqs, groups_seq = {}, [], []
    for a, b, c, d, e in groups:
        for start, name in ((c, "frente"), (e, "costas"), (a, "lado"), (b, "tres_frente"), (d, "tres_costas")):
            p, seq = start, []
            while True:
                v = word_at(p)
                if v not in frames:
                    break
                label.setdefault(v, name)
                seq.append(v)
                p += 4
                if p in starts:
                    break
            seqs.append((name, seq))
        groups_seq.append({n: s for n, s in seqs[-5:]})
    # Tabelas sem espelhamento: blocos de 8 ponteiros (um por direção, mesma ordem:
    # 0 direita, 1 baixo-direita, 2 baixo = de frente, ..., 6 cima = de costas).
    # Conferido: concordam com os rótulos acima e a fração de cabelo na cabeça bate.
    direction = ("lado", "tres_frente", "frente", "tres_frente", "lado", "tres_costas", "costas", "tres_costas")
    all_starts = {v for v in words if ANIM_LO <= v < ANIM_HI}
    k = 0
    while k < len(words):
        if not ANIM_LO <= words[k] < ANIM_HI:
            k += 1
            continue
        j = k
        while j < len(words) and ANIM_LO <= words[j] < ANIM_HI:
            j += 1
        run = words[k:j]
        if len(run) % 8 == 0:
            for g in range(0, len(run), 8):
                grp = run[g:g + 8]
                if not all(word_at(s) in frames for s in grp):
                    continue
                for d, s in enumerate(grp):
                    p = s
                    while word_at(p) in frames:
                        label.setdefault(word_at(p), direction[d])
                        p += 4
                        if p in all_starts:
                            break
        k = j
    return label, seqs, groups_seq


class Sprites:
    """Folhas + quadros, decodificados uma vez (são do disco original)."""

    def __init__(self, ws: Workspace):
        sheet = b"".join(ws.read_original(p) for p in SHEET_FILES)
        self.sheet = sheet
        self.rows = len(sheet) // 128
        self.px = bytearray(len(sheet) * 2)
        for i, b in enumerate(sheet):
            self.px[2 * i] = b & 15
            self.px[2 * i + 1] = b >> 4
        exe = ws.read_original(EXE_NAME)
        frames = {}
        for a in sorted(_pointers(exe, FRAME_LO, FRAME_HI)):
            p = parse_frame(exe, a)
            if p and _is_player(p):
                frames[a] = p
        self.views, self.seqs, self.groups = _views(exe, set(frames))
        # Alguns quadros não têm ponteiro (o jogo calcula o endereço): são o último de cada
        # direção, guardado logo depois dos outros, e por isso têm a vista do anterior.
        for a, prev in _between(exe, sorted(frames)):
            p = parse_frame(exe, a)
            if _is_player(p):
                frames[a] = p
                if prev in self.views:
                    self.views[a] = self.views[prev]
        self.frames = frames

    @staticmethod
    def where(tile: int, x: int, y: int) -> tuple[int, int, int]:
        """(página, u, v) na folha."""
        page, t = tile >> 10, tile & 0x3FF
        return page, (t & 15) * 8 + ((t & 0x100) >> 1) + x, ((t & 0xF0) >> 1) + ((t & 0x200) >> 2) + y

    def pixel(self, tile: int, x: int, y: int) -> int:
        page, u, v = self.where(tile, x, y)
        row = page * 256 + v
        return self.px[row * 256 + u] if row < self.rows else 0

    def compose(self, parts, src: dict | None = None):
        """Índices do corpo (só peças da coluna 8 = uniforme) num dicionário (x,y)->idx.
        Com ``src``, anota de que pixel da folha veio cada pixel do quadro."""
        img = {}
        for f, dx, dy, tile in reversed(parts):  # a 1a peça fica por cima
            if tile >= 0x6000 or f & 15 != 8:
                continue
            size = 16 if f & 0x10 else 8
            fx, fy = f & 0x80, f & 0x40
            for y in range(size):
                for x in range(size):
                    sx, sy = size - 1 - x if fx else x, size - 1 - y if fy else y
                    i = self.pixel(tile, sx, sy)
                    if i:
                        img[(dx + x, dy + y)] = i
                        if src is not None:
                            src[(dx + x, dy + y)] = self.where(tile, sx, sy)
        return img


def _components(pts: set) -> list[set]:
    comps, seen = [], set()
    for p in pts:
        if p in seen:
            continue
        stack, comp = [p], set()
        seen.add(p)
        while stack:
            x, y = stack.pop()
            comp.add((x, y))
            for q in ((x + 1, y), (x - 1, y), (x, y + 1), (x, y - 1)):
                if q in pts and q not in seen:
                    seen.add(q)
                    stack.append(q)
        comps.append(comp)
    return comps


def _bbox(pts):
    xs = [p[0] for p in pts]
    ys = [p[1] for p in pts]
    return min(xs), min(ys), max(xs) - min(xs) + 1, max(ys) - min(ys) + 1


def _nearest_in_part(part: str, tx: int, ty: int) -> tuple[int, int]:
    code = PART_CODE[part]
    if MASK[ty][tx] == code:
        return tx, ty
    best = None
    x0, y0, w, h = PARTS[part]
    for y in range(y0, y0 + h):
        for x in range(x0, x0 + w):
            if MASK[y][x] == code:
                d = (x - tx) ** 2 + (y - ty) ** 2
                if best is None or d < best[0]:
                    best = (d, x, y)
    return best[1], best[2]


_NEAR: dict = {}


def _to_template(part: str, fx: float, fy: float) -> tuple[int, int]:
    x0, y0, w, h = PARTS[part]
    tx = x0 + min(w - 1, max(0, int(fx * w)))
    ty = y0 + min(h - 1, max(0, int(fy * h)))
    key = (part, tx, ty)
    if key not in _NEAR:
        _NEAR[key] = _nearest_in_part(part, tx, ty)
    return _NEAR[key]


def view_features(img: dict):
    """Cabelo x rosto na cabeça e formato da camisa: separam frente, lado e costas."""
    shirt = [p for p, i in img.items() if i in SHIRT]
    if not shirt:
        return None
    x0, y0, w, h = _bbox(shirt)
    head = {p: i for p, i in img.items() if p[1] < y0 + 2 and 1 <= i <= 6}
    if not head:
        return None
    _, hy0, _, hh = _bbox(head)
    hair = sum(1 for i in head.values() if i == 1) / len(head)
    low = [i for p, i in head.items() if p[1] >= hy0 + hh // 2]
    face = sum(1 for i in low if i != 1) / max(1, len(low))
    return (hair * 2.0, face * 1.5, min(w / max(h, 1), 2.0))


def guess_view(train: list, img: dict) -> str:
    """Quadro sem rótulo nas tabelas: vizinhos mais próximos entre os rotulados."""
    f = view_features(img)
    if f is None or not train:
        return "lado"
    near = sorted(train, key=lambda t: sum((a - b) ** 2 for a, b in zip(t[0], f)))[:7]
    votes: dict[str, float] = {}
    for k, (feat, view) in enumerate(near):
        votes[view] = votes.get(view, 0) + 1 / (1 + k)
    return max(votes, key=votes.get)


# ---- modelo de corpo: do quadro para o molde --------------------------------------
# Cada quadro é medido pelos marcos do próprio sprite (cabelo, gola, punhos, encontro da
# camisa com o calção, faixa do meião) e não pela caixa da silhueta, que muda com os
# braços e as pernas. O desenho acompanha a inclinação do corpo e tem sempre a mesma
# escala; nas vistas giradas aparece a parte do molde que está virada para a câmera.
# meia largura do tronco na tela, por vista: (mínima, máxima)
TORSO_HALF = {"frente": (4.0, 5.5), "costas": (4.0, 5.5), "tres_frente": (3.5, 5.0),
              "tres_costas": (3.5, 5.0), "lado": (3.0, 4.5)}
TURN_SHIFT = 0.25     # três quartos: quanto o meio do peito/costas anda para o lado
SLEEVE_REACH = 1.8    # distância máxima do eixo ombro-punho para a manga sobre o tronco


def _mean(pts) -> tuple[float, float]:
    n = len(pts)
    return sum(p[0] for p in pts) / n, sum(p[1] for p in pts) / n


def _dist(a, b) -> float:
    return ((a[0] - b[0]) ** 2 + (a[1] - b[1]) ** 2) ** 0.5


def _unit(a, b, default=(0.0, 1.0)) -> tuple[float, float]:
    n = _dist(a, b)
    return ((b[0] - a[0]) / n, (b[1] - a[1]) / n) if n >= 1 else default


def _median(v: list) -> float:
    v = sorted(v)
    return (v[len(v) // 2] + v[(len(v) - 1) // 2]) / 2


def _near(p, pts: set, r: int) -> bool:
    return any((p[0] + dx, p[1] + dy) in pts for dx in range(-r, r + 1) for dy in range(-r, r + 1))


def _around(view: str, s: float) -> tuple[str, float]:
    """Volta do corpo: posição ``s`` na tela (-1 = esquerda, 1 = direita; o jogador de
    lado olha para a direita) -> (vista do molde, fração da largura da peça)."""
    s = min(1.0, max(-1.0, s))
    if view == "lado":        # metade de trás = beira das costas; da frente = beira do peito
        return ("c", 1 + s / 2) if s < 0 else ("f", s / 2)
    c = {"tres_frente": TURN_SHIFT, "tres_costas": -TURN_SHIFT}.get(view, 0.0)
    f = (s + 1) / (c + 1) / 2 if s < c else 0.5 + (s - c) / (1 - c) / 2
    return "f" if view in ("frente", "tres_frente") else "c", f


def view_by_pieces(parts, view: str) -> str:
    """Corrige a vista pelas peças que o jogo põe por cima do corpo: o número da camisa
    (0x6020-0x6025) só entra em quadros de costas, e o acabamento do peito
    (0x6018-0x601F), nos de frente. As tabelas de direção erram em alguns quadros soltos."""
    for _, _, _, tile in parts:
        t = tile - 0x6000
        if 0x20 <= t <= 0x24 and view not in ("costas", "tres_costas"):
            return "costas" if t in (0x20, 0x23) else "tres_costas"
        if t == 0x25 and view in ("frente", "tres_frente"):
            return "tres_costas"
        if t in (0x18, 0x1F) and view not in ("frente", "tres_frente"):
            return "frente"
        if t == 0x19 and view not in ("frente", "tres_frente") or \
                t in (0x1A, 0x1B) and view in ("costas", "tres_costas"):
            return "tres_frente"
        if 0x1C <= t <= 0x1E and view in ("costas", "tres_costas"):
            return "lado"
    return view


def _split_tones(img: dict):
    """Separa pelas cores e pela posição: camisa, gola/punhos, calção, meião e a faixa do
    meião (que usa os tons da camisa)."""
    tone_short = {p for p, i in img.items() if i in SHORTS}
    tone79 = {p for p, i in img.items() if i in SHIRT}
    socks = {p for p, i in img.items() if i in SOCKS}
    # a faixa do meião é um pedaço pequeno encostado nele; a camisa é a peça grande
    comps = sorted(_components(tone79), key=len, reverse=True)
    shirt, ring = set(), set()
    for k, comp in enumerate(comps):
        is_ring = k > 0 and len(comp) <= 16 and any(_near(p, socks, 1) for p in comp)
        (ring if is_ring else shirt).update(comp)
    # gola e punhos: pedaços pequenos com os tons do calção encostados na camisa, longe
    # da peça grande (o calção)
    trim, shorts = set(), set()
    comps = sorted(_components(tone_short), key=len, reverse=True)
    for k, comp in enumerate(comps):
        small = len(comp) <= 8 and (k > 0 or len(shirt) > 40) and any(_near(p, shirt, 1) for p in comp)
        if small and k > 0 and any(_near(p, comps[0], 1) for p in comp):
            small = False
        (trim if small else shorts).update(comp)
    return shirt, trim, shorts, socks, ring


def _map_body(img: dict, view: str) -> tuple[dict, set]:
    """Pixel do quadro -> (vista, tx, ty) e o conjunto de pixels de gola e punhos. O jogo
    só tem quadros virados para a direita (os da esquerda são espelhados na tela)."""
    shirt, trim, shorts, socks, ring = _split_tones(img)
    kit: dict = {}
    front = "c" if view in ("costas", "tres_costas") else "f"
    down = (0.0, 1.0)
    waist = None

    if shirt:
        mid = _mean(shirt)
        hair = [p for p, i in img.items() if i == 1]
        hair = max(_components(set(hair)), key=len) if hair else None
        head = _mean(hair) if hair else (mid[0], min(p[1] for p in shirt) - 4)
        # pescoço: o ponto da camisa mais perto da cabeça, na linha cabeça -> camisa
        ax = _unit(head, mid)
        line = [p for p in shirt | trim
                if abs((p[0] - head[0]) * -ax[1] + (p[1] - head[1]) * ax[0]) <= 2] or list(shirt)
        neck = min(line, key=lambda p: _dist(p, head))
        collar, cuffs = set(), []
        for comp in _components(trim):
            if _dist(_mean(comp), neck) <= 3:
                collar |= comp
            else:
                cuffs.append(comp)
        if collar:
            neck = _mean(collar)
        # cintura: onde a camisa encontra o calção
        touch = [p for p in shirt if _near(p, shorts, 1)] or [p for p in shirt if _near(p, shorts, 3)]
        if len(touch) >= 3:
            waist = _mean(touch)
        elif shorts:
            sc = _mean(shorts)
            waist = min(shirt, key=lambda p: _dist(p, sc))
        if waist is None or _dist(neck, waist) < 5:
            waist = (2 * mid[0] - neck[0], 2 * mid[1] - neck[1])
        down = _unit(neck, waist)
        side = (down[1], -down[0])          # para a direita da imagem com o jogador em pé

        def body(p):
            x, y = p[0] - neck[0], p[1] - neck[1]
            return x * side[0] + y * side[1], x * down[0] + y * down[1]

        length = max(5.0, _dist(neck, waist))
        # pedaço de calção cortado por um braço na frente não é punho
        for comp in [c for c in cuffs if body(_mean(c))[1] > 0.78 * length]:
            if any(_near(p, shorts, 3) for p in comp):
                cuffs.remove(comp)
                trim -= comp
                shorts |= comp
        pos = {p: body(p) for p in shirt | trim}
        # largura: beiras do tronco abaixo das axilas, dentro do normal da vista
        rows: dict = {}
        for p in shirt:
            u, v = pos[p]
            if 0.45 * length <= v <= length:
                rows.setdefault(round(v), []).append(u)
        lo, hi = TORSO_HALF[view]
        if rows:
            left, right = _median([min(r) for r in rows.values()]), _median([max(r) for r in rows.values()])
            half = min(hi, max(lo, (right - left + 1) / 2))
            center = min(1.5, max(-1.5, (left + right) / 2))
        else:
            half, center = (lo + hi) / 2, 0.0

        # mangas: ombro -> punho. De perfil só se vê a manga do lado da câmera.
        def at(u, v):
            return neck[0] + side[0] * u + down[0] * v, neck[1] + side[1] * u + down[1] * v

        near_arm = {"lado": "manga_e", "tres_frente": "manga_e", "tres_costas": "manga_d"}.get(view)
        if view == "lado":
            shoulder = {"manga_e": at(center, 2.0)}
        else:
            shoulder = {"manga_e": at(center - half + 0.5, 1.5), "manga_d": at(center + half - 0.5, 1.5)}
        end: dict = {}
        cuff_px: dict = {k: set() for k in shoulder}
        for comp in sorted(cuffs, key=len, reverse=True):
            c = _mean(comp)
            part = min(shoulder, key=lambda k: _dist(shoulder[k], c))
            if _dist(shoulder[part], c) > 9:
                continue
            cuff_px[part] |= comp
            end.setdefault(part, c)
        sleeve: dict = {k: set(v) for k, v in cuff_px.items()}
        for p in shirt:
            u, v = pos[p][0] - center, pos[p][1]
            out = None
            if view != "lado" and abs(u) > half + 0.25 and v < 0.95 * length:
                out = "manga_e" if u < 0 else "manga_d"
            else:
                for part, c in end.items():     # manga por cima do tronco
                    a = shoulder[part]
                    n = max(1.0, _dist(a, c))
                    d = ((c[0] - a[0]) / n, (c[1] - a[1]) / n)
                    t = (p[0] - a[0]) * d[0] + (p[1] - a[1]) * d[1]
                    w = abs((p[1] - a[1]) * d[0] - (p[0] - a[0]) * d[1])
                    reach = SLEEVE_REACH if part == near_arm else 1.0
                    if (0 if part == near_arm else 1) <= t <= n and w <= reach:
                        out = part
                        break
            if out:
                sleeve[out].add(p)
        for part, pts in sleeve.items():
            if len(pts) < 3 and not cuff_px[part]:
                continue                        # pontas soltas ficam no tronco
            a = shoulder[part]
            tip = end.get(part) or max(pts, key=lambda p: _dist(p, a))
            d = _unit(a, tip, down)
            out = -1 if part == "manga_e" else 1
            n = (d[1] * out, -d[0] * out)       # para o lado de fora do braço, com ele caído
            al = {p: (p[0] - a[0]) * d[0] + (p[1] - a[1]) * d[1] for p in pts}
            ac = {p: (p[0] - a[0]) * n[0] + (p[1] - a[1]) * n[1] for p in pts}
            a0, a1 = min(al.values()), max(al.values())
            c0, c1 = min(ac.values()), max(ac.values())
            for p in pts:
                # o punho é sempre a última coluna da manga
                fa = 1.0 if p in cuff_px[part] else min(0.79, (al[p] - a0 + 0.5) / (a1 - a0 + 1) * 0.9)
                fc = (c1 - ac[p] + 0.5) / (c1 - c0 + 1)
                kit[p] = (front,) + _to_template(part, 1 - fa if part == "manga_e" else fa, fc)
        for p in shirt | trim:
            if p in kit:
                continue
            u, v = pos[p]
            vs, fx = _around(view, (u - center) / half)
            _, tx, ty = (vs,) + _to_template("camisa", fx, (v + 0.5) / (length + 1))
            if p in collar:                     # gola: alto do tronco, no meio
                tx, ty = min(11, max(8, tx)), 0
            elif ty == 0 and 8 <= tx <= 11:
                ty = 1
            kit[p] = (vs, tx, ty)

    if shorts:
        c = _mean(shorts)
        top = waist or (c[0], min(p[1] for p in shorts))
        # o calção segue o tronco, sem deitar mais do que a direção cintura -> calção
        d = _unit(top, c, down)
        d = _unit((0, 0), (d[0] + down[0], d[1] + down[1] + 1e-6), down) if abs(d[0] + down[0]) + abs(d[1] + down[1]) > 1 else down
        e = (d[1], -d[0])
        us = {p: (p[0] - c[0]) * e[0] + (p[1] - c[1]) * e[1] for p in shorts}
        vs_ = {p: (p[0] - c[0]) * d[0] + (p[1] - c[1]) * d[1] for p in shorts}
        u0, u1, v0, v1 = min(us.values()), max(us.values()), min(vs_.values()), max(vs_.values())
        for p in shorts:
            s, fx = _around(view, 2 * (us[p] - u0 + 0.5) / (u1 - u0 + 1) - 1)
            kit[p] = (s,) + _to_template("calcao", fx, (vs_[p] - v0 + 0.5) / (v1 - v0 + 1))

    legs = socks | ring
    if legs:
        hip = _mean(shorts) if shorts else waist or (_mean(legs)[0], min(p[1] for p in legs) - 8)
        comps = sorted(_components(legs), key=len, reverse=True)
        groups = [comps[0]]
        for comp in comps[1:]:
            c = _mean(comp)
            g = min(groups, key=lambda g: min(_dist(p, c) for p in g))
            if min(_dist(p, c) for p in g) <= 3 or len(groups) == 2 or len(comp) < 4:
                g |= comp
            else:
                groups.append(comp)
        if len(groups) == 1 and view != "lado":
            x0, _, w, _ = _bbox(legs)
            if w >= 6:                          # pernas encostadas: divide ao meio
                m = x0 + w / 2
                halves = [{p for p in legs if p[0] < m}, {p for p in legs if p[0] >= m}]
                groups = [g for g in halves if g]
        groups.sort(key=lambda g: _mean(g)[0])
        for k, g in enumerate(groups):
            if len(groups) == 2:
                left = k == 0
            else:
                left = _mean(g)[0] <= hip[0]
            rg, sk = g & ring, g & socks
            c = _mean(g)
            knee = _mean(rg) if rg else min(g, key=lambda p: _dist(p, hip))
            d = _unit(knee, _mean(sk) if sk else c)      # joelho -> pé
            e = (d[1], -d[0])
            if e[0] < 0 and abs(d[1]) < 0.5:
                e = (-e[0], -e[1])
            us = {p: (p[0] - c[0]) * e[0] + (p[1] - c[1]) * e[1] for p in g}
            al = {p: (p[0] - knee[0]) * d[0] + (p[1] - knee[1]) * d[1] for p in g}
            u0, u1 = min(us.values()), max(us.values())
            sv = [al[p] for p in sk] or [0.0]
            s0, s1 = min(sv), max(sv)
            for p in g:
                f = (us[p] - u0 + 0.5) / (u1 - u0 + 1)
                # a faixa do jogo é sempre a do molde (2 linhas de cima); o resto, as 6 de baixo
                fy = 0.2 if p in rg and al[p] > 0 else 0.05 if p in rg else 0.25 + 0.75 * (al[p] - s0 + 0.5) / (s1 - s0 + 1)
                # de perfil as duas pernas mostram o meião do lado da câmera
                part = "meiao_e" if left or view == "lado" else "meiao_d"
                kit[p] = (front,) + _to_template(part, f, fy)
    return kit, trim


def frame_flipped(parts) -> bool:
    """As peças do corpo já vêm espelhadas nos dados do quadro (pares de frente/costas).
    Mesma regra do plugin iss.times (frame_is_flipped)."""
    body = [f for f, _, _, tile in parts if tile < 0x6000 and f & 15 == 8]
    return 2 * sum(1 for f in body if f & 0x80) > len(body)


def map_frame(sp: Sprites, parts, view: str | None, train: list | None = None):
    """Mapeamento do quadro: imagem (x,y)->índice, origem na folha e, para cada pixel de
    uniforme, o pixel do molde (vista, tx, ty) que ele mostra. ``trim`` = pixels da
    camisa desenhados com os tons do calção (gola e punhos)."""
    src: dict = {}
    img = sp.compose(parts, src)
    if not img:
        return None
    view = view_by_pieces(parts, view or guess_view(train or [], img))
    kit, trim = _map_body(img, view)
    return {"img": img, "src": src, "kit": kit, "view": view, "trim": trim}


def encode_frame(m: dict, pagemap: dict) -> dict:
    """Quadro para a prévia. O uniforme usa o mapa por pixel da folha (o mesmo das
    texturas HD), então a prévia mostra o que o jogo vai desenhar."""
    img, src = m["img"], m["src"]
    flipped = frame_flipped(m.get("parts", ()))
    x0, y0, w, h = _bbox(img)
    idx = bytearray(w * h)
    kmap = bytearray()
    for (x, y), i in img.items():
        pos = (y - y0) * w + x - x0
        idx[pos] = i
        t = pagemap.get(src[(x, y)]) if i in SHADE else None
        if t:
            vside, tx, ty = t
            if flipped:
                tx = TPL_W - 1 - tx
            kmap += struct.pack("<HBBB", pos, (0 if vside == "f" else 1) << 4 | SHADE[i], tx, ty)
    # peças dinâmicas desenhadas por cima do corpo: acabamento do time (0x6018-0x601F) e
    # número da camisa (0x6020-0x6025); o penteado especial (0x6000-0x6017) fica de fora
    dyn = [[f, dx, dy, t - 0x6000] for f, dx, dy, t in m.get("parts", ()) if 0x6018 <= t <= 0x6025]
    return {"x": x0, "y": y0, "w": w, "h": h, "view": m["view"], "dyn": dyn,
            "idx": base64.b64encode(bytes(idx)).decode(), "kit": base64.b64encode(bytes(kmap)).decode()}


_CACHE: dict = {}
_LOCK = threading.Lock()


def _analyse(ws: Workspace) -> dict:
    """Quadros mapeados + mapa por pixel da folha (voto da maioria entre os quadros)."""
    with _LOCK:
        if "an" not in _CACHE:
            sp = Sprites(ws)
            train = []
            for a, view in sp.views.items():
                f = view_features(sp.compose(sp.frames[a]))
                if f:
                    train.append((f, view))
            maps, by_key, by_addr = [], {}, {}
            votes: dict = {}
            for a, parts in sp.frames.items():
                key = tuple(parts)
                if key in by_key:
                    by_addr[a] = by_key[key]
                    continue
                m = map_frame(sp, parts, sp.views.get(a), train)
                if m and m["kit"]:
                    m["addr"] = "%08X" % a
                    m["parts"] = parts
                    by_key[key] = by_addr[a] = m
                    maps.append(m)
                    # a folha é votada como aparece sem espelho; quadros já virados
                    # usam a textura invertida (hd_images_clut)
                    flipped = frame_flipped(parts)
                    for p, t in m["kit"].items():
                        if flipped:
                            t = (t[0], TPL_W - 1 - t[1], t[2])
                        c = votes.setdefault(m["src"][p], {})
                        c[t] = c.get(t, 0) + 1
            pagemap = {s: max(c, key=c.get) for s, c in votes.items()}
            # pixels do molde que o jogo pinta, na maioria, com os tons do calção (gola e punhos)
            tv: dict = {}
            for (page, u, v), (side, tx, ty) in pagemap.items():
                if MASK[ty][tx] != 1:
                    continue
                i = sp.px[(page * 256 + v) * 256 + u]
                k = (0 if side == "f" else 1, tx, ty)
                n = tv.setdefault(k, [0, 0])
                n[0 if i in SHORTS else 1] += 1
            trim = {k for k, (a, b) in tv.items() if a > b}
            _CACHE["an"] = {"sp": sp, "maps": maps, "by_addr": by_addr, "pagemap": pagemap, "trim": trim}
        return _CACHE["an"]


# As tabelas de direção do jogo seguem o padrão A,B,C,B,A,D,E,D (0 = direita, 2 = de
# frente, 6 = de costas); as direções 3, 4 e 5 são as 1, 0 e 7 espelhadas na horizontal.
TURN = (("lado", False), ("tres_frente", False), ("frente", False), ("tres_frente", True),
        ("lado", True), ("tres_costas", True), ("costas", False), ("tres_costas", False))


def _turn(sp: Sprites, by_addr: dict, pos: dict) -> list:
    """Uma animação do jogo nas 8 direções, para a prévia girando: a primeira tabela de
    direções em que as 5 vistas têm 4 ou mais quadros (a corrida)."""
    for g in sp.groups:
        ids = {n: [pos[id(by_addr[a])] for a in seq if a in by_addr] for n, seq in g.items()}
        if len(ids) == 5 and all(len(v) >= 4 for v in ids.values()):
            return [{"frames": ids[n], "flip": f} for n, f in TURN]
    return []


TRIM_TABLE = 0x80117BE0      # u16[42]: tile-base do acabamento de cada time (0 = nenhum)
PREVIEW_NUMBER = 10


def _tile_px(sp: Sprites, tile: int) -> bytes:
    return bytes(sp.pixel(tile, x, y) for y in range(8) for x in range(8))


def _dyn_tiles(ws: Workspace, sp: Sprites) -> dict:
    """Tiles das peças dinâmicas para a prévia (regras do montador 0x8001A540):
    acabamento = tab[time] + (t & 7); número N: t & 7 < 4 -> 0x338 + 4*(N-1) + (t & 7),
    senão 0x38C + (t & 7). Tudo na página 0 da folha."""
    exe = ws.read_original(EXE_NAME)
    tab = list(struct.unpack_from("<42H", exe, _exe_off(TRIM_TABLE)))
    trim = {str(v): base64.b64encode(b"".join(_tile_px(sp, v + k) for k in range(8))).decode()
            for v in sorted(set(tab)) if v}
    n = PREVIEW_NUMBER
    num = b"".join(_tile_px(sp, 0x338 + 4 * (n - 1) + k if k < 4 else 0x38C + k) for k in range(6))
    return {"trim_tab": tab, "trim": trim, "num": base64.b64encode(num).decode(), "number": n}


def sprite_data(ws: Workspace) -> dict:
    """Todos os quadros com uniforme, prontos para a prévia (cacheado)."""
    an = _analyse(ws)
    with _LOCK:
        if "data" not in _CACHE:
            sp, pagemap, by_addr = an["sp"], an["pagemap"], an["by_addr"]
            enc = {id(m): dict(encode_frame(m, pagemap), addr=m["addr"]) for m in an["maps"]}
            out = list(enc.values())
            by_addr = {a: enc[id(m)] for a, m in by_addr.items()}
            order = {"frente": 0, "tres_frente": 1, "lado": 2, "tres_costas": 3, "costas": 4}
            out.sort(key=lambda m: (order.get(m["view"], 5), m["addr"]))
            pos = {id(m): i for i, m in enumerate(out)}
            # animações para os bonecos grandes: a 1a sequência longa de frente e de costas
            anims = {}
            for name, seq in sp.seqs:
                if name in ("frente", "costas") and name not in anims and len(seq) >= 4:
                    ids = [pos[id(by_addr[a])] for a in seq if a in by_addr]
                    if len(ids) >= 4:
                        anims[name] = ids
            _CACHE["data"] = {"frames": out, "anims": anims, "turn": _turn(sp, by_addr, pos),
                              "template": template_info(an), "dyn": _dyn_tiles(ws, sp)}
        return _CACHE["data"]


# ---- estampa: pacote de texturas HD (psxrecomp / formato DuckStation) ------------------
# Cada página de sprite vira até três substituições "texpage" P4: linhas 0-119, 120-127 e
# 128-255. A faixa do meio é separada porque o jogo pode reescrevê-la nas páginas 12-15 da
# VRAM, e o hash da origem precisa bater com a VRAM: assim só ela volta ao original. Sem
# ela, a camisa de 70 quadros (peças nas linhas 112-127) ficava sem o desenho. A identidade junta o hash XXH3 dos pixels da folha
# e o hash das 16 cores da CLUT do time, então a estampa só aparece quando as cores
# salvas no mod estão ativas no jogo.
GAME_ID = "SLES-00511"
HD_RECTS = ((0, 120), (120, 8), (128, 128))
# No cara ou coroa o jogo põe paletas nas linhas 240-255 da página 5 da folha (a dos
# capitães), e a área (128, 128) deixa de bater. Esta para antes delas.
TOSS_RECT = (5, 128, 112)
GROUP_SLOTS = {"camisa": (0, 1, 2), "calcao": (3, 4, 5), "meiao": (6, 7, 7)}


def _hex_rgb(h: str) -> tuple[int, int, int]:
    return int(h[1:3], 16), int(h[3:5], 16), int(h[5:7], 16)


def _c15_rgb(c: int) -> tuple[int, int, int]:
    return tuple(round(((c >> s) & 31) * 255 / 31) for s in (0, 5, 10))


def kit_color(painted: str, part_code: int, shade: int, colors: list[str]) -> tuple[int, int, int]:
    """Cor final de um pixel de uniforme. Se a pintura usa a cor clara de uma peça do
    jogo, saem os tons exatos do jogo; senão a cor é escurecida pelas proporções médias."""
    p15 = hex_to_rgb15(painted)
    for g, slots in GROUP_SLOTS.items():
        if hex_to_rgb15(colors[slots[2]]) == p15:
            return _c15_rgb(hex_to_rgb15(colors[slots[shade]]))
    g = "camisa" if part_code == 1 else "calcao" if part_code == 2 else "meiao"
    f = SHADE_FACTORS[g][shade]
    return tuple(min(255, round(v * f)) for v in _hex_rgb(painted))


def design_cluts(ws: Workspace, mod: str, design: dict) -> list[list[int]]:
    data = ws.read_effective(mod, KIT_FILES[0])
    return [_clut(data, design["team"], col) for col in KIT_COLS[int(design["tipo"])]]


def hd_images(ws: Workspace, mod: str, design: dict) -> list[tuple[str, int, bytes]]:
    """(nome do arquivo, altura, RGBA) de todas as substituições de um uniforme salvo."""
    from . import cobrador
    cluts = design_cluts(ws, mod, design)
    front, back = upgrade_design(design["frente"]), upgrade_design(design["costas"])
    return hd_images_clut(ws, cluts, design["colors"], [front, back]) + \
        cobrador.hd_images(ws, cluts[0], design["colors"], back)


def valid_design(D) -> bool:
    """Pintura de uma vista: TPL_H linhas x TPL_W, cor #rrggbb dentro do molde e nada fora dele."""
    if not isinstance(D, list) or len(D) != TPL_H:
        return False
    for y, row in enumerate(D):
        if not isinstance(row, list) or len(row) != TPL_W:
            return False
        for x, c in enumerate(row):
            if MASK[y][x]:
                if not (isinstance(c, str) and len(c) == 7 and c[0] == "#"):
                    return False
                try:
                    int(c[1:], 16)
                except ValueError:
                    return False
            elif c is not None:
                return False
    return True


MIRROR_IDX = 14      # índice que diferencia a paleta dos jogadores espelhados


def mirror_clut(clut: list[int]) -> list[int]:
    """Paleta usada pelo plugin iss.times nos jogadores que o jogo espelha: igual à do
    time, menos o bit mais baixo do vermelho do índice 14."""
    out = list(clut)
    out[MIRROR_IDX] = (out[MIRROR_IDX] ^ 1) or 0x8000
    return out


def hd_images_clut(ws: Workspace, cluts: list[list[int]], colors: list[str],
                   D: list) -> list[tuple[str, int, bytes]]:
    """Substituições de um uniforme para cada CLUT dada (uma por variação de pele), com
    as 8 cores ``colors`` e a pintura ``D`` = [frente, costas]. Cada CLUT sai duas vezes:
    a normal e a dos jogadores espelhados (``mirror_clut``), com o desenho invertido para
    ficar no lado certo depois que o jogo espelha o quadro."""
    regions, keys = _hd_regions(ws)
    out = []
    for clut, mirrored in [(c, m) for c in cluts for m in (False, True)]:
        pal_hash = hex16(struct.pack("<16H", *(mirror_clut(clut) if mirrored else clut)))
        table = []                      # cor RGBA de cada tipo de pixel
        for k in keys:
            if isinstance(k, int):      # fora do uniforme: a cor do jogo
                table.append(bytes((*_c15_rgb(clut[k]), 255)) if k else bytes(4))
                continue
            v, tx, ty, shade = k
            if mirrored:
                tx = TPL_W - 1 - tx
            table.append(bytes((*kit_color(D[v][ty][tx], MASK[ty][tx], shade, colors), 255)))
        for src_hash, y0, h, cells in regions:
            name = f"texpage-P4-{src_hash}-{pal_hash}-64x256-0-{y0}-256x{h}-P0-15.png"
            out.append((name, h, b"".join([table[c] for c in cells])))
    return out


def _hd_regions(ws: Workspace):
    """Áreas da folha que viram texturas HD: [(hash da origem, y, altura, tipo de cada
    pixel)] e a lista de tipos: índice da paleta (0 = transparente) ou, nos pixels de
    uniforme, (vista, tx, ty, tom). É igual para todos os times, então fica guardada."""
    an = _analyse(ws)
    with _LOCK:
        if "hd" not in _CACHE:
            sp, pm = an["sp"], an["pagemap"]
            keys, ids, regions = list(range(16)), {}, []
            used = {(page, y0) for page, _, v in pm for y0, h in HD_RECTS if y0 <= v < y0 + h}
            for page in sorted({k[0] for k in pm}):
                for y0, h in HD_RECTS + ((TOSS_RECT[1:],) if page == TOSS_RECT[0] else ()):
                    base = page * 32768 + y0 * 128
                    src = sp.sheet[base:base + h * 128]
                    if (page, y0) not in used or len(src) < h * 128:
                        continue
                    cells = []
                    for v in range(y0, y0 + h):
                        row = (page * 256 + v) * 256
                        for u in range(256):
                            i = sp.px[row + u]
                            t = pm.get((page, u, v)) if i in SHADE else None
                            if t:
                                k = (0 if t[0] == "f" else 1, t[1], t[2], SHADE[i])
                                if k not in ids:
                                    ids[k] = len(keys)
                                    keys.append(k)
                                i = ids[k]
                            cells.append(i)
                    regions.append((hex16(src), y0, h, cells))
            _CACHE["hd"] = (regions, keys)
        return _CACHE["hd"]


def hd_dir(game_dir: str, package_id: str) -> str:
    import os
    return os.path.join(game_dir, "mods", "texture-packs", GAME_ID, "replacements", "modkit", package_id)


MIRROR_LIST = "espelho.pal"      # paletas (32 bytes cada) com estampa neste pacote


def write_mirror_list(game_dir: str) -> int:
    """Junta as paletas de todos os pacotes de estampas em <port>/times/espelho.bin: o
    plugin iss.times só separa os jogadores espelhados das paletas listadas ali."""
    import os
    base = os.path.dirname(hd_dir(game_dir, "x"))
    pals: list[bytes] = []
    for n in sorted(os.listdir(base)) if os.path.isdir(base) else []:
        p = os.path.join(base, n, MIRROR_LIST)
        if os.path.isfile(p):
            with open(p, "rb") as f:
                raw = f.read()
            pals += [raw[i:i + 32] for i in range(0, len(raw) - 31, 32)]
    pals = list(dict.fromkeys(pals))[:1024]
    out = os.path.join(game_dir, "times", "espelho.bin")
    if not pals:
        if os.path.isfile(out):
            os.remove(out)
        return 0
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "wb") as f:
        f.write(b"ISSESP01" + struct.pack("<I", len(pals)) + b"".join(pals))
    return len(pals)


def write_prints(ws: Workspace, game_dir: str, package_id: str, jobs) -> dict:
    """Grava as estampas no pacote de texturas do port, numa pasta só deste pacote
    (apagada e refeita a cada vez). ``jobs`` = [(nome do slot, CLUTs, função -> imagens)]."""
    import os
    import shutil
    from . import png
    root = hd_dir(game_dir, package_id)
    if os.path.isdir(root):
        shutil.rmtree(root)
    seen, warnings, slots, n = {}, [], [], 0
    pals: list[bytes] = []
    for slot, cluts, make in jobs:
        pals += [struct.pack("<16H", *c) for c in cluts]
        for name, h, rgba in make():
            if name in seen:
                if seen[name] != slot:
                    warnings.append(f"{slot} tem as mesmas cores de {seen[name]}: a estampa de {seen[name]} vale para os dois.")
                continue
            seen[name] = slot
            os.makedirs(root, exist_ok=True)
            with open(os.path.join(root, name), "wb") as f:
                f.write(png.write_rgba(256, h, rgba))
            n += 1
        slots.append(slot)
    if n:
        with open(os.path.join(root, MIRROR_LIST), "wb") as f:
            f.write(b"".join(pals))
    write_mirror_list(game_dir)
    return {"files": n, "dir": root, "slots": slots, "warnings": sorted(set(warnings))}


def install_hd(ws: Workspace, mod: str, game_dir: str, package_id: str) -> dict:
    """Grava as estampas dos uniformes do mod no pacote de texturas do port."""
    jobs = []
    for d in designs(ws, mod).values():
        if "frente" not in d or "team" not in d:
            continue
        jobs.append((f"{TEAMS[d['team']][1]} — uniforme {d['tipo']}", design_cluts(ws, mod, d), lambda d=d: hd_images(ws, mod, d)))
    return write_prints(ws, game_dir, package_id, jobs)
