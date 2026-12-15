/* iss_modulo_cola.c — lado do MÓDULO (compilado pelo tcc junto com o C gerado).
 * Guarda os ponteiros iss_p_* que o executável preenche e exporta iss_modulo_api.
 * Compilado SEM iss_modulo_redir.h: aqui os nomes do dispatch são os de verdade. */
#include "iss_modulo.h"

#ifndef ISS_MODULO_ABI
#error "defina ISS_MODULO_ABI (construir_modulo.py faz isso)"
#endif

#if defined(_WIN32)
#  define ISS_EXPORTA __declspec(dllexport)
#else
#  define ISS_EXPORTA __attribute__((visibility("default")))
#endif

/* Os ponteiros. O C gerado os declara com o tipo certo (via #define); aqui basta
 * o espaço: todos têm o tamanho de um ponteiro. */
#define X(nome) void *iss_p_##nome;
ISS_MODULO_DADOS(X)
ISS_MODULO_FUNCOES(X)
#undef X

#define X(nome) (void **)&iss_p_##nome,
static void **s_simbolos[] = {
    ISS_MODULO_DADOS(X)
    ISS_MODULO_FUNCOES(X)
};
#undef X
#define ISS_N_SIMBOLOS ((uint32_t)(sizeof(s_simbolos) / sizeof(s_simbolos[0])))

/* Definidas em generated/<serial>_dispatch.c. */
extern int psx_dispatch_game_compiled(struct CPUState *cpu, uint32_t addr);
extern int psx_game_address_in_text(uint32_t addr);
extern int psx_game_is_function_entry(uint32_t addr);
extern int psx_game_text_native_ok(uint32_t addr);
extern int psx_game_text_native_ok_full(uint32_t addr);

ISS_EXPORTA IssModuloApi iss_modulo_api = {
    ISS_MODULO_VERSAO,
    ISS_N_SIMBOLOS,
    ISS_MODULO_ABI,
    s_simbolos,
    psx_dispatch_game_compiled,
    psx_game_address_in_text,
    psx_game_is_function_entry,
    psx_game_text_native_ok,
    psx_game_text_native_ok_full,
};
