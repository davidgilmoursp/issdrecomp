/* Segunda parte do módulo de mentira: uma chamada de verdade a uma função do
 * runtime, com o protótipo real (cpu_state.h). */
#include <stdint.h>

extern uint32_t psx_mult_latency_u(uint32_t rs);

uint32_t iss_autoteste_chama(uint32_t v) { return psx_mult_latency_u(v); }
