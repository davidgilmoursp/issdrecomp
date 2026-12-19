#!/usr/bin/env bash
# Instala o ISS Deluxe Recomp a partir do SEU disco (Linux e macOS).
#
# Uso (dentro da pasta do repositório):
#   bash setup.sh                       usa o disco que estiver na pasta disc/
#   bash setup.sh ~/Downloads/ISS.zip   aceita .zip, .cue, .bin ou a pasta com o .cue + .bin
#
# Opções: --sem-compilar  --sem-modkit  --sem-atalho
#         --otimizado  compila tudo com clang (3 a 15 minutos): o jogo usa uns 30% menos
#                 processador. Indicado para computadores fracos.
#         --sim   instala os programas que faltam sem perguntar (sem terminal, pede a
#                 senha numa janela pelo pkexec; usado pelo instalador gráfico install.sh)
#
# Etapas: confere o computador e o espaço livre, prepara e confere o disco, confere o
# framework, gera o código C do jogo, compila, extrai os arquivos para o ModKit e cria
# um atalho no menu de aplicativos.
# Tudo o que aparece na tela também é gravado em setup.log.
#
# Dois jeitos de compilar o código do jogo:
# - Pacote do Linux (iss-deluxe-recomp-linux.tar.gz): o executável já vem compilado, e
#   só o código do jogo é compilado aqui, com o tcc que vem no pacote, em menos de 1 minuto.
#   Não baixa nada. Se o jogo não rodar assim, o setup refaz sozinho com o clang.
# - --otimizado, macOS, 'git clone' ou o pacote só de fontes: compila tudo com clang,
#   como descrito abaixo.
#
# Ferramentas de compilação: se o sistema já tem tudo (cmake, ninja, compilador, Python
# 3.11+ e, no Linux, o SDL3), usa as do sistema. Senão, baixa um pacote portátil (cmake,
# clang, SDL3 e Python) para a pasta .ferramentas/ do projeto: não precisa de senha nem
# de instalar nada no sistema. Para forçar: ISS_FERRAMENTAS=portatil ou =sistema.
set -eEuo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
GAME="$ROOT/ISSDeluxeRecomp"
DISC_DIR="$ROOT/disc"
EXE="$GAME/build-release/ISSDeluxe_Recompiled"
LOG="$ROOT/setup.log"
DISC=""; BUILD=1; MODKIT=1; SHORTCUT=1; SIM=0; OTIMIZADO=0; MONTAR=0
ARGS=("$@")
for a in "$@"; do
  case "$a" in
    --otimizado)    OTIMIZADO=1 ;;
    --montar-pacote) MONTAR=1 ;;   # manutenção/CI: só monta o executável sem o jogo
    --sem-compilar) BUILD=0 ;;
    --sem-modkit)   MODKIT=0 ;;
    --sem-atalho)   SHORTCUT=0 ;;
    --sim)          SIM=1 ;;
    -h|--help)      sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*)             echo "Opção desconhecida: $a (use --help)" >&2; exit 1 ;;
    *)              DISC="$a" ;;
  esac
done

if [ -t 1 ]; then B=$'\e[1m'; R=$'\e[31m'; G=$'\e[32m'; Y=$'\e[33m'; C=$'\e[36m'; N=$'\e[0m'
else B=""; R=""; G=""; Y=""; C=""; N=""; fi
exec > >(tee "$LOG") 2>&1
export PYTHONUNBUFFERED=1   # mensagens do Python aparecem na hora, na ordem certa

ETAPA="início"
step() { ETAPA="$1"; printf '\n%s==> %s%s\n' "$C$B" "$1" "$N"; }
ok()   { printf '  %s✔%s %s\n' "$G" "$N" "$1"; }
warn() { printf '  %s!%s %s\n' "$Y" "$N" "$1"; }
die()  {
  trap - ERR
  printf '\n%s✘ %s%s\n' "$R$B" "$1" "$N"
  shift; for l in "$@"; do printf '  %s\n' "$l"; done
  printf '\nO registro completo está em: %s\n' "$LOG"
  exit 1
}
on_error() {
  trap - ERR
  printf '\n%s✘ A instalação parou na etapa "%s".%s\n' "$R$B" "$ETAPA" "$N"
  printf '  Veja "Problemas comuns" no README.md. Se pedir ajuda, envie o arquivo:\n  %s\n' "$LOG"
}
trap on_error ERR

# Colchetes no caminho quebram a compilação: o CMake lê [ ] como padrão de busca e não
# acha os arquivos gerados. Melhor avisar já do que falhar depois de meia hora.
case "$ROOT" in
  *'['*|*']'*)
    die "O caminho desta pasta tem colchetes [ ], e a compilação não funciona com eles:" \
        "    $ROOT" \
        "Mova ou renomeie a pasta para um caminho sem [ ] (ex.: ~/Jogos/iss-deluxe) e rode de novo." ;;
esac

OS="$(uname -s)"; ARCH="$(uname -m)"; PM=""
has() { for c in "$@"; do command -v "$c" >/dev/null 2>&1 && return 0; done; return 1; }

# --- Como o código do jogo vai ser compilado ---------------------------------
# JOGO=modulo: o pacote trouxe o executável pronto (montado com ISS_GAME_MODULE=ON) e as
# ferramentas dele (Python e tcc em overlay_toolchain/). Só o código do jogo é compilado
# aqui, num módulo que o executável carrega. JOGO=clang: o fluxo completo de sempre.
MOD_INFO="$GAME/build-release/modulo"
MOD_ARQ="$GAME/build-release/issd_jogo.so"
MOD_PY="$GAME/build-release/overlay_toolchain/python/bin/python3"
JOGO=clang
if [ "$OTIMIZADO" = 0 ] && [ "$MONTAR" = 0 ] && [ "$OS" = Linux ] && [ -x "$EXE" ] \
   && [ -f "$MOD_INFO/abi.txt" ] && [ -x "$MOD_PY" ] && "$MOD_PY" -c 'import sys' >/dev/null 2>&1; then
  JOGO=modulo   # (se o Python do pacote não rodar neste sistema, segue pelo clang)
