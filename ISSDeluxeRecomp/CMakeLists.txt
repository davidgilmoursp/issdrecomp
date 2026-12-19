cmake_minimum_required(VERSION 3.20)
set(PSXRECOMP_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/psxrecomp" CACHE PATH
    "Path to psxrecomp")
if(NOT EXISTS "${PSXRECOMP_ROOT}/runtime/runtime.cmake")
    message(FATAL_ERROR
        "PSXRecomp runtime is missing: ${PSXRECOMP_ROOT}/runtime/runtime.cmake\n"
        "This project expects the psxrecomp framework checkout at ${PSXRECOMP_ROOT}.\n"
        "Run: git submodule update --init --recursive\n"
        "If psxrecomp/ is not a submodule, set -DPSXRECOMP_ROOT=<path-to-psxrecomp>.")
endif()

project(ISSDeluxeRecomp LANGUAGES C CXX)

# --- Opt-in product surfaces (OFF by default in the framework) -------------
# Scaffold prompts / flags fill these. Without recomp-ui, PSX_RECOMP_UI is OFF.
# The wizard (WIZARD_CMAKE_BLOCK / ENABLE_SETUP_WIZARD) is the first-run disc
# picker; releases are compiled from the committed generated/ C, so it never
# needs to generate or rebuild anything on a player's machine.
# recomp-ui submodule present (PSX_RECOMP_UI defaults ON).
# Full netplay UI -- enable after adding recomp-ui + testing:
# if(EXISTS "${PSXRECOMP_ROOT}/lib/recomp-net/CMakeLists.txt")
#     set(PSX_NETPLAY ON CACHE BOOL "..." FORCE)
# endif()
set(PSX_SETUP_WIZARD ON CACHE BOOL
    "Advertise first-run setup wizard + Generate & rebuild in recomp-ui" FORCE)
# IPO (otimização no link): o runtime usa 13-16% menos CPU, sem mudar o comportamento
# (rota de 15.809 quadros idêntica, docs/CONCLUSOES.md). Liga sozinho quando o compilador
# suporta, para nenhuma instalação falhar por causa dele; para desligar: -DPSX_RUNTIME_IPO=OFF.
if(NOT DEFINED PSX_RUNTIME_IPO)
    include(CheckIPOSupported)
    check_ipo_supported(RESULT _iss_ipo_ok LANGUAGES C CXX)
    set(PSX_RUNTIME_IPO ${_iss_ipo_ok} CACHE BOOL
        "IPO/LTO do runtime (ligado quando o compilador suporta)")
endif()
include("${PSXRECOMP_ROOT}/runtime/runtime.cmake")

# This project's own mod catalog. The FRAMEWORK stages it -- together with its
# builtin psx.* packages -- into <exe-dir>/mods/bundled, and refuses to
# configure if a catalog exists here but is not declared. Shared Internal
# Resolution is included even with a builtin allowlist, enabled at 4x on fresh
# profiles, with 1x..32x choices; do not supply a title-local copy of that id.
# Never copy the catalog by hand: five titles did, and framework 4cc04be3's rename of the staged
# directory broke all five silently (bead beads-eio.3.101).
set(PSX_PRELOADED_MODS "${CMAKE_CURRENT_SOURCE_DIR}/mods/preloaded")
if(NOT IS_DIRECTORY "${PSX_PRELOADED_MODS}")
    set(PSX_PRELOADED_MODS "NONE")
endif()

# --- Código do jogo: ligado ao executável ou num módulo à parte ---------------
# ISS_GAME_MODULE=OFF (padrão): o C gerado (generated/) é compilado junto, com clang.
#   É o fluxo "otimizado" e o do macOS.
# ISS_GAME_MODULE=ON: o executável é montado SEM o código do jogo. No lugar do
#   dispatch gerado entra uma ponte (modulo/iss_modulo_dispatch.c) que carrega
#   issd_jogo.dll / issd_jogo.so, compilado com o tcc na máquina do jogador por
#   modulo/construir_modulo.py. É o que vai nos pacotes de Windows e Linux: o
#   executável sai pronto do CI, que não tem (nem pode ter) o código do jogo.
option(ISS_GAME_MODULE "Carrega o código do jogo de um módulo compilado com o tcc" OFF)
if(ISS_GAME_MODULE)
    set(_iss_gen_marker "modulo/iss_modulo_dispatch.c")
    set(_iss_gen_glob   "modulo/iss_modulo_carregador_*.c")
