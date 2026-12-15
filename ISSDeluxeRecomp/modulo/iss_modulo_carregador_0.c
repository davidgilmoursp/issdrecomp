/* iss_modulo_carregador_0.c — carrega o módulo do jogo e liga os ponteiros.
 * (O "_0" no nome é só para casar com o GEN_FULL_GLOB do CMakeLists.txt.)
 *
 * O runtime (cmake/psx_native_cpu_spans.cmake) só aceita como "fonte gerada" um
 * arquivo que cite psx_native_span.h no começo. O C gerado de verdade, que inclui
 * psx_native_span.h, fica no módulo; a mesma regra vale lá porque construir_modulo.py
 * compila com as definições deste executável (PSX_NATIVE_CPU_SPANS entre elas). */
#include "iss_modulo_carregador.h"

#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <SDL3/SDL.h>

#ifndef ISS_MODULO_ABI_RUNTIME
#error "defina ISS_MODULO_ABI_RUNTIME (o CMakeLists.txt faz isso)"
#endif

#if defined(_WIN32)
#  define ISS_MODULO_ARQUIVO "issd_jogo.dll"
#else
#  define ISS_MODULO_ARQUIVO "issd_jogo.so"
#endif

/* Só o endereço importa aqui; os tipos de verdade estão nos cabeçalhos do runtime,
 * que este arquivo não inclui de propósito. */
#define X(nome) extern char nome[];
ISS_MODULO_DADOS(X)
#undef X
#define X(nome) extern void nome(void);
ISS_MODULO_FUNCOES(X)
#undef X

#define X(nome) (void *)nome,
static void *const s_enderecos[] = {
    ISS_MODULO_DADOS(X)
    ISS_MODULO_FUNCOES(X)
};
#undef X

static _Atomic(const IssModuloApi *) s_api;
static atomic_flag s_trava = ATOMIC_FLAG_INIT;

const IssModuloApi *iss_modulo_api_atual(void)
{
    return atomic_load_explicit(&s_api, memory_order_acquire);
}

static void encerrar(const char *motivo, const char *caminho)
{
    const char *sem_janela = SDL_getenv("ISS_MODULO_AUTOTESTE");
    if (!sem_janela) sem_janela = SDL_getenv("ISS_MODULO_VERIFICA");
    char msg[1536];
    snprintf(msg, sizeof msg,
        "%s\n\n%s\n\n"
        "[PT] Abra o instalador de novo (Install.bat / install.sh) para preparar o jogo.\n"
        "[EN] Run the installer again (Install.bat / install.sh) to prepare the game.\n"
        "[ES] Abre el instalador otra vez (Install.bat / install.sh) para preparar el juego.",
        motivo, caminho ? caminho : "");
    fprintf(stderr, "ISS Deluxe Recomp: %s\n", msg);
    fflush(stderr);
    if (!SDL_getenv("PSX_HEADLESS") && !sem_janela)
        SDL_ShowSimpleMessageBox(SDL_MESSAGEBOX_ERROR, "ISS Deluxe Recomp", msg, NULL);
    exit(3);
}

const IssModuloApi *iss_modulo_carregar(void)
{
    while (atomic_flag_test_and_set_explicit(&s_trava, memory_order_acquire))
        SDL_Delay(1);
    const IssModuloApi *a = atomic_load_explicit(&s_api, memory_order_acquire);
    if (a) {
        atomic_flag_clear_explicit(&s_trava, memory_order_release);
        return a;
    }

    char caminho[4096];
    const char *forcado = SDL_getenv("ISS_MODULO");
    const char *base = SDL_GetBasePath();
    if (forcado && *forcado) snprintf(caminho, sizeof caminho, "%s", forcado);
    else snprintf(caminho, sizeof caminho, "%s%s", base ? base : "", ISS_MODULO_ARQUIVO);

    SDL_SharedObject *lib = SDL_LoadObject(caminho);
    if (!lib) {
        char motivo[768];
        snprintf(motivo, sizeof motivo,
            "O código do jogo ainda não foi preparado neste computador "
            "(não consegui abrir o módulo do jogo: %s).", SDL_GetError());
        encerrar(motivo, caminho);
    }
    IssModuloApi *m = (IssModuloApi *)SDL_LoadFunction(lib, "iss_modulo_api");
    const uint32_t n = (uint32_t)(sizeof s_enderecos / sizeof s_enderecos[0]);
    if (!m || m->versao != ISS_MODULO_VERSAO || m->n_simbolos != n || !m->abi ||
        strcmp(m->abi, ISS_MODULO_ABI_RUNTIME) != 0) {
        encerrar("O código do jogo foi preparado para outra versão do ISS Deluxe Recomp.", caminho);
    }
    for (uint32_t i = 0; i < n; i++)
        *m->simbolos[i] = s_enderecos[i];

    atomic_store_explicit(&s_api, m, memory_order_release);
    atomic_flag_clear_explicit(&s_trava, memory_order_release);
    return m;
}

/* ---- Autoteste do mecanismo (CI e instalador) ------------------------------
 * ISS_MODULO_AUTOTESTE=1 com ISS_MODULO=<módulo montado de modulo/autoteste>:
 * carrega o módulo de mentira antes do main, confere cada ponteiro e uma chamada
 * de verdade, imprime o resultado e encerra (0 = certo). Não abre janela. */
typedef uint32_t (*IssLatenciaFn)(uint32_t rs);   /* o tipo real de psx_mult_latency_u */

__attribute__((constructor)) static void iss_modulo_autoteste(void)
{
    const char *v = SDL_getenv("ISS_MODULO_AUTOTESTE");
    if (!v || !*v) return;
    const IssModuloApi *m = iss_modulo_carregar();
    const uint32_t n = (uint32_t)(sizeof s_enderecos / sizeof s_enderecos[0]);
    int erros = 0;
    for (uint32_t i = 0; i < n; i++) {
        const uint32_t visto = (uint32_t)m->game_is_function_entry(i);
        const uint32_t certo = (uint32_t)(uintptr_t)s_enderecos[i];
        if (visto != certo) {
            fprintf(stderr, "ISS_MODULO_AUTOTESTE: simbolo %u errado (%08x, esperado %08x)\n", i, visto, certo);
            erros++;
        }
    }
    static const uint32_t k_valores[] = { 0u, 1u, 0x7FFu, 0x800u, 0xFFFFFu, 0x100000u, 0xFFFFFFFFu };
    for (unsigned i = 0; i < sizeof k_valores / sizeof k_valores[0]; i++) {
        if ((uint32_t)m->game_text_native_ok(k_valores[i]) !=
            ((IssLatenciaFn)(void *)psx_mult_latency_u)(k_valores[i])) {
            fprintf(stderr, "ISS_MODULO_AUTOTESTE: chamada errada para %08x\n", k_valores[i]);
            erros++;
        }
    }
    if (m->game_address_in_text(35u) != 42 || m->dispatch_game_compiled(NULL, 84u) != 42 ||
        (uint32_t)m->game_text_native_ok_full(1u) != 0x155D0000u) {
        fprintf(stderr, "ISS_MODULO_AUTOTESTE: funcoes do modulo responderam errado\n");
        erros++;
    }
    printf(erros ? "ISS_MODULO_AUTOTESTE FALHOU (%d)\n" : "ISS_MODULO_AUTOTESTE OK (%u simbolos)\n",
           erros ? erros : (int)n);
    fflush(stdout);
    exit(erros ? 4 : 0);
}