fi
if [ "$JOGO" = clang ] && [ "$MONTAR" = 0 ] && [ -d "$MOD_INFO" ]; then
  # O executável pronto dá lugar ao compilado aqui, com o jogo dentro: sem estes
  # arquivos, uma próxima instalação não o toma por um executável que espera o módulo.
  rm -rf "$MOD_INFO" "$MOD_ARQ" "$MOD_ARQ.abi"
fi

if [ "$JOGO" = modulo ]; then
step "[1/7] Conferindo o computador e o espaço livre (alguns segundos)"
PY="$MOD_PY"
ok "executável do jogo e ferramentas do pacote (Python e tcc)"
# Espaço livre: imagem (270 MB) + C gerado (~120 MB) + módulo e objetos (~100 MB) + ModKit.
free_kb="$(df -Pk "$ROOT" | awk 'NR==2 {print $4}')"
free_gb=$(( free_kb / 1024 / 1024 ))
need_gb=0
[ -d "$GAME/generated" ] || need_gb=2
if [ "$free_kb" -lt $(( need_gb * 1024 * 1024 )) ]; then
  die "Pouco espaço livre: ${free_gb} GB nesta partição. A instalação precisa de uns ${need_gb} GB." \
      "Libere espaço (esvazie a lixeira, apague downloads antigos) e rode de novo."
fi
ok "espaço livre: ${free_gb} GB"
else
# --- Programas necessários -------------------------------------------------
step "[1/7] Conferindo os programas e as ferramentas de compilação (na primeira vez, até 15 minutos)"

if [ "$OS" = Darwin ]; then PM=brew
elif command -v pacman  >/dev/null 2>&1; then PM=pacman
elif command -v apt-get >/dev/null 2>&1; then PM=apt
elif command -v dnf     >/dev/null 2>&1; then PM=dnf
elif command -v zypper  >/dev/null 2>&1; then PM=zypper
fi

# Pacote portátil de ferramentas (o mesmo que o psxrecomp usa): cmake, ninja, Python 3.12
# e, no Linux, clang + sysroot + SDL3. No Mac o compilador é o da Apple.
TC_DIR="$ROOT/.ferramentas"
TC_PACK="$TC_DIR/pack"
case "$OS:$ARCH" in
  Linux:x86_64|Linux:amd64) TC_ASSET="cmake-clang-v1-linux-x64.zip";      TC_MB=830; TC_GB=4 ;;
  Darwin:*)                 TC_ASSET="cmake-clang-v1-macos-universal.zip"; TC_MB=100; TC_GB=1 ;;
  *)                        TC_ASSET="";                                   TC_MB=0;   TC_GB=0 ;;
esac
TC_URL="https://github.com/RetroPortingToolKit/RetroPorting-Toolchains/releases/latest/download/$TC_ASSET"

py_ok() { [ -n "${1:-}" ] && "$1" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' >/dev/null 2>&1; }
# O sistema já tem tudo para compilar? (no Mac o compilador é conferido à parte)
native_tools() {
  has cmake && has ninja ninja-build && has cc gcc clang && has c++ g++ clang++ \
    && py_ok "$(command -v python3 || true)"
}

MODO="${ISS_FERRAMENTAS:-auto}"
if [ "$MODO" != sistema ] && [ "$MODO" != portatil ]; then
  if [ -z "$TC_ASSET" ]; then MODO=sistema           # sem pacote para este processador (ex.: ARM)
  elif [ -x "$TC_PACK/bin/cmake" ]; then MODO=portatil # já baixado numa instalação anterior
  elif native_tools && { [ "$OS" = Darwin ] || [ -f "$GAME/build-release/CMakeCache.txt" ] \
         || { has pkg-config && pkg-config --exists sdl3 2>/dev/null; }; }; then
    MODO=sistema
  else MODO=portatil; fi
fi
if [ "$MODO" = portatil ] && [ -z "$TC_ASSET" ]; then
  die "Não há ferramentas portáteis para este computador ($OS $ARCH)." \
      "Rode sem ISS_FERRAMENTAS=portatil para usar as do sistema."
fi

# Mac: o compilador vem das ferramentas de linha de comando da Apple. Se faltarem, abre a
# janela de instalação da Apple e espera.
if [ "$OS" = Darwin ] && ! xcode-select -p >/dev/null 2>&1; then
  warn "Faltam as ferramentas de linha de comando da Apple (o compilador)."
  echo "  Abriu uma janela da Apple: clique em Instalar e espere terminar (5 a 20 minutos)."
  echo "  A instalação continua sozinha quando elas estiverem prontas."
  xcode-select --install >/dev/null 2>&1 || true
  for _ in $(seq 1 360); do xcode-select -p >/dev/null 2>&1 && break; sleep 10; done
  xcode-select -p >/dev/null 2>&1 \
    || die "As ferramentas de linha de comando da Apple não foram instaladas." \
           "No Terminal, rode:  xcode-select --install" \
           "Clique em Instalar, espere terminar e abra o instalador de novo."
  ok "ferramentas de linha de comando da Apple"
fi

# Nome do pacote de cada ferramenta em cada gerenciador.
pkg() {
  case "$PM:$1" in
    pacman:python) echo python ;;  pacman:cc) echo gcc ;;   pacman:sdl3) echo sdl3 ;;
    apt:python)    echo python3 ;; apt:ninja) echo ninja-build ;; apt:cc) echo build-essential ;; apt:sdl3) echo libsdl3-dev ;;
    dnf:python)    echo python3 ;; dnf:ninja) echo ninja-build ;; dnf:cc) echo "gcc gcc-c++" ;; dnf:sdl3) echo SDL3-devel ;;
    zypper:python) echo python3 ;; zypper:cc) echo "gcc gcc-c++" ;; zypper:sdl3) echo SDL3-devel ;;
    brew:python)   echo python ;;  brew:cc) echo "" ;; brew:sdl3) echo sdl3 ;;
    *:*)           echo "$1" ;;
  esac
}
install_cmd() {  # install_cmd [-y] pacotes...   (-y: sem perguntas, para rodar sozinho)
  local y=""; if [ "${1:-}" = -y ]; then y=1; shift; fi
  case "$PM" in
    pacman) echo "sudo pacman -S --needed ${y:+--noconfirm }$*" ;;
    apt)    echo "sudo apt update && sudo apt install ${y:+-y }$*" ;;
    dnf)    echo "sudo dnf install ${y:+-y }$*" ;;
    zypper) echo "sudo zypper install ${y:+-y }$*" ;;
    brew)   echo "brew install $*" ;;
    *)      echo "(instale com o gerenciador de pacotes do seu sistema: $*)" ;;
  esac
}

