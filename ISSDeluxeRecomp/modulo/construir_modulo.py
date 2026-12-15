#!/usr/bin/env python3
"""Compila o C gerado do jogo num módulo (issd_jogo.dll / issd_jogo.so) com o tcc.

O executável do port já vem compilado. O código do jogo é gerado do disco do jogador
(psxrecomp_cli.py generate) e compilado aqui, em 1 a 3 minutos e com ~60 MB de memória
por compilação. O executável carrega o módulo ao abrir (iss_modulo_dispatch.c).

Uso:
  python construir_modulo.py --runtime <build-release> --gerado <generated>

Lê de <build-release>/modulo/ (escritos pelo CMake ao montar o executável):
  defines.txt   as definições de compilação do runtime (uma por linha)
  abi.txt       a identidade do runtime; vai gravada no módulo
  profile.h     o perfil de execução (PSX_EXECUTION_PROFILE_CONFIG)
  include/      cópia dos cabeçalhos do runtime (se ausente, usa --include)

Imprime "[n/m] arquivo" a cada parte, no formato que os instaladores já leem.

Com --verificar <disco.cue>, abre o jogo sem janela por alguns segundos depois de montar
o módulo e só termina com sucesso se o código do jogo rodar (ISS_MODULO_VERIFICA, em
iss_modulo_dispatch.c). Ao lado do módulo fica <módulo>.abi, com a identidade do runtime
para o qual ele foi montado (ou o texto de --carimbo: o instalador junta a versão do
port, para refazer o módulo a cada atualização): o instalador usa esse arquivo para não
refazer o que já está pronto.

Códigos de saída: 0 certo; 1 erro ao compilar ou montar; 5 o módulo montou, mas o
jogo não rodou com ele.
"""
import argparse
import concurrent.futures
import os
import re
import shutil
import subprocess
import sys
import time

AQUI = os.path.dirname(os.path.abspath(__file__))
WINDOWS = os.name == "nt"
NOME_MODULO = "issd_jogo.dll" if WINDOWS else "issd_jogo.so"

# O tcc 0.9.27 não tem __builtin_ctz (mesmo ajuste dos overlays, compile_overlays.py).
SHIM_TCC = """\
#ifdef __TINYC__
static inline unsigned iss_tcc_ctz(unsigned v) {
    unsigned b = 0u;
    while (((v >> b) & 1u) == 0u) ++b;
    return b;
}
#define __builtin_ctz(v) iss_tcc_ctz((unsigned)(v))
#endif
"""


def falha(*linhas):
    print("[X] " + linhas[0], file=sys.stderr)
    for l in linhas[1:]:
        print("    " + l, file=sys.stderr)
    sys.exit(1)


def ler_simbolos():
    """Nomes de ISS_MODULO_DADOS e ISS_MODULO_FUNCOES, na ordem de iss_modulo.h."""
    texto = open(os.path.join(AQUI, "iss_modulo.h"), encoding="utf-8").read()
    nomes = []
    for lista in ("ISS_MODULO_DADOS", "ISS_MODULO_FUNCOES"):
        m = re.search(r"#define %s\(X\)((?:[^\n]*\\\n)*[^\n]*)" % lista, texto)
        if not m:
            falha("iss_modulo.h sem a lista %s" % lista)
        nomes += re.findall(r"X\((\w+)\)", m.group(1))
    return nomes


def achar_tcc(runtime, pedido):
    if pedido:
        return pedido
    exe = "tcc.exe" if WINDOWS else "tcc"
    for c in (os.path.join(runtime, "overlay_toolchain", "tcc", exe),
              os.path.join(runtime, "tcc", exe)):
        if os.path.isfile(c):
            return c
    falha("Não achei o tcc em %s" % os.path.join(runtime, "overlay_toolchain", "tcc"),
          "O pacote está incompleto. Baixe e extraia de novo.")


def args_do_pacote(tcc):
    """O tcc do pacote Linux é montado da fonte e só enxerga a própria pasta
    (cabeçalhos dele + os do musl). Mesma regra de compile_overlays._tcc_bundle_args."""
    d = os.path.dirname(os.path.abspath(tcc))
    libc_inc = os.path.join(d, "libc-include")
    libtcc1 = os.path.join(d, "libtcc1.a")
    if not (os.path.isdir(libc_inc) and os.path.isfile(libtcc1)):
        return [], []
    comp = ["-B" + d, "-nostdinc", "-isystem", os.path.join(d, "include"), "-isystem", libc_inc]
    liga = ["-B" + d, "-nostdlib", libtcc1]
    return comp, liga


def sem_bom(origem, destino):
    """Copia os cabeçalhos tirando a BOM UTF-8, que o tcc 0.9.27 não pula."""
    os.makedirs(destino, exist_ok=True)
    for nome in os.listdir(origem):
        if not nome.endswith((".h", ".inc")):
            continue
        dados = open(os.path.join(origem, nome), "rb").read()
        if dados[:3] == b"\xef\xbb\xbf":
            dados = dados[3:]
        with open(os.path.join(destino, nome), "wb") as f:
            f.write(dados)
    return destino


