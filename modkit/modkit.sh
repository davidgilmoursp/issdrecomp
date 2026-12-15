#!/bin/sh
# Abre o ISS ModKit no navegador (macOS/Linux). Requer Python 3.11+: usa o do pacote
# portátil que o setup.sh baixa para ../.ferramentas, senão o python3 do sistema.
cd "$(dirname "$0")" || exit 1
PY=../.ferramentas/pack/python/bin/python3
# No pacote com o executável pronto não há .ferramentas: usa o Python que vem com ele.
[ -x "$PY" ] || PY=../ISSDeluxeRecomp/build-release/overlay_toolchain/python/bin/python3
[ -x "$PY" ] || PY=python3
exec "$PY" -m issmodkit "$@"
