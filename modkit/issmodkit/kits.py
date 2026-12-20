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
            reach[0 if side == "f" else 1][ty][tx] = 1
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


def _pointers(exe: bytes, lo: int, hi: int) -> dict[int, list[int]]:
    out: dict[int, list[int]] = {}
    words = struct.unpack_from(f"<{(len(exe) - EXE_HEADER) // 4}I", exe, EXE_HEADER)
    for k, v in enumerate(words):
        if lo <= v < hi:
            out.setdefault(v, []).append(EXE_LOAD + 4 * k)
    return out


def _views(exe: bytes, frames: set[int]) -> dict[int, str]:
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
            if not p or not all(-64 <= dx < 64 and -96 <= dy < 64 for _, dx, dy, _ in p):
                continue
            if not any(f & 15 == 8 and tile < 0x6000 for f, _, _, tile in p):
                continue  # só quadros com corpo de jogador
            frames[a] = p
        self.frames = frames
        self.views, self.seqs, self.groups = _views(exe, set(frames))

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


def _split_sleeves(shirt: set, view: str):
    """Separa tronco e mangas. O tronco é a faixa de colunas que a camisa ocupa na metade
    de baixo (abaixo das axilas); o que sai dela para os lados são as mangas. De perfil a
    manga fica por cima do tronco e não dá para separar."""
    if not shirt or view == "lado":
        return shirt, set(), set()
    _, y0, _, h = _bbox(shirt)
    lows = [y for y in range(y0 + h // 2, y0 + h)]
    lefts, rights = [], []
    for y in lows:
        xs = [p[0] for p in shirt if p[1] == y]
        if xs:
            lefts.append(min(xs))
            rights.append(max(xs))
    if not lefts:
        return shirt, set(), set()
    lefts.sort()
    rights.sort()
    tx0, tx1 = lefts[len(lefts) // 2], rights[len(rights) // 2]
    torso = {p for p in shirt if tx0 <= p[0] <= tx1}
    left = {p for p in shirt if p[0] < tx0}
    right = {p for p in shirt if p[0] > tx1}
    # pedaços soltos e pequenos demais ficam no tronco
    for side in (left, right):
        if len(side) < 3:
            torso |= side
            side.clear()
    return torso, left, right


def _sleeve_coords(pts: set, torso: set, outward: int) -> dict:
    """Coordenadas de cada pixel de uma manga no molde horizontal: ``along`` (0 = ombro,
    1 = punho) e ``across`` (0 = lado de fora do braço, em cima no molde). ``outward`` =
    -1 para a manga da esquerda da imagem, +1 para a da direita."""
    if torso:
        tx = sum(p[0] for p in torso) / len(torso)
        ty = min(p[1] for p in torso)
    else:
        tx, ty = sum(p[0] for p in pts) / len(pts), min(p[1] for p in pts)
    # ombro = pixel da manga mais perto do alto do tronco
    sx, sy = min(pts, key=lambda p: (p[0] - tx) ** 2 * 0.25 + (p[1] - ty) ** 2 + abs(p[0] - tx))
    far = max(pts, key=lambda p: (p[0] - sx) ** 2 + (p[1] - sy) ** 2)
    dx, dy = far[0] - sx, far[1] - sy
    n = (dx * dx + dy * dy) ** 0.5
    if n < 1:
        dx, dy, n = 0.0, 1.0, 1.0
    dx, dy = dx / n, dy / n
    px, py = -dy, dx                       # perpendicular; aponta para fora do corpo
    if px * outward < 0 or (abs(px) < 1e-6 and py > 0):
        px, py = -px, -py
    along = {p: (p[0] - sx) * dx + (p[1] - sy) * dy for p in pts}
    across = {p: (p[0] - sx) * px + (p[1] - sy) * py for p in pts}
    a0, a1 = min(along.values()), max(along.values())
    c0, c1 = min(across.values()), max(across.values())
    out = {}
    for p in pts:
        fa = (along[p] - a0 + 0.5) / (a1 - a0 + 1)
        fc = (c1 - across[p] + 0.5) / (c1 - c0 + 1)      # mais para fora = mais em cima
        out[p] = (fa, fc)
    return out


def map_frame(sp: Sprites, parts, view: str | None, train: list | None = None):
    """Mapeamento do quadro: imagem (x,y)->índice, origem na folha e, para cada pixel de
    uniforme, o pixel do molde (vista, tx, ty) que ele mostra. ``trim`` = pixels da
    camisa desenhados com os tons do calção (gola e punhos)."""
    src: dict = {}
    img = sp.compose(parts, src)
    if not img:
        return None
    tone_short = {p for p, i in img.items() if i in SHORTS}
    tone79 = {p for p, i in img.items() if i in SHIRT}
    socks = {p for p, i in img.items() if i in SOCKS}
    # gola e punhos: pedaços pequenos com os tons do calção no alto da camisa (o calção
    # de verdade é a peça grande, embaixo)
    trim, shorts = set(), set()
    if tone79:
        _, sy0, _, sh = _bbox(tone79)
        limit = sy0 + sh * 0.75
        for comp in _components(tone_short):
            cy = sum(p[1] for p in comp) / len(comp)
            (trim if len(comp) <= 8 and cy < limit else shorts).update(comp)
    else:
        shorts = tone_short
    # a faixa no alto do meião usa os tons da camisa: é um pedaço pequeno, abaixo
    # do calção e encostado no meião (em quadros de jogador caído o tronco pode
    # ficar abaixo do calção, por isso o tamanho e o contato contam)
    shirt, ring = set(), set()
    cy_short = sum(p[1] for p in shorts) / len(shorts) if shorts else None
    for comp in _components(tone79):
        cy = sum(p[1] for p in comp) / len(comp)
        touches = any((x + dx, y + dy) in socks for x, y in comp
                      for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)))
        is_ring = touches and len(comp) <= 16 and (cy_short is None or cy > cy_short)
        (ring if is_ring else shirt).update(comp)
    shirt |= trim
    view = view or guess_view(train or [], img)
    side = view in ("frente", "tres_frente", "lado") and "f" or "c"
    kit = {}

    def put(pts, part, squeeze=False):
        if not pts:
            return
        x0, y0, w, h = _bbox(pts)
        for (x, y) in pts:
            fx = (x - x0 + 0.5) / w
            fy = (y - y0 + 0.5) / h
            if squeeze:  # perfil: só o meio do molde aparece
                fx = 0.25 + fx * 0.5
            kit[(x, y)] = (side,) + _to_template(part, fx, fy)

    torso, sl_left, sl_right = _split_sleeves(shirt, view)
    put(torso, "camisa", view == "lado")
    # Mangas: na imagem, a manga da esquerda é a da esquerda do molde de frente; de costas
    # o molde também é visto de trás, então vale o mesmo lado da imagem.
    for pts, part, outward in ((sl_left, "manga_e", -1), (sl_right, "manga_d", 1)):
        if not pts:
            continue
        x0, y0, w, h = PARTS[part]
        for p, (fa, fc) in _sleeve_coords(pts, torso, outward).items():
            # manga da esquerda: ombro na coluna de dentro (x0+w-1), punho na de fora (x0)
            fx = 1 - fa if part == "manga_e" else fa
            kit[p] = (side,) + _to_template(part, fx, fc)
    put(shorts, "calcao", view == "lado")
    legs = socks | ring
    if legs:
        comps = sorted(_components(legs), key=len, reverse=True)
        if len(comps) >= 2 and len(comps[1]) >= 4:
            a, b = comps[0], comps[1]
            for c in comps[2:]:  # pedaços soltos vão para a perna mais próxima
                cx = sum(p[0] for p in c) / len(c)
                ax = sum(p[0] for p in a) / len(a)
                bx = sum(p[0] for p in b) / len(b)
                (a if abs(cx - ax) <= abs(cx - bx) else b).update(c)
            ax = sum(p[0] for p in a) / len(a)
            bx = sum(p[0] for p in b) / len(b)
            left, right = (a, b) if ax <= bx else (b, a)
        else:
            mid = sorted(p[0] for p in legs)[len(legs) // 2]
            left = {p for p in legs if p[0] < mid} or legs
            right = {p for p in legs if p[0] >= mid}
        put(left, "meiao_e")
        put(right, "meiao_d")
    return {"img": img, "src": src, "kit": kit, "view": view, "trim": trim}


def encode_frame(m: dict, pagemap: dict) -> dict:
    """Quadro para a prévia. O uniforme usa o mapa por pixel da folha (o mesmo das
    texturas HD), então a prévia mostra o que o jogo vai desenhar."""
    img, src = m["img"], m["src"]
    x0, y0, w, h = _bbox(img)
    idx = bytearray(w * h)
    kmap = bytearray()
    for (x, y), i in img.items():
        pos = (y - y0) * w + x - x0
        idx[pos] = i
        t = pagemap.get(src[(x, y)]) if i in SHADE else None
        if t:
            vside, tx, ty = t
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
                    for p, t in m["kit"].items():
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
# Cada página de sprite vira duas substituições "texpage" P4 (linhas 0-119 e 128-255: na
# partida o jogo reescreve as linhas 120-127 das páginas 12-15 da VRAM, e o hash da
# origem precisa bater com a VRAM). A identidade junta o hash XXH3 dos pixels da folha
# e o hash das 16 cores da CLUT do time, então a estampa só aparece quando as cores
# salvas no mod estão ativas no jogo.
GAME_ID = "SLES-00511"
HD_RECTS = ((0, 120), (128, 128))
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


def hd_images(ws: Workspace, mod: str, design: dict) -> list[tuple[str, int, bytes]]:
    """(nome do arquivo, altura, RGBA) de todas as substituições de um uniforme salvo."""
    team, tipo = design["team"], int(design["tipo"])
    data = ws.read_effective(mod, KIT_FILES[0])
    cluts = [_clut(data, team, col) for col in KIT_COLS[tipo]]
    return hd_images_clut(ws, cluts, design["colors"],
                          [upgrade_design(design["frente"]), upgrade_design(design["costas"])])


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


def hd_images_clut(ws: Workspace, cluts: list[list[int]], colors: list[str],
                   D: list) -> list[tuple[str, int, bytes]]:
    """Substituições de um uniforme para cada CLUT dada (uma por variação de pele), com
    as 8 cores ``colors`` e a pintura ``D`` = [frente, costas]."""
    an = _analyse(ws)
    sp, pm = an["sp"], an["pagemap"]
    pages = sorted({k[0] for k in pm})
    out = []
    for clut in cluts:
        pal_hash = hex16(struct.pack("<16H", *clut))
        native = [None] + [_c15_rgb(c) for c in clut[1:]]
        for page in pages:
            for y0, h in HD_RECTS:
                if not any(k[0] == page and y0 <= k[2] < y0 + h for k in pm):
                    continue
                base = page * 32768 + y0 * 128
                src = sp.sheet[base:base + h * 128]
                if len(src) < h * 128:
                    continue
                rgba = bytearray(256 * h * 4)
                for v in range(h):
                    row = (page * 256 + y0 + v) * 256
                    for u in range(256):
                        i = sp.px[row + u]
                        if not i:
                            continue
                        t = pm.get((page, u, y0 + v)) if i in SHADE else None
                        if t:
                            side, tx, ty = t
                            c = kit_color(D[0 if side == "f" else 1][ty][tx], MASK[ty][tx], SHADE[i], colors)
                        else:
                            c = native[i]
                        o = (v * 256 + u) * 4
                        rgba[o:o + 4] = bytes((*c, 255))
                name = f"texpage-P4-{hex16(src)}-{pal_hash}-64x256-0-{y0}-256x{h}-P0-15.png"
                out.append((name, h, bytes(rgba)))
    return out


def hd_dir(game_dir: str, package_id: str) -> str:
    import os
    return os.path.join(game_dir, "mods", "texture-packs", GAME_ID, "replacements", "modkit", package_id)


def write_prints(ws: Workspace, game_dir: str, package_id: str, jobs) -> dict:
    """Grava as estampas no pacote de texturas do port, numa pasta só deste pacote
    (apagada e refeita a cada vez). ``jobs`` = [(nome do slot, função -> imagens)]."""
    import os
    import shutil
    from . import png
    root = hd_dir(game_dir, package_id)
    if os.path.isdir(root):
        shutil.rmtree(root)
    seen, warnings, slots, n = {}, [], [], 0
    for slot, make in jobs:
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
    return {"files": n, "dir": root, "slots": slots, "warnings": sorted(set(warnings))}


def install_hd(ws: Workspace, mod: str, game_dir: str, package_id: str) -> dict:
    """Grava as estampas dos uniformes do mod no pacote de texturas do port."""
    jobs = []
    for d in designs(ws, mod).values():
        if "frente" not in d or "team" not in d:
            continue
        jobs.append((f"{TEAMS[d['team']][1]} — uniforme {d['tipo']}", lambda d=d: hd_images(ws, mod, d)))
    return write_prints(ws, game_dir, package_id, jobs)