add_pkg() { for p in $1; do case " $PKGS " in *" $p "*) ;; *) PKGS="${PKGS:+$PKGS }$p" ;; esac; done; }
need() {  # need <rótulo> <pacote> <comando> [comando...]
  local label="$1" p="$2"; shift 2
  for c in "$@"; do
    if command -v "$c" >/dev/null 2>&1; then ok "$label"; return 0; fi
  done
  MISSING+=("$label"); add_pkg "$(pkg "$p")"
}
check_tools() {
MISSING=(); PKGS=""
# O Git só é preciso na cópia feita com 'git clone'. O pacote .zip já vem completo.
if [ -e "$ROOT/.git" ]; then need "git" git git; fi
[ "$MODO" = portatil ] && return 0   # o resto vem no pacote portátil
need "cmake"            cmake  cmake
need "ninja"            ninja  ninja ninja-build
need "compilador C"     cc     cc gcc clang
need "compilador C++"   cc     c++ g++ clang++

PY="$(command -v python3 || command -v python || true)"
if py_ok "$PY"; then
  ok "Python $("$PY" -c 'import platform; print(platform.python_version())')"
else
  if [ -n "$PY" ]; then warn "O Python instalado é antigo ($("$PY" --version 2>&1)). É preciso 3.11 ou mais novo."; fi
  MISSING+=("Python 3.11+"); add_pkg "$(pkg python)"
fi
}
check_tools

