"""Cobrador da disputa de pênaltis.

Na disputa o jogo desenha o cobrador com outros sprites, de costas e com pouco mais do
dobro do tamanho: folha ``PK/PK_S.DAT`` (4 bpp), 34 quadros apontados pela tabela em
0x80126D64 e paletas próprias, uma por peça (camisa, calção, meião, pele, cabelo e número),
nas linhas 240-243 da VRAM (2 x time + uniforme). As paletas vêm prontas do disco para as
seleções originais, então um time editado aparecia com as cores antigas.

O plugin iss.times refaz essas paletas a partir da linha de cores do time. Aqui a mesma
conta é feita para saber o hash da paleta, e a estampa do molde (as costas) vira texturas
HD da folha do cobrador. As tabelas ``*_W`` têm de ser iguais às do plugin (PK_*_W).
"""
from __future__ import annotations

import struct
from collections import Counter

from . import kits
from .workspace import EXE_NAME, Workspace
from .xxh3 import hex16

SHEET = "PK/PK_S.DAT"
TABLE, N_FRAMES = 0x80126D64, 34
SCALE = 2.2                              # tamanho em relação ao jogador do campo
COLS = {8: "camisa", 10: "calcao", 12: "meiao"}     # coluna da paleta de cada peça
# páginas do tile -> (início na folha, linhas); a folha é guardada em blocos de 128x128
# pixels (0x2000 bytes): esquerda, direita, esquerda de baixo, direita de baixo
PAGES = {0: (0, 256), 3: (0x10000, 128)}

# Cada índice da paleta é uma mistura (em 1/64) dos tons escuro, médio e claro da peça.
# A soma abaixo de 64 escurece. Camisa: 1-11 camisa, 12-15 gola e punhos (tons do calção).
SHIRT_W = ((40, 0, 0), (46, 0, 0), (52, 0, 0), (58, 0, 0), (64, 0, 0), (43, 21, 0), (21, 43, 0),
           (0, 64, 0), (0, 43, 21), (0, 21, 43), (0, 0, 64))
TRIM_W = ((44, 0, 0), (54, 0, 0), (64, 0, 0), (0, 64, 0))
SHORTS_W = ((26, 0, 0), (32, 0, 0), (44, 0, 0), (54, 0, 0), (64, 0, 0), (51, 13, 0), (38, 26, 0), (26, 38, 0),
            (13, 51, 0), (0, 64, 0), (0, 51, 13), (0, 38, 26), (0, 26, 38), (0, 13, 51), (0, 0, 64))
SOCKS_W = ((40, 0, 0), (46, 0, 0), (52, 0, 0), (58, 0, 0), (64, 0, 0), (48, 0, 16), (32, 0, 32),
           (16, 0, 48), (0, 0, 64), (0, 0, 64))
BAND_W = ((54, 0, 0), (64, 0, 0), (0, 64, 0), (0, 32, 32), (0, 0, 64))      # faixa do meião: camisa


def _mix(w, tones) -> int:
    out = 0
    for s in (0, 5, 10):
        out |= min(31, (sum(k * (c >> s & 31) for k, c in zip(w, tones)) + 32) >> 6) << s
    return out or 0x8000                 # 0 seria transparente


def cluts(kit: list[int]) -> dict[int, list[int]]:
    """Paletas da camisa, do calção e do meião a partir de uma coluna de uniforme da linha
    do time (índices 7-14)."""
    shirt, shorts, socks = kit[7:10], kit[10:13], (kit[13], kit[13], kit[14])
    return {8: [0] + [_mix(w, shirt) for w in SHIRT_W] + [_mix(w, shorts) for w in TRIM_W],
            10: [0] + [_mix(w, shorts) for w in SHORTS_W],
            12: [0] + [_mix(w, socks) for w in SOCKS_W] + [_mix(w, shirt) for w in BAND_W]}


WEIGHTS = {8: SHIRT_W + TRIM_W, 10: SHORTS_W, 12: SOCKS_W + BAND_W}