else()
    set(_iss_gen_marker "generated/SLES_005.11_dispatch.c")
    set(_iss_gen_glob   "generated/SLES_005.11_full_*.c")
endif()

psxrecomp_add_game_runtime(psx-runtime
    PRELOADED_MODS_DIR "${PSX_PRELOADED_MODS}"
    # ENABLE_NETPLAY_IF_PRESENT
    # NETPLAY_LOBBY_URL ws://netplay.retcomm.net:8765
    ENABLE_SETUP_WIZARD
    WINDOW_TITLE "ISSDeluxe Recompiled"
    DEFAULT_GAME_CONFIG_PATH "game.toml"
    MAX_PLAYERS 2
    # LAUNCHER_BOXART "${CMAKE_CURRENT_SOURCE_DIR}/launcher_assets/img/boxart.tga"
    # Ícone do jogo: o .ico vai embutido no .exe e o psxrecomp.png da mesma pasta
    # vira o ícone da janela (o runtime procura esse nome).
    APP_ICON "${CMAKE_CURRENT_SOURCE_DIR}/assets/icone/ISSDeluxe.ico"
    # Committed game C (psxrecomp_cli.py generate; git add generated). Release
    # CI configures with -DPSXRECOMP_REQUIRE_GAME_C=ON so a checkout without
    # it fails instead of building a setup host.
    GEN_MARKER "${_iss_gen_marker}"
    GEN_FULL_GLOB "${_iss_gen_glob}"
    CODEGEN_SETUP_SOURCES "${CMAKE_CURRENT_SOURCE_DIR}/codegen_setup.c"
)