# Falta algo: oferece instalar na hora (o comando pede a senha do usuário).
# Sem terminal (instalador gráfico, --sim), a senha é pedida numa janela pelo pkexec.
run_install() {
  local cmd; cmd="$(install_cmd -y "$PKGS")"
  if [ -t 0 ] || [ "$PM" = brew ]; then bash -c "$cmd"
  elif command -v pkexec >/dev/null 2>&1; then pkexec sh -c "${cmd//sudo /}"
  else return 1; fi
}
if [ ${#MISSING[@]} -gt 0 ] && [ -n "$PM" ] && [ -n "$PKGS" ] && { [ "$PM" != brew ] || has brew; } \
   && { [ -t 0 ] || [ "$SIM" = 1 ]; }; then
  printf '\n  %sFaltam programas: %s.%s\n' "$Y$B" "$(IFS=,; echo "${MISSING[*]}" | sed 's/,/, /g')" "$N"
  printf '  Para instalar, vou rodar:  %s\n' "$(install_cmd -y "$PKGS")"
  if [ "$SIM" = 1 ]; then
    resp=s; echo "  Instalando (a senha é pedida numa janela) ..."
  else
    printf '  Quer que eu instale agora? Ele vai pedir a sua senha. [S/n] '
    read -r resp || resp=n
  fi
  case "$resp" in
    ""|s|S|sim|Sim|y|Y)
      if run_install; then
        hash -r; echo; check_tools
      else
        warn "A instalação dos programas não terminou."
      fi ;;
  esac
fi

if [ ${#MISSING[@]} -gt 0 ]; then
  die "Faltam programas: $(IFS=,; echo "${MISSING[*]}" | sed 's/,/, /g')." \
      "" "Copie e cole este comando no terminal e aperte Enter (ele vai pedir a sua senha):" \
      "" "    $(install_cmd "$PKGS")" \
      "Depois rode de novo:  bash setup.sh"
fi

if [ "$MODO" = sistema ]; then
  # SDL3 é recomendado: sem ele, o build baixa e compila uma cópia (mais lento, precisa de internet).
  if [ "$OS" = Darwin ] || { has pkg-config && pkg-config --exists sdl3 2>/dev/null; }; then
    [ "$OS" = Darwin ] || ok "SDL3 $(pkg-config --modversion sdl3)"
  else
    warn "SDL3 não encontrado. O setup vai baixar uma cópia (demora mais). Para usar a do sistema:"
    warn "  $(install_cmd "$(pkg sdl3)")"
  fi
fi

# Espaço livre: imagem (270 MB) + C gerado (~120 MB) + build (~300 MB) + ModKit (~100 MB),
# mais as ferramentas portáteis, se ainda não foram baixadas.
free_kb="$(df -Pk "$ROOT" | awk 'NR==2 {print $4}')"
free_gb=$(( free_kb / 1024 / 1024 ))
need_gb=0
[ -d "$GAME/generated" ] || need_gb=2
if [ "$MODO" = portatil ] && [ ! -x "$TC_PACK/bin/cmake" ]; then need_gb=$(( need_gb + TC_GB )); fi
if [ "$free_kb" -lt $(( need_gb * 1024 * 1024 )) ]; then
  die "Pouco espaço livre: ${free_gb} GB nesta partição. A instalação precisa de uns ${need_gb} GB." \
      "Libere espaço (esvazie a lixeira, apague downloads antigos) e rode de novo."
fi
ok "espaço livre: ${free_gb} GB"

# O .zip guarda o horário de quem montou o pacote, sem fuso: a oeste dali (no Brasil, por 3
# horas depois do lançamento) os arquivos saem com data no futuro, e o ninja reconfigura sem
# parar ("manifest 'build.ninja' still dirty after 100 tries"). Traz essas datas para agora.
agora="$(mktemp)"
find "$GAME" -type f -newer "$agora" -exec touch -c {} + 2>/dev/null || true
rm -f "$agora"

# --- Ferramentas portáteis ---------------------------------------------------
baixar() {  # baixar <url> <destino>: retoma um download interrompido
  if has curl; then
    curl -fL --retry 5 --retry-delay 3 --connect-timeout 30 -sS -C - -o "$2" "$1" \
      || { rm -f "$2"; curl -fL --retry 5 --retry-delay 3 --connect-timeout 30 -sS -o "$2" "$1"; }
  elif has wget; then
    wget -q -c -O "$2" "$1" || { rm -f "$2"; wget -q -O "$2" "$1"; }
  else
    local p; p="$(command -v python3 || true)"
    [ -n "$p" ] || return 127
    "$p" -c 'import shutil, sys, urllib.request as u
with u.urlopen(sys.argv[1], timeout=120) as r, open(sys.argv[2], "wb") as f: shutil.copyfileobj(r, f, 1 << 20)' "$1" "$2"
  fi
}
# Extrai o pacote. No zip, clang, clang++, cc... são cópias do mesmo binário (270 MB
# cada); com o Python, as cópias viram links para o arquivo de nome canônico (clang-22,
# lld) e o pacote ocupa uns 1,5 GB a menos. O nome do arquivo real importa: o clang
# decide o modo por ele (um "clang-cpp" real só pré-processaria).
extrair() {  # extrair <zip> <pasta>
  local p; p="$(command -v python3 || true)"
  if [ -n "$p" ] && "$p" -c 'import zipfile' 2>/dev/null; then
    "$p" - "$1" "$2" <<'EOF'
import os, re, shutil, stat, sys, zipfile
zpath, dest = sys.argv[1], sys.argv[2]
CANON = re.compile(r"^(clang-\d+|lld|lib.+\.so\.\d+(\.\d+)+)$")
with zipfile.ZipFile(zpath) as z:
    infos = [i for i in z.infolist()
             if not i.filename.startswith("/") and ".." not in i.filename.split("/")]
    groups = {}
    for i in infos:
        if not i.filename.endswith("/") and i.file_size > (1 << 20):
            groups.setdefault((os.path.dirname(i.filename), i.CRC, i.file_size), []).append(i)
    link_to = {}
    for members in groups.values():
        canon = [m for m in members if CANON.match(os.path.basename(m.filename))]
        if len(members) > 1 and canon:
            real = max(canon, key=lambda m: len(m.filename))
            for m in members:
                if m is not real:
                    link_to[m.filename] = os.path.basename(real.filename)
    for info in infos:
        name = info.filename
        target = os.path.join(dest, name)
        if name.endswith("/"):
            os.makedirs(target, exist_ok=True); continue
        os.makedirs(os.path.dirname(target), exist_ok=True)
        if os.path.lexists(target):
            os.remove(target)
        mode = info.external_attr >> 16
        if stat.S_ISLNK(mode):
            os.symlink(z.read(info).decode("utf-8"), target); continue
        if name in link_to:
            os.symlink(link_to[name], target); continue
        with z.open(info) as fi, open(target, "wb") as fo:
            shutil.copyfileobj(fi, fo, 1 << 20)
        if mode & 0o777:
            os.chmod(target, mode & 0o777)
EOF
  elif has unzip; then unzip -q -o "$1" -d "$2"
  elif has bsdtar; then bsdtar -xf "$1" -C "$2"
  elif [ "$OS" = Darwin ]; then ditto -x -k "$1" "$2"
  else return 127; fi
}
pack_ok() { [ -x "$TC_PACK/bin/cmake" ] && "$TC_PACK/bin/cmake" --version >/dev/null 2>&1 \
            && [ -f "$TC_PACK/env.sh" ] && py_ok "$TC_PACK/python/bin/python3"; }

if [ "$MODO" = portatil ]; then
  if pack_ok; then
    ok "ferramentas de compilação (pacote portátil já baixado)"
  else
    mkdir -p "$TC_DIR"
    # Quem baixou pelo navegador (rede que bloqueia o download) deixa o zip em Downloads.
    zip=""
    for z in "$ROOT/$TC_ASSET" "$HOME/Downloads/$TC_ASSET" "$(xdg-user-dir DOWNLOAD 2>/dev/null || echo /nonexistent)/$TC_ASSET"; do
      if [ -f "$z" ]; then zip="$z"; echo "  usando $z"; break; fi
    done
    baixado=0
    if [ -z "$zip" ]; then
      zip="$TC_DIR/$TC_ASSET"
      echo "  baixando as ferramentas de compilação (uns $TC_MB MB, só na primeira vez)..."
      if ! baixar "$TC_URL" "$zip.part"; then
        die "Não foi possível baixar as ferramentas de compilação." \
            "Confira a internet e rode de novo: o download continua de onde parou." \
            "Se a sua rede bloqueia o download, baixe pelo navegador este arquivo e deixe-o na" \
            "pasta Downloads (sem extrair):" \
            "    $TC_URL" \
            "Depois rode o instalador de novo: ele acha o arquivo sozinho."
      fi
      mv -f "$zip.part" "$zip"; baixado=1
    fi
    echo "  extraindo as ferramentas..."
    rm -rf "$TC_DIR/novo" "$TC_PACK"; mkdir -p "$TC_DIR/novo"
    if ! extrair "$zip" "$TC_DIR/novo"; then
      rm -rf "$TC_DIR/novo"; [ "$baixado" = 1 ] && rm -f "$zip"
      die "Não foi possível extrair as ferramentas de compilação ($zip)." \
          "O arquivo pode ter vindo incompleto. Rode o instalador de novo para baixar outra vez." \
          "Se o erro continuar, instale o programa unzip e tente de novo."
    fi
    # O zip pode trazer tudo dentro de uma pasta: usa a que tem bin/cmake.
    raiz="$TC_DIR/novo"
    if [ ! -x "$raiz/bin/cmake" ]; then
      raiz="$(find "$TC_DIR/novo" -maxdepth 3 -path '*/bin/cmake' -type f | head -n1)"
      [ -n "$raiz" ] || { rm -rf "$TC_DIR/novo"; [ "$baixado" = 1 ] && rm -f "$zip"
                          die "O arquivo $TC_ASSET não tem as ferramentas esperadas." \
                              "Rode o instalador de novo para baixá-lo outra vez."; }
      raiz="$(dirname "$(dirname "$raiz")")"
    fi
    mv "$raiz" "$TC_PACK"; rm -rf "$TC_DIR/novo"
    [ "$baixado" = 1 ] && rm -f "$zip"
    pack_ok || die "As ferramentas de compilação foram extraídas, mas não funcionam neste computador:" \
                   "    $TC_PACK" "Apague a pasta .ferramentas e rode o instalador de novo."
    ok "ferramentas de compilação instaladas em .ferramentas/ (cmake, clang, Python)"
  fi
  # Ativa as ferramentas só para esta instalação (PATH, CC, CXX, SDL3...). Nada muda no
  # sistema nem nos arquivos de configuração do terminal.
  # shellcheck disable=SC1091
  . "$TC_PACK/env.sh"
  PY="$TC_PACK/python/bin/python3"
  ok "Python $("$PY" -c 'import platform; print(platform.python_version())') (pacote portátil)"
fi
fi   # JOGO=clang

CLI="$GAME/psxrecomp/psxrecomp_cli.py"
# O clang do pacote compila contra o sysroot dele, mas o CMake também procura
# bibliotecas opcionais em /usr: o OpenSSL ou o FreeType do sistema entrariam no build
# com cabeçalhos que o sysroot não tem ("openssl/evp.h file not found"). Sem eles o
# jogo usa o SHA-256 próprio e o launcher fica sem emoji colorido.
EXTRA=()
if [ "$JOGO" = clang ] && [ "$MODO" = portatil ] && [ "$OS" = Linux ]; then
  EXTRA=(--cmake-extra=-DCMAKE_DISABLE_FIND_PACKAGE_OpenSSL=ON
         --cmake-extra=-DCMAKE_DISABLE_FIND_PACKAGE_Freetype=ON)
fi

# --- Disco -----------------------------------------------------------------
if [ "$MONTAR" = 0 ]; then
step "[2/7] Preparando o disco (até 1 minuto)"
mkdir -p "$DISC_DIR"

# Sem caminho: procura em disc/ o .cue com o nome oficial, depois qualquer .cue,
# depois um .zip e por fim um .bin.
OFICIAL="$DISC_DIR/International Superstar Soccer Deluxe (Europe).cue"
if [ -z "$DISC" ] && [ -f "$OFICIAL" ]; then DISC="$OFICIAL"; fi
if [ -z "$DISC" ]; then
  for ext in cue zip bin; do
    DISC="$(find "$DISC_DIR" -maxdepth 1 -iname "*.$ext" -print 2>/dev/null | sort | head -n1)"
    [ -n "$DISC" ] && break
  done
fi
if [ -z "$DISC" ]; then
  die "Não achei o disco do jogo." \
      "Copie o arquivo do jogo (.zip, ou .cue + .bin) para a pasta:" \
      "    $DISC_DIR" \
      "ou diga onde ele está, por exemplo:" \
      "    bash setup.sh ~/Downloads/\"International Superstar Soccer Deluxe (Europe).zip\"" \
      "Dica: digite 'bash setup.sh ' (com o espaço) e arraste o arquivo para a janela do terminal."
fi
[ -e "$DISC" ] || die "Arquivo não encontrado: $DISC" "Confira o nome e a pasta. Nomes com espaços precisam ficar entre aspas."
if [ -d "$DISC" ]; then DISC="$(cd "$DISC" && pwd)"
else DISC="$(cd "$(dirname "$DISC")" && pwd)/$(basename "$DISC")"; fi

# Prepara o disco em disc/: escolhe o arquivo certo se veio uma pasta, extrai .zip,
# cria o .cue que falta, copia o .bin e corrige um .cue que cita um .bin com outro nome. Imprime o caminho final do .cue.
# Os arquivos criados ficam listados em CRIADOS, para apagar se o disco for recusado.
CRIADOS="$DISC_DIR/.criados-pelo-setup"; : > "$CRIADOS"
DISC="$("$PY" - "$DISC" "$DISC_DIR" "$CRIADOS" <<'EOF'
import os, re, shutil, sys, zipfile

src, disc_dir, criados = sys.argv[1], sys.argv[2], sys.argv[3]
_open = open
def open(path, mode="r", **kw):  # anota cada arquivo gravado em disc/
    if "w" in mode:
        with _open(criados, "a", encoding="utf-8") as f: f.write(path + "\n")
    return _open(path, mode, **kw)
def copy(a, b):
    with open(b, "wb") as fo, _open(a, "rb") as fi: shutil.copyfileobj(fi, fo, 1 << 20)
def fail(*lines):
    print("\n".join("  " + l for l in lines), file=sys.stderr); sys.exit(2)
def same(a, b):
    return os.path.exists(b) and os.path.samefile(a, b)
def say(msg):
    print("  " + msg, file=sys.stderr)
def write_cue(cue_path, bin_name):
    with open(cue_path, "w", encoding="utf-8", newline="\n") as f:
        f.write(f'FILE "{bin_name}" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\n')

def pick_in_folder(folder):
    """Escolhe o arquivo do jogo dentro de uma pasta (e das subpastas, 1 nível):
    o .cue (de preferência o de nome oficial), senão um .zip com .bin, senão o .bin."""
    found = {".cue": [], ".zip": [], ".bin": []}
    for d in [folder] + sorted(os.path.join(folder, x) for x in os.listdir(folder)
                               if os.path.isdir(os.path.join(folder, x))):
        for f in sorted(os.listdir(d)):
            e = os.path.splitext(f)[1].lower()
            if e in found and os.path.isfile(os.path.join(d, f)):
                found[e].append(os.path.join(d, f))
    oficial = "international superstar soccer deluxe (europe)"
    for e in (".cue", ".zip", ".bin"):
        items = found[e]
        if e == ".zip":
            items = [z for z in items if zipfile.is_zipfile(z)
                     and any(n.lower().endswith(".bin") for n in zipfile.ZipFile(z).namelist())]
        if e == ".bin":  # o .bin da versão aceita tem 282.240.000 bytes
            items = sorted(items, key=lambda b: os.path.getsize(b) != 282240000)
        items = sorted(items, key=lambda x: os.path.splitext(os.path.basename(x))[0].lower() != oficial)
        if items:
            say(f"na pasta escolhida, vou usar: {os.path.relpath(items[0], folder)}")
            return items[0]
    fail("Não achei o jogo na pasta escolhida (nenhum .cue, .bin ou .zip com .bin):",
         "    " + folder,
         "Escolha a pasta onde estão o .cue e o .bin, ou o .zip do jogo.")

if os.path.isdir(src):
    src = pick_in_folder(src)
ext = os.path.splitext(src)[1].lower()
if ext in (".7z", ".rar"):
    fail(f"O arquivo {os.path.basename(src)} está compactado em {ext}.",
         "Extraia primeiro (botão direito > Extrair aqui) e rode o setup com o .cue ou o .bin.")
if ext in (".iso", ".chd", ".ecm", ".img", ".pbp"):
    fail(f"O formato {ext} não é aceito. É preciso o .bin + .cue (veja o guia do disco no README).")

if ext == ".zip":
    try:
        z = zipfile.ZipFile(src)
    except zipfile.BadZipFile:
        fail("O .zip está corrompido ou não é um .zip de verdade. Copie-o de novo.")
    members = [m for m in z.infolist() if not m.is_dir()]
    wanted = [m for m in members if m.filename.lower().endswith((".cue", ".bin"))]
    if not any(m.filename.lower().endswith(".bin") for m in wanted):
        others = ", ".join(os.path.basename(m.filename) for m in members[:5]) or "nada"
        fail("O .zip não tem nenhum arquivo .bin dentro (encontrei: " + others + ").",
             "É preciso o jogo em .bin + .cue (veja o guia do disco no README).")
    for m in wanted:
        name = os.path.basename(m.filename)
        dest = os.path.join(disc_dir, name)
        if os.path.exists(dest) and os.path.getsize(dest) == m.file_size:
            say(f"já extraído: {name}"); continue
        say(f"extraindo {name} ...")
        with z.open(m) as fi, open(dest, "wb") as fo:
            shutil.copyfileobj(fi, fo, 1 << 20)
    cues = [os.path.basename(m.filename) for m in wanted if m.filename.lower().endswith(".cue")]
    bins = [os.path.basename(m.filename) for m in wanted if m.filename.lower().endswith(".bin")]
    src = os.path.join(disc_dir, cues[0] if cues else bins[0])
    ext = os.path.splitext(src)[1].lower()

if ext == ".bin":
    name = os.path.basename(src)
    if not same(src, os.path.join(disc_dir, name)):
        say(f"copiando {name} ..."); copy(src, os.path.join(disc_dir, name))
    cue = os.path.join(disc_dir, os.path.splitext(name)[0] + ".cue")
    if not os.path.exists(cue):
        say("criando o .cue que faltava"); write_cue(cue, name)
    print(cue); sys.exit(0)

if ext != ".cue":
    fail(f"Não sei usar o arquivo {os.path.basename(src)}. Informe um .zip, .cue ou .bin.")

src_dir = os.path.dirname(src)
text = open(src, encoding="utf-8", errors="replace").read()
files = re.findall(r'^\s*FILE\s+"([^"]+)"', text, re.M)
if not files:
    fail("O .cue não cita nenhum arquivo .bin (linha FILE). Ele parece estar danificado.")
missing = [f for f in files if not os.path.isfile(os.path.join(src_dir, f))]
cue_out = os.path.join(disc_dir, os.path.basename(src))
if missing:
    bins = [f for f in os.listdir(src_dir) if f.lower().endswith(".bin")]
    if len(files) == 1 and len(bins) == 1:
        # Caso comum: o .bin foi renomeado. O jogo tem uma trilha só, basta apontar para ele.
        say(f"o .cue cita '{files[0]}', mas o .bin se chama '{bins[0]}': corrigindo o .cue")
        if not same(os.path.join(src_dir, bins[0]), os.path.join(disc_dir, bins[0])):
            say(f"copiando {bins[0]} ...")
            copy(os.path.join(src_dir, bins[0]), os.path.join(disc_dir, bins[0]))
        write_cue(cue_out, bins[0])
        print(cue_out); sys.exit(0)
    fail(f"O .cue cita '{missing[0]}', mas esse arquivo não está na mesma pasta do .cue:",
         "    " + src_dir,
         "Deixe o .cue e o .bin juntos, na mesma pasta, e rode de novo.")
for f in files:
    if not same(os.path.join(src_dir, f), os.path.join(disc_dir, f)):
        say(f"copiando {f} ...")
        copy(os.path.join(src_dir, f), os.path.join(disc_dir, f))
if not same(src, cue_out):
    copy(src, cue_out)
print(cue_out)
EOF
)" || die "Não foi possível preparar o disco (motivo acima)."
ok "disco: $DISC"
fi   # MONTAR = 0

# --- Framework -------------------------------------------------------------
if [ "$JOGO" = modulo ]; then step "[3/7] Conferindo o pacote e o disco (alguns segundos)"
else step "[3/7] Baixando o framework e conferindo o disco (1 a 5 minutos, precisa de internet)"; fi
if [ -e "$ROOT/.git" ]; then
  # Desfaz os patches antes de atualizar: com eles aplicados, o git recusa trocar o
  # commit do submódulo depois de um 'git pull'. Eles são reaplicados logo abaixo.
  for sub in psxrecomp recomp-ui; do
    [ -e "$GAME/$sub/.git" ] || continue
    for p in "$GAME"/mods/patches/"$sub"-*.patch; do
      [ -f "$p" ] || continue
      if git -C "$GAME/$sub" apply --reverse --check "$p" 2>/dev/null; then
        git -C "$GAME/$sub" apply --reverse "$p"
      fi
    done
  done
  git -C "$ROOT" submodule update --init --recursive \
    || die "Não foi possível baixar os submódulos (psxrecomp e recomp-ui)." \
           "Confira a internet e rode de novo: bash setup.sh"
elif [ ! -f "$CLI" ]; then
  die "Esta pasta está incompleta: falta o framework (psxrecomp e recomp-ui)." \
      "O botão 'Code > Download ZIP' do GitHub não traz o framework. Baixe o pacote" \
      "completo (iss-deluxe-recomp.zip) em:" \
      "    https://github.com/issdrecomp/issdrecomp/releases/latest" \
      "ou use: git clone --recursive https://github.com/issdrecomp/issdrecomp.git iss-deluxe"
fi
[ -f "$CLI" ] || die "Framework ausente: $CLI" "Rode: git submodule update --init --recursive"
ok "psxrecomp e recomp-ui prontos"

# mods/patches/<submódulo>-*.patch é aplicado dentro de ISSDeluxeRecomp/<submódulo>
for sub in psxrecomp recomp-ui; do
  for p in "$GAME"/mods/patches/"$sub"-*.patch; do
    [ -f "$p" ] || continue
    if [ ! -e "$GAME/$sub/.git" ]; then
      # Pacote .zip (sem Git): os patches vêm aplicados e listados em .patches-applied.
      if grep -qxF "$(basename "$p")" "$GAME/$sub/.patches-applied" 2>/dev/null; then
        ok "patch já aplicado (pacote): $(basename "$p")"; continue
      fi
      die "O pacote não traz o patch $(basename "$p") aplicado ao $sub." \
          "Baixe o pacote de novo em https://github.com/issdrecomp/issdrecomp/releases/latest"
    fi
    if git -C "$GAME/$sub" apply --reverse --check "$p" 2>/dev/null; then
      ok "patch já aplicado: $(basename "$p")"
    elif git -C "$GAME/$sub" apply "$p"; then
      ok "patch aplicado: $(basename "$p")"
    else
      die "O patch $(basename "$p") não se aplica ao $sub." \
          "Rode 'git submodule update --init --recursive' e depois 'bash setup.sh' de novo."
    fi
  done
done

# --- Manutenção: monta o executável sem o jogo, para o pacote -----------------
# Usado pelo CI (.github/workflows/package.yml), que não tem o disco: compila o runtime
# com ISS_GAME_MODULE=ON e o gerador de código, e confere o mecanismo do módulo com um
# módulo de mentira (ISSDeluxeRecomp/modulo/autoteste). Não precisa de disco.
if [ "$MONTAR" = 1 ]; then
  step "[montar-pacote] Compilando o executável sem o jogo e o gerador de código"
  [ -f "$CLI" ] || die "Framework ausente: $CLI"
  cd "$GAME"
  # O gerador vem antes: o rebuild copia para junto do executável o tcc e o Python
  # (overlay_toolchain), e essa cópia precisa do gerador já compilado.
  "$PY" "$CLI" ensure-emitters --project-root .
  "$PY" "$CLI" rebuild --config game.toml --project-root . --build-dir build-release \
    --target psx-runtime --exe-basename ISSDeluxe_Recompiled --no-pgo \
    --cmake-extra=-DISS_GAME_MODULE=ON ${EXTRA[@]+"${EXTRA[@]}"}
  [ -x "$EXE" ] || die "A compilação terminou, mas o executável não apareceu em:" "    $EXE"
  ok "executável e gerador compilados"
  step "[montar-pacote] Autoteste do módulo (tcc do pacote, sem código do jogo)"
  [ -x "$MOD_PY" ] || die "O pacote de overlays não trouxe o Python: $MOD_PY"
  "$MOD_PY" "$MOD_INFO/construir_modulo.py" --runtime "$GAME/build-release" \
    --gerado "$GAME/modulo/autoteste" --saida "$GAME/build-release/modulo/autoteste.so"
  ISS_MODULO_AUTOTESTE=1 ISS_MODULO="$GAME/build-release/modulo/autoteste.so" "$EXE" \
    || die "O autoteste do módulo falhou: o executável não conversa com um módulo montado pelo tcc."
  rm -f "$GAME/build-release/modulo/autoteste.so" "$GAME/build-release/modulo/autoteste.so.abi"
  ok "autoteste do módulo"
  printf '\n%s✅ Executável pronto para o pacote: %s%s\n' "$G$B" "$GAME/build-release" "$N"
  exit 0
fi

# Confere o disco antes das etapas demoradas (leva menos de 1 segundo).
cd "$GAME"
if ! "$PY" "$CLI" verify-disc --config game.toml --project-root . --disc "$DISC"; then
  # Tira de disc/ o que este setup acabou de copiar, para não reaproveitar um disco recusado.
  while IFS= read -r f; do rm -f "$f"; done < "$CRIADOS"; rm -f "$CRIADOS"
  die "Este disco não é a versão aceita (International Superstar Soccer Deluxe, PAL europeia, SLES-00511)." \
      "Versões americana/japonesa, .iso ou cópias com erro de leitura são recusadas." \
      "Veja \"Qual versão do jogo eu preciso?\" no README.md."
fi
rm -f "$CRIADOS"
ok "disco conferido: é a versão PAL SLES-00511"

# --- Gerar e compilar -------------------------------------------------------
if [ "$JOGO" = modulo ]; then
  # O gerador de código vem compilado no pacote (psxrecomp/recompiler/build).
  export PSXRECOMP_PREBUILT_EMITTERS=1
  # Carimbo do módulo: identidade do runtime + versão do port. Uma atualização pode mudar
  # a tradução do jogo (game.toml, seeds) sem mudar o runtime: refaz a cada versão.
  ABI="$(cat "$MOD_INFO/abi.txt") $(cat "$GAME/VERSION" 2>/dev/null)"
  recuar() {  # o tcc não deu conta neste computador: refaz tudo com o clang
    warn "$1"
    warn "Vou refazer a instalação compilando com o clang (3 a 15 minutos, baixa as ferramentas)."
    cp -f "$LOG" "$ROOT/setup-tcc.log" 2>/dev/null || true
    echo "  O registro desta tentativa ficou em: $ROOT/setup-tcc.log"
    cd "$ROOT"
    exec bash "$0" --otimizado ${ARGS[@]+"${ARGS[@]}"}
  }
  PRONTO=0
  if [ -f "$MOD_ARQ" ] && [ "$(cat "$MOD_ARQ.abi" 2>/dev/null)" = "$ABI" ]; then
    step "[4/7] O código do jogo já está traduzido e compilado para esta versão"
    if "$PY" "$MOD_INFO/construir_modulo.py" --runtime "$GAME/build-release" \
         --gerado "$GAME/generated" --verificar "$DISC" --so-verificar; then
      PRONTO=1; ok "módulo do jogo conferido"
      step "[5/7] Nada a compilar"
    else
      warn "O módulo que estava instalado não rodou: vou traduzir e compilar de novo."
    fi
  fi
  if [ "$PRONTO" = 0 ]; then
    step "[4/7] Traduzindo o jogo para código C (alguns segundos)"
    rm -rf "$GAME/generated"   # sobras de outra versão seriam compiladas junto
    "$PY" "$CLI" generate --config game.toml --project-root . --disc "$DISC"
    ok "código C gerado em ISSDeluxeRecomp/generated/"

    if [ "$BUILD" = 1 ]; then
      step "[5/7] Compilando o jogo (até 1 minuto)"
      if "$PY" "$MOD_INFO/construir_modulo.py" --runtime "$GAME/build-release" \
           --gerado "$GAME/generated" --verificar "$DISC" --carimbo "$ABI"; then
        ok "código do jogo compilado e conferido"
      else
        recuar "O código do jogo não compilou ou não rodou com o tcc."
      fi
    else
      step "[5/7] Compilação pulada (--sem-compilar)"
    fi
  fi
else
step "[4/7] Traduzindo o jogo para código C (alguns segundos)"
rm -rf "$GAME/generated"   # sobras de outra versão seriam compiladas junto
"$PY" "$CLI" generate --config game.toml --project-root . --disc "$DISC"
ok "código C gerado em ISSDeluxeRecomp/generated/"

if [ "$BUILD" = 1 ]; then
  step "[5/7] Compilando o jogo (3 a 15 minutos, a etapa mais longa)"
  # Cada compilação do clang usa até ~0,5 GB de RAM (medido nas partes de 14 MB do C
  # gerado). Uma por núcleo enche a memória de PCs com 8 GB e muitos núcleos: o sistema
  # passa a usar o disco e a compilação parece travada. Limita pela memória livre.
  if [ -z "${CMAKE_BUILD_PARALLEL_LEVEL:-}" ]; then
    NUCLEOS="$(getconf _NPROCESSORS_ONLN 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)"
    LIVRE_MB=0
    if [ -r /proc/meminfo ]; then
      LIVRE_MB="$(awk '/^MemAvailable:/ {print int($2/1024)}' /proc/meminfo)"
    elif [ "$OS" = Darwin ]; then
      # macOS: páginas livres + inativas + especuláveis (o que o sistema libera sem disco).
      LIVRE_MB="$(vm_stat 2>/dev/null | awk '/page size of/ {p=$8}
        /Pages (free|inactive|speculative)/ {gsub(/\./,"",$NF); s+=$NF}
        END {print int(s*p/1048576)}')"
    fi
    if [ "${LIVRE_MB:-0}" -gt 0 ] 2>/dev/null; then
      POR_RAM=$(( (LIVRE_MB - 1024) / 700 )); [ "$POR_RAM" -ge 1 ] || POR_RAM=1
    else
      POR_RAM=2
    fi
    JOBS=$(( NUCLEOS < POR_RAM ? NUCLEOS : POR_RAM ))
    export CMAKE_BUILD_PARALLEL_LEVEL="$JOBS"
    echo "  compilando $JOBS partes por vez ($(( LIVRE_MB / 1024 )) GB de memória livre, $NUCLEOS núcleos)"
  fi
  echo "  Aparecem muitas mensagens técnicas e avisos (\"warning\"). Isso é normal."
  "$PY" "$CLI" rebuild --config game.toml --project-root . --build-dir build-release \
    --target psx-runtime --exe-basename ISSDeluxe_Recompiled --no-pgo \
    --cmake-extra=-DISS_GAME_MODULE=OFF ${EXTRA[@]+"${EXTRA[@]}"}
  [ -x "$EXE" ] || die "A compilação terminou, mas o executável não apareceu em:" "    $EXE"
  ok "executável criado"
else
  step "[5/7] Compilação pulada (--sem-compilar)"
fi
fi   # JOGO

# --- ModKit -----------------------------------------------------------------
if [ "$MODKIT" = 1 ]; then
  step "[6/7] Extraindo os arquivos do disco para o ModKit (cerca de 1 minuto)"
  mkdir -p "$ROOT/modkit_data"
  "$PY" - "$ROOT/modkit_data/config.json" "$DISC" "$GAME/build-release" <<'EOF'
import json, sys
json.dump({"cue": sys.argv[2], "game_dir": sys.argv[3]}, open(sys.argv[1], "w", encoding="utf-8"), indent=2)
EOF
  (cd "$ROOT/modkit" && "$PY" -m issmodkit extrair)
  ok "arquivos extraídos em modkit_data/"
else
  step "[6/7] ModKit pulado (--sem-modkit)"
fi

# --- Atalho -----------------------------------------------------------------
step "[7/7] Criando os atalhos"
LAUNCHER="$ROOT/jogar.sh"
if [ "$BUILD" = 1 ]; then
  cat > "$LAUNCHER" <<EOF
#!/bin/sh
# Abre o ISS Deluxe Recomp. Criado pelo setup.sh.
cd "$GAME/build-release" && exec ./ISSDeluxe_Recompiled "\$@"
EOF
  chmod +x "$LAUNCHER"
  ok "atalho para o terminal: $LAUNCHER"
fi
if [ "$BUILD" = 1 ] && [ "$SHORTCUT" = 1 ] && [ "$OS" = Linux ]; then
  APPS="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  mkdir -p "$APPS"
  DESKTOP="$APPS/iss-deluxe-recomp.desktop"
  cat > "$DESKTOP" <<EOF
[Desktop Entry]
Type=Application
Name=ISS Deluxe Recomp
Comment=International Superstar Soccer Deluxe, port nativo para PC
Exec="$LAUNCHER"
Path=$GAME/build-release
Icon=$GAME/assets/icone/psxrecomp.png
Terminal=false
Categories=Game;SportsGame;
EOF
  chmod +x "$DESKTOP"
  if command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database "$APPS" >/dev/null 2>&1 || true; fi
  ok "atalho no menu de aplicativos: \"ISS Deluxe Recomp\""
fi

ETAPA="fim"
printf '\n%s✅ Instalação concluída!%s\n\n' "$G$B" "$N"
if [ "$BUILD" = 1 ]; then
  echo "  Para jogar, escolha uma opção:"
  if [ "$SHORTCUT" = 1 ] && [ "$OS" = Linux ]; then
    echo "    • procure \"ISS Deluxe Recomp\" no menu de aplicativos;"
  fi
  echo "    • ou rode no terminal:  \"$LAUNCHER\""
  echo
  echo "  Executável:     $EXE"
  echo "  Memory cards:   $GAME/saves/"
fi
if [ "$MODKIT" = 1 ]; then echo "  ModKit:         bash \"$ROOT/modkit/modkit.sh\""; fi
echo "  Registro:       $LOG"
exit 0
