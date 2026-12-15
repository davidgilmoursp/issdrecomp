/* iss_modulo_dispatch.c — lado do EXECUTÁVEL da fronteira com o módulo do jogo.
 *
 * Com ISS_GAME_MODULE=ON, este arquivo entra no lugar de
 * generated/<serial>_dispatch.c: define as cinco funções que o runtime espera do
 * código do jogo e as encaminha para o módulo (issd_jogo.dll / issd_jogo.so), que
 * o instalador compila com o tcc a partir do disco do jogador. Veja iss_modulo.h.
 *
 * O módulo é carregado na primeira chamada, e não ao abrir o programa: o launcher
 * e o assistente de instalação funcionam sem ele.
 */
#include "iss_modulo.h"
#include "iss_modulo_carregador.h"

#include <stdio.h>
#include <stdlib.h>

/* O dispatch gerado traz um construtor que liga g_psx_cps_mode antes do main (o
 * runtime lê essa marca ao montar o comando que compila os overlays, com --cps).
 * No módulo ele não serve: o tcc 0.9.27 ignora __attribute__((constructor)), e um
 * construtor rodaria antes de o executável preencher os ponteiros. A marca é uma
 * propriedade do C gerado deste jogo, então quem a liga é a ponte, no mesmo momento. */
extern int g_psx_cps_mode;
__attribute__((constructor)) static void iss_modulo_marca_cps(void) { g_psx_cps_mode = 1; }

static const IssModuloApi *api(void)
{
    const IssModuloApi *a = iss_modulo_api_atual();
    return a ? a : iss_modulo_carregar();
}

/* ---- Resumo da execução (só desenvolvimento) --------------------------------
 * ISS_MODULO_RESUMO=<n>: a cada n entradas no código do jogo, imprime a contagem,
 * um hash da sequência de endereços e o CRC da RAM do jogo. Em --headless e sem
 * controle a execução é determinística: dois módulos do mesmo C gerado (clang e
 * tcc, por exemplo) têm de imprimir as mesmas linhas. A primeira linha diferente
 * mostra onde um compilador mudou o comportamento do jogo. */
extern uint8_t *g_psx_ram;
extern uint32_t g_psx_ram_mask;
static uint64_t s_resumo_n, s_resumo_cada, s_resumo_hash = 1469598103934665603ull;
static int s_resumo_lido;

static uint32_t crc32_ram(void)
{
    static uint32_t tab[256];
    if (!tab[1]) {
        for (uint32_t i = 0; i < 256; i++) {
            uint32_t c = i;
            for (int k = 0; k < 8; k++) c = (c >> 1) ^ (0xEDB88320u & (0u - (c & 1u)));
            tab[i] = c;
        }
    }
    uint32_t c = 0xFFFFFFFFu;
    const uint8_t *p = g_psx_ram;
    const uint32_t n = g_psx_ram_mask + 1u;
    for (uint32_t i = 0; p && i < n; i++) c = tab[(c ^ p[i]) & 0xFFu] ^ (c >> 8);
    return ~c;
}

static void resumo(uint32_t addr)
{
    if (!s_resumo_lido) {
        const char *v = getenv("ISS_MODULO_RESUMO");
        s_resumo_cada = v ? strtoull(v, NULL, 10) : 0;
        s_resumo_lido = 1;
    }
    if (!s_resumo_cada) return;
    s_resumo_hash = (s_resumo_hash ^ addr) * 1099511628211ull;
    if (++s_resumo_n % s_resumo_cada == 0) {
        fprintf(stderr, "[RESUMO] n=%llu seq=%016llx ram=%08x\n",
                (unsigned long long)s_resumo_n, (unsigned long long)s_resumo_hash, crc32_ram());
        fflush(stderr);
    }
}

/* ---- Verificação do instalador ----------------------------------------------
 * ISS_MODULO_VERIFICA=<n>: depois de n entradas no código do jogo sem travar,
 * imprime "ISS_MODULO_VERIFICA OK" e encerra com 0. O instalador roda o jogo assim
 * (--headless, com o disco do jogador) logo depois de montar o módulo; se não
 * receber o OK (na saída ou no arquivo de ISS_MODULO_VERIFICA_ARQ), volta para a
 * compilação com clang. */
static uint64_t s_verifica_n, s_verifica_ate;
static int s_verifica_lido;

static void verifica(void)
{
    if (!s_verifica_lido) {
        const char *v = getenv("ISS_MODULO_VERIFICA");
        s_verifica_ate = v ? strtoull(v, NULL, 10) : 0;
        s_verifica_lido = 1;
    }
    if (s_verifica_ate && ++s_verifica_n >= s_verifica_ate) {
        /* Também num arquivo (ISS_MODULO_VERIFICA_ARQ, relativo à pasta atual): no
         * Windows um programa de janela pode não ter saída padrão para o instalador ler. */
        const char *arq = getenv("ISS_MODULO_VERIFICA_ARQ");
        uint32_t ram = crc32_ram();
        FILE *f = (arq && arq[0]) ? fopen(arq, "w") : NULL;
        if (f) {
            fprintf(f, "ISS_MODULO_VERIFICA OK (%llu chamadas, RAM %08x)\n",
                    (unsigned long long)s_verifica_n, ram);
            fclose(f);
        }
        printf("ISS_MODULO_VERIFICA OK (%llu chamadas, RAM %08x)\n",
               (unsigned long long)s_verifica_n, ram);
        fflush(stdout);
        _Exit(0);
    }
}

int psx_dispatch_game_compiled(struct CPUState *cpu, uint32_t addr)
{
    if (!s_resumo_lido || s_resumo_cada) resumo(addr);
    if (!s_verifica_lido || s_verifica_ate) verifica();
    return api()->dispatch_game_compiled(cpu, addr);
}

int psx_game_address_in_text(uint32_t addr)
{
    return api()->game_address_in_text(addr);
}

int psx_game_is_function_entry(uint32_t addr)
{
    return api()->game_is_function_entry(addr);
}

int psx_game_text_native_ok(uint32_t addr)
{
    return api()->game_text_native_ok(addr);
}

int psx_game_text_native_ok_full(uint32_t addr)
{
    return api()->game_text_native_ok_full(addr);
}