def _page(sheet: bytes, page: int) -> bytes:
    """A página como fica na VRAM: linhas de 128 bytes."""
    off, rows = PAGES[page]
    out = []
    for y in range(rows):
        o = off + (y // 128) * 0x4000 + (y % 128) * 64
        out += [sheet[o:o + 64], sheet[o + 0x2000:o + 0x2040]]
    return b"".join(out)


def _parts(exe: bytes, addr: int):
    o = kits._exe_off(addr)
    n, o, hi, parts = exe[o], o + 1, 0, []
    for _ in range(n):
        f = exe[o]
        dx, dy = struct.unpack_from("bb", exe, o + 1)
        lo = exe[o + 3]
        o += 4
        if not f & 0x20:
            hi = exe[o] << 8
            o += 1
        parts.append((f, dx, dy, lo | hi))
    return parts


def compose(px: dict, parts) -> dict:
    """(x, y) -> (coluna da paleta, índice, (página, u, v)); a primeira peça fica por cima."""
    out: dict = {}
    for f, dx, dy, t in parts:
        page, u, v = kits.Sprites.where(t, 0, 0)
        size = 16 if f & 0x10 else 8
        for j in range(size):
            for i in range(size):
                src = (page, u + i, v + j)
                idx = px[page][(v + j) * 256 + u + i]
                if idx:
                    out.setdefault((dx + i, dy + j), (f & 15, idx, src))
    return out


def _small_class(col: int, idx: int) -> int:
    """Índice que o mapeador dos quadros do campo espera para este pixel."""
    if col == 8:
        return 8 if idx < 12 else 11
    if col == 10:
        return 11
    if col == 12:
        return 14 if idx < 11 else 8
    if col == 14:
        return 1 if 7 <= idx <= 12 else 0
    return 2


def map_frame(big: dict) -> dict:
    """Pixel da folha -> pixel do molde (tx, ty), nas costas, para as peças do uniforme."""
    votes: dict = {}
    for (x, y), (col, idx, _) in big.items():
        c = _small_class(col, idx)
        if c:
            votes.setdefault((int(x // SCALE), int(y // SCALE)), Counter())[c] += 1
    img = {p: c.most_common(1)[0][0] for p, c in votes.items() if sum(c.values()) >= 2}
    kit, _ = kits._map_body(img, "costas")
    near = sorted(((i, j) for i in range(-3, 4) for j in range(-3, 4)), key=lambda d: d[0] ** 2 + d[1] ** 2)
    out = {}
    for (x, y), (col, _, src) in big.items():
        if col not in COLS:
            continue
        want = (1,) if col == 8 else (2,) if col == 10 else (3, 4)
        fx, fy = x / SCALE, y / SCALE
        cells = sorted(near, key=lambda d: (int(fx // 1) + d[0] + .5 - fx) ** 2 + (int(fy // 1) + d[1] + .5 - fy) ** 2)
        for i, j in cells:
            t = kit.get((int(fx // 1) + i, int(fy // 1) + j))
            if t and kits.MASK[t[2]][t[1]] in want:
                out[src] = (t[1], t[2])
                break
    return out


def analyse(ws: Workspace) -> dict:
    """Folha decodificada, quadros e o mapa (página, u, v) -> (tx, ty). É do disco original,
    então vale para todos os times."""
    with kits._LOCK:
        if "cobrador" not in kits._CACHE:
            sheet, exe = ws.read_original(SHEET), ws.read_original(EXE_NAME)
            raw = {page: _page(sheet, page) for page in PAGES}
            px = {page: bytes(n for b in r for n in (b & 15, b >> 4)).ljust(65536, b"\0") for page, r in raw.items()}
            frames = [_parts(exe, struct.unpack_from("<I", exe, kits._exe_off(TABLE + 4 * i))[0])
                      for i in range(N_FRAMES)]
            votes: dict = {}
            col_of: dict = {}
            for parts in frames:
                big = compose(px, parts)
                for col, _, src in big.values():
                    col_of.setdefault(src, col)
                for src, t in map_frame(big).items():
                    votes.setdefault(src, Counter())[t] += 1
            pm = {src: c.most_common(1)[0][0] for src, c in votes.items()}
            kits._CACHE["cobrador"] = {"hash": {page: hex16(r) for page, r in raw.items()}, "px": px, "frames": frames, 
                                         "map": pm, "col": col_of}
        return kits._CACHE["cobrador"]


def hd_images(ws: Workspace, kit: list[int], colors: list[str], back: list) -> list[tuple[str, int, bytes]]:
    """Texturas do cobrador para um uniforme: ``kit`` = coluna de uniforme da linha do
    time, ``colors`` = as 8 cores, ``back`` = pintura das costas."""
    an = analyse(ws)
    tones: dict = {}

    def color(col: int, idx: int, t) -> bytes:
        k = (col, idx, t)
        if k not in tones:
            tx, ty = t
            part = kits.MASK[ty][tx]
            three = [kits.kit_color(back[ty][tx], part, s, colors) for s in (0, 1, 2)]
            w = WEIGHTS[col][idx - 1]
            tones[k] = bytes(min(255, (sum(a * c[n] for a, c in zip(w, three)) + 32) >> 6)
                             for n in range(3)) + b"\xff"
        return tones[k]

    out = []
    pals = cluts(kit)
    for col, clut in pals.items():
        pal_hash = hex16(struct.pack("<16H", *clut))
        flat = [bytes(4)] + [bytes((*kits._c15_rgb(c), 255)) for c in clut[1:]]
        for page, (_, rows) in PAGES.items():
            px, cells, used = an["px"][page], [], False
            for v in range(rows):
                for u in range(256):
                    i = px[v * 256 + u]
                    t = an["map"].get((page, u, v)) if i and an["col"].get((page, u, v)) == col else None
                    used = used or t is not None
                    cells.append(color(col, i, t) if t else flat[i])
            if used:
                out.append((f"texpage-P4-{an['hash'][page]}-{pal_hash}-64x256-0-0-256x{rows}-P0-15.png", rows, b"".join(cells)))
    return out
