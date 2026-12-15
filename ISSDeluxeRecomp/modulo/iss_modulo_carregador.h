/* Carregador do módulo do jogo (lado do executável). */
#ifndef ISS_MODULO_CARREGADOR_H
#define ISS_MODULO_CARREGADOR_H

#include "iss_modulo.h"

#ifdef __cplusplus
extern "C" {
#endif

/* O módulo já carregado, ou NULL. Barato: uma leitura atômica. */
const IssModuloApi *iss_modulo_api_atual(void);

/* Carrega o módulo que está ao lado do executável e liga os ponteiros. Nunca
 * devolve NULL: se o módulo falta ou é de outra versão, mostra o motivo e encerra. */
const IssModuloApi *iss_modulo_carregar(void);

#ifdef __cplusplus
}
#endif

#endif