# --- Módulo do jogo: o que construir_modulo.py precisa, ao lado do executável ---
if(ISS_GAME_MODULE)
    # Identidade do runtime: muda quando mudam os cabeçalhos que o C gerado inclui,
    # a fronteira (iss_modulo.h) ou o gerador (pin do framework e patches). Um
    # módulo compilado para outra identidade é recusado ao carregar.
    file(GLOB _iss_abi_files
        "${PSXRECOMP_ROOT}/runtime/include/*.h"
        "${PSXRECOMP_ROOT}/runtime/include/*.inc"
        "${CMAKE_CURRENT_SOURCE_DIR}/mods/patches/*.patch")
    list(SORT _iss_abi_files)
    list(APPEND _iss_abi_files
        "${CMAKE_CURRENT_SOURCE_DIR}/modulo/iss_modulo.h"
        "${CMAKE_CURRENT_SOURCE_DIR}/framework_pins.txt")
    set(_iss_abi_acc "")
    foreach(_iss_f IN LISTS _iss_abi_files)
        if(EXISTS "${_iss_f}")
            file(READ "${_iss_f}" _iss_txt)
            # Sem CR: o hash tem de ser o mesmo num checkout com CRLF.
            string(REPLACE "\r" "" _iss_txt "${_iss_txt}")
            string(SHA256 _iss_h "${_iss_txt}")
            string(APPEND _iss_abi_acc "${_iss_h}")
            set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${_iss_f}")
        endif()
    endforeach()
    string(SHA256 _iss_abi "${_iss_abi_acc}")
    string(SUBSTRING "${_iss_abi}" 0 16 _iss_abi)
    set_property(SOURCE "${CMAKE_CURRENT_SOURCE_DIR}/modulo/iss_modulo_carregador_0.c"
        APPEND PROPERTY COMPILE_DEFINITIONS "ISS_MODULO_ABI_RUNTIME=\"${_iss_abi}\"")
    target_include_directories(psx-runtime PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/modulo")

    set(_iss_mod_dir "$<TARGET_FILE_DIR:psx-runtime>/modulo")
    file(GENERATE OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/modulo/abi.txt" CONTENT "${_iss_abi}\n")
    file(GENERATE OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/modulo/defines.txt"
        CONTENT "$<JOIN:$<TARGET_PROPERTY:psx-runtime,COMPILE_DEFINITIONS>,\n>\n")
    add_custom_command(TARGET psx-runtime POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E make_directory "${_iss_mod_dir}/include"
        COMMAND ${CMAKE_COMMAND} -E copy_directory
            "${PSXRECOMP_ROOT}/runtime/include" "${_iss_mod_dir}/include"
        COMMAND ${CMAKE_COMMAND} -E copy_if_different
            "${CMAKE_CURRENT_BINARY_DIR}/psx_execution/psx-runtime/profile.h"
            "${_iss_mod_dir}/profile.h"
        COMMAND ${CMAKE_COMMAND} -E copy_if_different
            "${CMAKE_CURRENT_SOURCE_DIR}/modulo/iss_modulo.h"
            "${CMAKE_CURRENT_SOURCE_DIR}/modulo/iss_modulo_cola.c"
            "${CMAKE_CURRENT_SOURCE_DIR}/modulo/construir_modulo.py"
            "${_iss_mod_dir}/"
        COMMENT "Preparando modulo/ (cabeçalhos e definições para o tcc)"
        VERBATIM)
endif()

# --- Compilação mais rápida do C gerado (só clang) ---------------------------
# Nas funções enormes do C traduzido, o passo JumpThreading do LLVM consome ~76%
# do tempo de compilação. Com phi-threshold=0 (só 0 resolve; 4..32 não mudam
# nada) a compilação completa caiu de 21 para 11 minutos (16 threads) e o jogo
# ficou ~1,5% mais lento no benchmark headless (PSX_BENCH_WINDOW=120:3120),
# bem dentro do orçamento de 20 ms por quadro. O GCC não tem esse passo.
# Para voltar ao -O3 puro: -DISS_FAST_GEN_COMPILE=OFF.
option(ISS_FAST_GEN_COMPILE "Limita o JumpThreading do LLVM no C gerado" ON)
if(ISS_FAST_GEN_COMPILE AND CMAKE_C_COMPILER_ID MATCHES "Clang")
    file(GLOB _iss_gen_shards "${CMAKE_CURRENT_SOURCE_DIR}/generated/SLES_005.11_full_*.c")
    # Dois itens separados: SHELL: não vale em propriedade de arquivo.
    set_property(SOURCE ${_iss_gen_shards} APPEND PROPERTY COMPILE_OPTIONS
        -mllvm -jump-threading-phi-threshold=0)
endif()

# --- Mods do jogo (mods/src): plugins confiaveis ligados ao executavel -------
# Os pacotes em mods/preloaded/packages escolhem estes plugins pelo id. Os
# shaders GLSL de mods/src/shaders vao embutidos (iss_shaders_gen.c).
set(ISS_SHADER_DIR "${CMAKE_CURRENT_SOURCE_DIR}/mods/src/shaders")
file(GLOB ISS_SHADER_FILES CONFIGURE_DEPENDS "${ISS_SHADER_DIR}/*.glsl")
set(ISS_SHADER_GEN "${CMAKE_CURRENT_BINARY_DIR}/iss_shaders_gen.c")
set(_iss_gen "/* Gerado pelo CMake a partir de mods/src/shaders. Nao edite. */
#include \"iss_mods.h\"
")
set(_iss_table "")
set(_iss_count 0)
foreach(_iss_f ${ISS_SHADER_FILES})
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${_iss_f}")
    get_filename_component(_iss_name "${_iss_f}" NAME)
    file(READ "${_iss_f}" _iss_text)
    string(REPLACE "\\" "\\\\" _iss_text "${_iss_text}")
    string(REPLACE "\"" "\\\"" _iss_text "${_iss_text}")
    string(REPLACE "\r" "" _iss_text "${_iss_text}")
    string(REPLACE "\n" "\\n\"\n\"" _iss_text "${_iss_text}")
    string(APPEND _iss_gen "static const char k_iss_shader_${_iss_count}[] =
\"${_iss_text}\";
")
    string(APPEND _iss_table "    { \"${_iss_name}\", k_iss_shader_${_iss_count} },
")
    math(EXPR _iss_count "${_iss_count} + 1")
endforeach()
string(APPEND _iss_gen "const IssShaderFile g_iss_shader_files[] = {
${_iss_table}};
const int g_iss_shader_file_count = ${_iss_count};
")
set(_iss_old "")
if(EXISTS "${ISS_SHADER_GEN}")
    file(READ "${ISS_SHADER_GEN}" _iss_old)
endif()
if(NOT "${_iss_old}" STREQUAL "${_iss_gen}")
    file(WRITE "${ISS_SHADER_GEN}" "${_iss_gen}")
endif()
# HUD personalizado: fontes padrao e layout de exemplo de mods/src/hud vao
# embutidos como bytes (iss_hud_assets_gen.c).
set(ISS_HUD_DIR "${CMAKE_CURRENT_SOURCE_DIR}/mods/src/hud")
file(GLOB ISS_HUD_FILES CONFIGURE_DEPENDS "${ISS_HUD_DIR}/*.png" "${ISS_HUD_DIR}/*.json")
set(ISS_HUD_GEN "${CMAKE_CURRENT_BINARY_DIR}/iss_hud_assets_gen.c")
set(_iss_hgen "/* Gerado pelo CMake a partir de mods/src/hud. Nao edite. */
#include \"iss_mods.h\"
")
set(_iss_htable "")
set(_iss_hcount 0)
foreach(_iss_f ${ISS_HUD_FILES})
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${_iss_f}")
    get_filename_component(_iss_name "${_iss_f}" NAME)
    file(READ "${_iss_f}" _iss_hex HEX)
    string(LENGTH "${_iss_hex}" _iss_hlen)
    math(EXPR _iss_size "${_iss_hlen} / 2")
    string(REGEX REPLACE "([0-9a-f][0-9a-f])" "0x\\1," _iss_hex "${_iss_hex}")
    string(APPEND _iss_hgen "static const unsigned char k_iss_hud_${_iss_hcount}[] = {${_iss_hex}0};
")
    string(APPEND _iss_htable "    { \"${_iss_name}\", k_iss_hud_${_iss_hcount}, ${_iss_size}u },
")
    math(EXPR _iss_hcount "${_iss_hcount} + 1")
endforeach()
string(APPEND _iss_hgen "const IssEmbeddedFile g_iss_hud_files[] = {
${_iss_htable}    { 0, 0, 0 }
};
const int g_iss_hud_file_count = ${_iss_hcount};
")
set(_iss_old "")
if(EXISTS "${ISS_HUD_GEN}")
    file(READ "${ISS_HUD_GEN}" _iss_old)
endif()
if(NOT "${_iss_old}" STREQUAL "${_iss_hgen}")
    file(WRITE "${ISS_HUD_GEN}" "${_iss_hgen}")
endif()
target_sources(psx-runtime PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/mods/src/iss_scene.c"
    "${CMAKE_CURRENT_SOURCE_DIR}/mods/src/iss_mods.c"
    "${CMAKE_CURRENT_SOURCE_DIR}/mods/src/iss_hud.c"
    "${CMAKE_CURRENT_SOURCE_DIR}/mods/src/iss_hud_png.cpp"
    "${CMAKE_CURRENT_SOURCE_DIR}/mods/src/iss_aprimoramento.c"
    "${CMAKE_CURRENT_SOURCE_DIR}/mods/src/iss_times.c"
    "${ISS_SHADER_GEN}"
    "${ISS_HUD_GEN}")
target_include_directories(psx-runtime PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/mods/src")

# Stage runtime configs next to the exe for direct build/ launches. Only copy
# files that exist — never fail POST_BUILD when game_options.toml is absent.
foreach(_PSX_RUNTIME_CONFIG game.toml game_options.toml)
    if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/${_PSX_RUNTIME_CONFIG}")
        add_custom_command(TARGET psx-runtime POST_BUILD
            COMMAND ${CMAKE_COMMAND} -E copy_if_different
                "${CMAKE_CURRENT_SOURCE_DIR}/${_PSX_RUNTIME_CONFIG}"
                "$<TARGET_FILE_DIR:psx-runtime>/${_PSX_RUNTIME_CONFIG}"
            COMMENT "Staging ${_PSX_RUNTIME_CONFIG}"
            VERBATIM)
    endif()
endforeach()

# Logo do cabeçalho do launcher (no lugar do nome em texto). Precisa do patch
# mods/patches/recomp-ui-title-logo.patch, aplicado pelo setup.
if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/launcher_assets/img/title_logo.png")
    add_custom_command(TARGET psx-runtime POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E make_directory "$<TARGET_FILE_DIR:psx-runtime>/assets/img"
        COMMAND ${CMAKE_COMMAND} -E copy_if_different
            "${CMAKE_CURRENT_SOURCE_DIR}/launcher_assets/img/title_logo.png"
            "$<TARGET_FILE_DIR:psx-runtime>/assets/img/title_logo.png"
        COMMENT "Staging title_logo.png"
        VERBATIM)
endif()
