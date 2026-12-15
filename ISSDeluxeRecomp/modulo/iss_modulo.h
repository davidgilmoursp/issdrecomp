/* iss_modulo.h — fronteira entre o executável (runtime, compilado por nós) e o
 * módulo do jogo (C gerado do disco do jogador, compilado pelo tcc na instalação).
 *
 * O módulo não importa nada do executável (o tcc do Windows não importa variáveis
 * de um .exe sem dllimport, e o C gerado não pode ser editado). Cada símbolo do
 * runtime que o C gerado usa vira, na compilação do módulo, um ponteiro
 * (iss_modulo_redir.h, criado por construir_modulo.py):
 *     #define g_psx_ram (*iss_p_g_psx_ram)
 * O executável preenche esses ponteiros ao carregar o módulo, na ordem das listas
 * abaixo. O mecanismo é o mesmo no Windows e no Linux, de propósito: o que é testado
 * num vale para o outro. Importar os símbolos direto no Linux foi medido e não
 * mudou o desempenho (docs/CONCLUSOES.md).
 *
 * As listas são a única fonte: a ponte (iss_modulo_dispatch.c), a cola do módulo
 * (iss_modulo_cola.c) e construir_modulo.py leem daqui.
 *
 * Mudou uma lista, a ordem ou IssModuloApi? Aumente ISS_MODULO_VERSAO.
 * Lista conferida com `nm -u` nos objetos do C gerado (docs/PLANO_TCC.md).
 */
#ifndef ISS_MODULO_H
#define ISS_MODULO_H

#include <stdint.h>

#define ISS_MODULO_VERSAO 1u

/* Variáveis do runtime lidas ou escritas pelo C gerado. */
#define ISS_MODULO_DADOS(X) \
    X(g_debug_last_store_pc) \
    X(g_dma_exec_depth) \
    X(g_ds_recording) \
    X(g_event_step_conservative) \
    X(g_ls_mode) \
    X(g_ls_replay_active) \
    X(g_psx_cps_mode) \
    X(g_psx_cyc_batch) \
    X(g_psx_cyc_batch_limit) \
    X(g_psx_cyc_bb_defer) \
    X(g_psx_cyc_local_acc) \
    X(g_psx_gcs_batch) \
    X(g_psx_gcs_frac) \
    X(g_psx_gcs_recip_q16) \
    X(g_psx_last_fn_entry) \
    X(g_psx_load_delay) \
    X(g_psx_precise_slice) \
    X(g_psx_ram) \
    X(g_psx_ram_mask) \
    X(g_ram_read_watch_active) \
    X(psx_cycle_count) \
    X(psx_in_device_service) \
    X(psx_next_service_cycle)

/* Funções do runtime chamadas pelo C gerado. */
#define ISS_MODULO_FUNCOES(X) \
    X(dirty_ram_text_native_ok_ranges) \
    X(dirty_ram_text_native_ok_ranges_from) \
    X(gte_execute) \
    X(gte_precision_store_word) \
    X(gte_read_ctrl) \
    X(gte_read_data) \
    X(gte_write_ctrl) \
    X(gte_write_data) \
    X(psx_advance_cycles_slow) \
    X(psx_check_interrupts_at) \
    X(psx_check_interrupts_dispatch_entry) \
    X(psx_cyc_load_word_slow) \
    X(psx_devices_service_to_now) \
    X(psx_gte_read) \
    X(psx_gte_stall) \
    X(psx_load_delay_enabled) \
    X(psx_muldiv_set) \
    X(psx_muldiv_stall) \
    X(psx_mult_latency_s) \
    X(psx_mult_latency_u) \
    X(psx_restore_state_escape) \
    X(psx_slice_block_impl) \
    X(psx_syscall) \
    X(psx_unknown_dispatch) \
    X(psx_vsync_query_hle_try)

struct CPUState;

/* O único símbolo que o módulo exporta: iss_modulo_api. */
typedef struct IssModuloApi {
    uint32_t versao;        /* ISS_MODULO_VERSAO de quando o módulo foi compilado */
    uint32_t n_simbolos;    /* quantos ponteiros há em `simbolos` */
    const char *abi;        /* identidade do runtime para o qual foi compilado */
    void ***simbolos;       /* endereços dos ponteiros iss_p_*: dados, depois funções */
    int (*dispatch_game_compiled)(struct CPUState *cpu, uint32_t addr);
    int (*game_address_in_text)(uint32_t addr);
    int (*game_is_function_entry)(uint32_t addr);
    int (*game_text_native_ok)(uint32_t addr);
    int (*game_text_native_ok_full)(uint32_t addr);
} IssModuloApi;

#endif /* ISS_MODULO_H */