def verificar(runtime, modulo, cue):
    """Roda o jogo sem janela até o código do módulo ter sido chamado 300 mil vezes."""
    exe = os.path.join(runtime, "ISSDeluxe_Recompiled" + (".exe" if WINDOWS else ""))
    if not os.path.isfile(exe):
        falha("Não achei o executável do jogo: %s" % exe)
    marca = "modulo_verifica.txt"   # relativo à pasta do executável (cwd)
    env = dict(os.environ, ISS_MODULO_VERIFICA="300000", ISS_MODULO_VERIFICA_ARQ=marca, PSX_DEV_INPUT="0")
    # O lugar padrão o executável acha sozinho; passar o caminho pelo ambiente estragaria
    # os acentos no Windows (ex.: C:\Users\João).
    if os.path.normcase(modulo) != os.path.normcase(os.path.join(runtime, NOME_MODULO)):
        env["ISS_MODULO"] = modulo
    else:
        env.pop("ISS_MODULO", None)
    marca = os.path.join(runtime, marca)
    try:
        os.remove(marca)
    except OSError:
        pass
    print("Conferindo o módulo: abrindo o jogo sem janela por alguns segundos...", flush=True)
    try:
        r = subprocess.run([exe, "--headless", "--no-launcher", "--disc", cue], cwd=runtime, env=env,
                           capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=240)
        saida, codigo = (r.stdout or "") + (r.stderr or ""), r.returncode
    except subprocess.TimeoutExpired as e:
        saida = "o jogo não respondeu em 4 minutos"
        codigo = -1
        for parte in (e.stdout, e.stderr):
            if parte:
                saida += "\n" + (parte if isinstance(parte, str) else parte.decode("utf-8", "replace"))
    except OSError as e:
        saida, codigo = "não consegui abrir o executável: %s" % e, -1
    try:
        saida += "\n" + open(marca, encoding="utf-8", errors="replace").read()
        os.remove(marca)
    except OSError:
        pass
    ok = [l for l in saida.splitlines() if "ISS_MODULO_VERIFICA OK" in l]
    if codigo == 0 and ok:
        print("  " + ok[0].strip(), flush=True)
        return
    print("[X] O jogo não rodou com o módulo montado pelo tcc (código %s)." % codigo, file=sys.stderr)
    for l in saida.splitlines()[-12:]:
        print("    " + l, file=sys.stderr)
    sys.exit(5)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--runtime", required=True, help="pasta do executável (build-release)")
    ap.add_argument("--gerado", required=True, help="pasta do C gerado (generated)")
    ap.add_argument("--saida", help="arquivo do módulo (padrão: <runtime>/%s)" % NOME_MODULO)
    ap.add_argument("--trabalho", help="pasta dos objetos (padrão: <runtime>/modulo/obj)")
    ap.add_argument("--include", action="append", default=[], help="pasta extra de cabeçalhos")
    ap.add_argument("--tcc", help="caminho do tcc")
    ap.add_argument("--jobs", type=int, default=0, help="compilações em paralelo")
    ap.add_argument("--manter-objetos", action="store_true")
    ap.add_argument("--verificar", metavar="CUE", help="confere o módulo abrindo o jogo com este disco")
    ap.add_argument("--carimbo", help="texto gravado em <módulo>.abi (padrão: a identidade do runtime)")
    ap.add_argument("--so-verificar", action="store_true", help="não monta: só confere o módulo que já existe")
    a = ap.parse_args()

    runtime = os.path.abspath(a.runtime)
    gerado = os.path.abspath(a.gerado)
    info = os.path.join(runtime, "modulo")
    saida = os.path.abspath(a.saida or os.path.join(runtime, NOME_MODULO))
    if a.so_verificar:
        if not a.verificar:
            falha("--so-verificar precisa de --verificar <disco.cue>")
        verificar(runtime, saida, os.path.abspath(a.verificar))
        return
    trab = os.path.abspath(a.trabalho or os.path.join(info, "obj"))
    for arq in ("defines.txt", "abi.txt", "profile.h"):
        if not os.path.isfile(os.path.join(info, arq)):
            falha("Falta %s" % os.path.join(info, arq),
                  "Este executável não foi montado para o módulo do jogo (ISS_GAME_MODULE=ON).")
    tcc = achar_tcc(runtime, a.tcc)
    comp_pacote, liga_pacote = args_do_pacote(tcc)

    fontes = sorted(f for f in os.listdir(gerado) if f.endswith(".c"))
    if not any(f.endswith("_dispatch.c") for f in fontes):
        falha("Não achei o C gerado em %s" % gerado, "Rode antes a etapa que traduz o jogo.")

    shutil.rmtree(trab, ignore_errors=True)
    os.makedirs(trab)
    abi = open(os.path.join(info, "abi.txt"), encoding="utf-8").read().strip()
    defines = [l for l in open(os.path.join(info, "defines.txt"), encoding="utf-8").read().splitlines()
               if l.strip() and not l.startswith(("PSX_EXECUTION_PROFILE_CONFIG=", "ISS_MODULO_"))]
    perfil = os.path.join(info, "profile.h").replace("\\", "/")
    defines.append('PSX_EXECUTION_PROFILE_CONFIG="%s"' % perfil)
    if "NDEBUG" not in defines:
        defines.append("NDEBUG")   # vem de CMAKE_C_FLAGS_RELEASE, fora da lista do alvo

    incs = [os.path.join(info, "include")] if os.path.isdir(os.path.join(info, "include")) else []
    incs += a.include
    if not incs:
        falha("Sem cabeçalhos do runtime: falta %s" % os.path.join(info, "include"))
    incs = [sem_bom(d, os.path.join(trab, "inc%d" % n)) for n, d in enumerate(incs)]
    incs.append(sem_bom(gerado, os.path.join(trab, "inc_gerado")))

    # Cada símbolo do runtime vira um ponteiro preenchido pelo executável.
    redir = os.path.join(trab, "iss_modulo_redir.h")
    with open(redir, "w", encoding="utf-8", newline="\n") as f:
        f.write("/* Gerado por construir_modulo.py. */\n" + SHIM_TCC)
        for nome in ler_simbolos():
            f.write("#define %s (*iss_p_%s)\n" % (nome, nome))

    base = [tcc] + comp_pacote + ["-c"] + ["-D" + d for d in defines] + ["-I" + d for d in incs] + ["-I" + AQUI]
    tarefas = [(os.path.join(gerado, f), os.path.join(trab, f + ".o"), ["-include", redir]) for f in fontes]
    tarefas.append((os.path.join(AQUI, "iss_modulo_cola.c"), os.path.join(trab, "iss_modulo_cola.o"),
                    ['-DISS_MODULO_ABI="%s"' % abi]))

    def compilar(t):
        fonte, obj, extra = t
        try:
            r = subprocess.run(base + extra + [fonte, "-o", obj], capture_output=True, text=True,
                               encoding="utf-8", errors="replace")
        except OSError as e:   # tcc bloqueado (antivírus) ou sem permissão de execução
            return fonte, -1, "não consegui rodar o tcc (%s): %s" % (tcc, e)
        return fonte, r.returncode, (r.stderr or r.stdout or "").strip()

    jobs = a.jobs or min(os.cpu_count() or 2, 8)
    total = len(tarefas) + 1
    t0 = time.time()
    print("Compilando o jogo com o tcc: %d partes, %d por vez" % (len(tarefas), jobs), flush=True)
    with concurrent.futures.ThreadPoolExecutor(jobs) as ex:
        for n, (fonte, rc, msg) in enumerate(ex.map(compilar, tarefas), 1):
            print("[%d/%d] %s" % (n, total, os.path.basename(fonte)), flush=True)
            if rc != 0:
                falha("O tcc não conseguiu compilar %s:" % os.path.basename(fonte), *msg.splitlines()[-15:])

    # Nome provisório com a mesma extensão: no Windows o tcc grava esse nome dentro da DLL.
    raiz, ext = os.path.splitext(saida)
    tmp = raiz + ".novo" + ext
    cmd = [tcc, "-shared", "-o", tmp] + [t[1] for t in tarefas] + liga_pacote
    # A linha de comando com centenas de objetos passa do limite do Windows: vai num arquivo.
    resp = os.path.join(trab, "objetos.rsp")
    with open(resp, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join('"%s"' % c.replace("\\", "/") for c in cmd[1:]))
    try:
        r = subprocess.run([tcc, "@" + resp], capture_output=True, text=True, encoding="utf-8", errors="replace")
    except OSError as e:
        falha("Não consegui rodar o tcc (%s): %s" % (tcc, e))
    if r.returncode != 0 or not os.path.isfile(tmp):
        falha("O tcc não conseguiu montar o módulo do jogo:", *(r.stderr or r.stdout or "").splitlines()[-15:])
    try:
        os.remove(saida + ".abi")   # só volta a existir com o módulo novo conferido
    except OSError:
        pass
    os.replace(tmp, saida)
    try:
        os.remove(raiz + ".novo.def")   # lista de exportações que o tcc do Windows deixa ao lado
    except OSError:
        pass
    print("[%d/%d] %s" % (total, total, os.path.basename(saida)), flush=True)
    if not a.manter_objetos:
        shutil.rmtree(trab, ignore_errors=True)
    if a.verificar:
        verificar(runtime, saida, os.path.abspath(a.verificar))
    with open(saida + ".abi", "w", encoding="utf-8", newline="\n") as f:
        f.write((a.carimbo or abi) + "\n")
    print("Módulo do jogo pronto em %.0f s: %s (%.0f MB)"
          % (time.time() - t0, saida, os.path.getsize(saida) / 1048576.0), flush=True)


if __name__ == "__main__":
    main()
