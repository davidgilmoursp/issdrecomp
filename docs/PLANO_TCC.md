# Plano: instalar com tcc em vez de clang

> **Situação (14/12/2026):** fases 1, 2, 4, 5 e 7 feitas e testadas no Linux; fase 3
> (Windows) implementada, com o tcc de Windows testado no wine, mas ainda sem rodar o jogo
> num Windows de verdade. O Mac ficou no fluxo do clang e o jogo inteiro é beta, então não
> há grupo de beta separado (fase 6). Resultados em [CONCLUSOES.md](CONCLUSOES.md),
> seção "Instalação com tcc: módulo do jogo". Custo real medido: +40 a 45% de CPU (não
> os ~20% estimados abaixo).

Objetivo: o jogador escolhe o disco e o jogo fica pronto em poucos minutos, sem baixar
compilador, sem 15 a 60 min de compilação e sem estourar a memória. A regra legal não muda:
o código do jogo continua sendo gerado e compilado na máquina do jogador, a partir do disco
dele. O pacote só leva código nosso, ferramentas livres e o OpenBIOS (que já vai hoje).

Base: estudo de 14/12/2026 em [CONCLUSOES.md](CONCLUSOES.md) (tcc compila o C gerado em 23 s,
com 59 MB de RAM e sem erros; o jogo roda com ~20% a mais de CPU por quadro).

## Como fica a instalação

| Hoje (v0.1.6) | Com tcc |
|---|---|
| Baixa cmake + clang + Python (~200 MB) | Nada: tudo vem no pacote |
| [4/7] Gera o C (2 a 5 min) | Igual |
| [5/7] Compila o runtime **e** o jogo com clang (15 a 60 min, ~0,5 GB por compilação) | Compila só o jogo com tcc (~1 a 3 min, ~60 MB) e liga um módulo (`game.dll` / `game.so`) |
| Exige ~6 GB livres | ~3 GB durante a instalação; o C gerado (2,1 GB) pode ser apagado no fim |
| Pacote de 40 MB, só fontes | Pacote por sistema (~100 a 150 MB) com o runtime já compilado |

## O que o estudo já mostrou sobre a fronteira runtime ↔ jogo

- O código gerado usa **48 símbolos do runtime** (+ `memcpy`): `g_psx_ram`, os contadores
  de ciclo, as funções da GTE, `psx_syscall`, `psx_check_interrupts_*` e outros. As outras
  ~7.300 referências são entre partes do próprio jogo.
- O runtime chama **5 funções** do jogo: `psx_dispatch_game_compiled`,
  `psx_game_address_in_text`, `psx_game_is_function_entry`, `psx_game_text_native_ok` e
  `psx_game_text_native_ok_full` (em `fntrace.c`, `dirty_ram_interp.c`,
  `psx_bios_module.c`, `overlay_loader.c` e no dispatch do OpenBIOS).
- O psxrecomp já sabe montar o runtime **sem o código do jogo** (o "setup host" de
  `runtime.cmake`, com `game_dispatch_compat.c` cobrindo o dispatch ausente).
- Os overlays já fazem "C gerado → tcc → DLL → carregada pelo runtime" no Windows e no
  Linux, inclusive com globais passadas por ponteiro (`PSX_OVERLAY_DLL_BUILD` em
  `cpu_state.h`).

Uma interface pequena assim deixa o "módulo do jogo" viável sem reescrever o framework.

## Fases

Cada fase termina num critério verificável. Se uma fase falhar no critério, paramos e
reavaliamos antes de seguir. As mudanças no psxrecomp vão como patch em `mods/patches/`
(regra do projeto), e o C gerado nunca é editado à mão.

### Fase 1 — Módulo do jogo no Linux (prova de conceito)

1. Runtime montado sem o código do jogo, com um carregador que abre `game.so` na partida e
   liga as 5 funções por ponteiro (no lugar dos stubs de `game_dispatch_compat.c`).
2. Executável exporta os 48 símbolos (`-Wl,--export-dynamic-symbol` ou lista de exportação
   gerada a partir do `decls.h`).
3. Script que compila os 381 arquivos com o tcc do `overlay_toolchain` em paralelo (limite
   pela RAM, como no v0.1.6) e liga `game.so` com `tcc -shared`.
4. Chave de compatibilidade: o módulo guarda o hash dos cabeçalhos do runtime (o mesmo
   "codegen hash" dos overlays); se o runtime mudar, o setup recompila o módulo.

**Critério:** o jogo chega a uma partida; benchmark no ritmo real (`--hidden-window`,
`PSX_RUNTIME_PERF_DIAG=1`) com no máximo +25% de CPU sobre o clang; instalação do zero em
menos de 10 min nesta máquina.

### Fase 2 — Fidelidade (o tcc não pode mudar o jogo)

1. Gravar 2 ou 3 partidas completas com o build clang (gravação de diagnóstico do runtime).
2. Reproduzir no build tcc com `tools/replay_diagnostics.py`, que confere o digest da RAM a
   cada VBlank e para na primeira diferença. Hoje ele recusa build diferente da gravação:
   precisa de uma opção de desenvolvedor para aceitar outro build do **mesmo** código gerado.
