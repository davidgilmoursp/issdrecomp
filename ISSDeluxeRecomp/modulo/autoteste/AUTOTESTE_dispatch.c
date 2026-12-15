/* Módulo de mentira para o autoteste do mecanismo (sem nenhum código do jogo).
 * O CI não tem o disco: este arquivo faz o papel do C gerado e deixa conferir, em
 * cada sistema, que o tcc monta o módulo, que o executável o carrega e que os
 * ponteiros para os símbolos do runtime chegam certos. Compilado por
 * construir_modulo.py como qualquer C gerado (com iss_modulo_redir.h).
 *
 *   psx_game_is_function_entry(i)  -> 32 bits baixos do endereço do símbolo i,
 *                                     na ordem de iss_modulo.h, visto pelo módulo
 *   psx_game_text_native_ok(v)     -> psx_mult_latency_u(v), chamada de verdade
 */
#include <stdint.h>
#include "iss_modulo.h"

struct CPUState;

#define X(nome) extern char nome[];
ISS_MODULO_DADOS(X)
#undef X
#define X(nome) extern void nome(void);
ISS_MODULO_FUNCOES(X)
#undef X

extern uint32_t iss_autoteste_chama(uint32_t v);

int psx_game_is_function_entry(uint32_t i)
{
    uint32_t n = 0;
#define X(nome) if (i == n++) return (int)(uint32_t)(uintptr_t)&nome;
    ISS_MODULO_DADOS(X)
    ISS_MODULO_FUNCOES(X)
#undef X
    return -1;
}

int psx_game_text_native_ok(uint32_t addr) { return (int)iss_autoteste_chama(addr); }
int psx_game_text_native_ok_full(uint32_t addr) { return (int)(addr ^ 0x155D0001u); }
int psx_game_address_in_text(uint32_t addr) { return (int)(addr + 7u); }
int psx_dispatch_game_compiled(struct CPUState *cpu, uint32_t addr) { (void)cpu; return (int)(addr >> 1); }