3. Comparar também imagem (`gpu_frame_diff.py`) em alguns quadros.

**Critério:** zero divergência nas gravações. Uma divergência é investigada até a causa
(bug do tcc 0.9.27 ou comportamento indefinido no C gerado) antes de seguir.

### Fase 3 — Windows

1. `ISSDeluxe_Recompiled.exe` exporta os 48 símbolos (lista `.def` no link com `lld-link`).
2. `game.dll` compilada pelo tcc do Windows (o mesmo `tcc-0.9.27-win64` dos overlays),
   importando do `.exe` por um `.def`. Se o tcc não importar bem as **variáveis** do `.exe`,
   usar o caminho dos overlays: globais por ponteiro (`#define g_x (*g_x_p)`), ligados pelo
   carregador.
3. Medir no Windows o tempo de instalação e a CPU por quadro, e ver se o Windows Defender
   implica com a DLL recém-gerada (os overlays já passam por isso).

**Critério:** mesmo da Fase 1, no PC Windows de desenvolvimento, e a gravação da Fase 2
reproduzida sem divergência.

### Fase 4 — Pacote com runtime pronto (CI)

1. `package.yml` passa a compilar, para Windows e Linux: o runtime sem o jogo, o
   `psxrecomp-game` (gerador), o OpenBIOS recompilado e o `overlay_toolchain` (Python + tcc).
2. Gera um zip por sistema: `iss-deluxe-recomp-windows.zip` e `iss-deluxe-recomp-linux.zip`.
   No Linux, compilar com o sysroot do pacote portátil para rodar em distros antigas.
3. O macOS continua com o fluxo atual (código-fonte + clang): o tcc 0.9.27 não gera Mach-O.
4. `make_package.py` continua recusando disco, BIOS, C gerado e saves.

**Critério:** o zip de cada sistema, extraído numa máquina limpa, instala sem baixar nada.

### Fase 5 — Novo setup

Etapas novas no `setup.ps1` / `setup.sh` (o instalador com janela só troca os textos):

1. Confere o computador (sem a checagem de ferramentas).
2. Prepara o disco (igual).
3. Gera o C com o gerador pronto (igual ao [4/7] de hoje).
4. Compila o jogo com tcc, com a barra "parte X de Y" (381 partes).
5. Liga o módulo, apaga o C gerado e confere a chave de compatibilidade.
6. ModKit e atalhos (igual).

Manter `--otimizado` / "Compilar com mais desempenho" usando o fluxo clang atual, para quem
quiser os 20% de volta ou tiver PC no limite.

**Critério:** instalação completa testada em Windows e Linux; atualização de uma versão
anterior (v0.1.x → nova) sem reinstalar do zero.

### Fase 6 — Beta e decisão final

1. Pre-release (`v0.2.0-beta`) só para quem relatou problemas de instalação.
2. Pedir a quem tiver PC fraco o log de `PSX_RUNTIME_PERF_DIAG=1` durante uma partida. Isso
   mede a folga real, que hoje é só estimativa.
3. Com os relatos: tornar o tcc padrão para todos, ou padrão só abaixo de certa configuração.

**Critério:** nenhum relato de instalação travada; nenhum relato de lentidão que o modo
`--otimizado` não resolva.

### Fase 7 — Documentação e divulgação

README (passo a passo novo, tabela de tempos), `release-notes.md` em PT/EN/ES, CONCLUSOES e
DESENVOLVIMENTO. Para divulgar, seguir a seção 3 de `Marketing/BRIEFING.md`.

## Riscos

| Risco | Efeito | O que fazer |
|---|---|---|
| tcc 0.9.27 compila algo errado | Comportamento diferente do clang | Fase 2 pega antes de lançar; o fluxo clang continua como saída |
| PC fraco perde velocidade cheia (+20% de CPU) | Jogo mais lento em Celeron/Pentium de entrada | Modo `--otimizado`; Fase 6 mede a folga real |
| Indireção da DLL custa mais que o +20% medido (ligação estática) | Perda maior de desempenho | Medido na Fase 1 e na Fase 3; critério de +25% |
| Antivírus bloqueia a DLL gerada | Jogo não abre | Testar na Fase 3; mensagem clara no setup |
| Runtime e módulo de versões diferentes | Travamento ao abrir | Chave de compatibilidade (Fase 1) e recompilação automática |
| Pacote maior (~100 a 150 MB por sistema) | Download maior | Aceitável: some o download de 200 MB de ferramentas |
| CI mais pesado (compilar 2 sistemas) | Release mais demorada | Cache de ferramentas no CI |

## Ordem e decisões pendentes

As Fases 1 e 2 decidem tudo: se o módulo carrega, cabe em +25% e não diverge, o resto é
engenharia conhecida. Recomendo fazer só elas primeiro e voltar com os números.

Decisões que são suas:
- Aceitar ~20% a mais de CPU como padrão, com o clang como opção.
- O Mac continuar no fluxo atual.
- Quem entra no beta (Fase 6).
