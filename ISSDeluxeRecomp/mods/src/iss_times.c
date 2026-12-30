/*
 * iss.times: times criados e selecoes editadas na aba "Times" do ModKit.
 *
 * O ISS so conhece 42 times (36 selecoes + 6 combinados) e todas as tabelas
 * dele tem esse tamanho, entao um time criado nao ganha um numero novo: ele
 * ocupa a VAGA de um dos 6 combinados. A tela de escolha ja tem uma 7a pagina
 * para eles (ALLSTAR), escondida enquanto os combinados nao sao liberados
 * (bit 0x80 de 0x801DE984; ver 0x80070320). Com times criados no pacote, o mod
 * liga esse bit so enquanto a tela de escolha esta aberta, e a pagina passa a
 * mostrar os times criados (R1/L1 chega nela como em qualquer pagina). Com menos
 * de 6 times, eles se repetem ate completar a pagina; com mais, SELECT sobre uma
 * bandeira da pagina troca qual time criado ocupa aquela posicao. Como cada
 * posicao e um numero de time proprio, time criado x time criado funciona, e as
 * 36 selecoes ficam intactas. O jogo continua vendo o mesmo numero de time; so
 * os dados daquela vaga mudam:
 *
 *  - RAM: nomes dos 20 jogadores (0x801CB098), atributos (registro de 7 bytes
 *    apontado por 0x80119D48 e a copia compacta em 0x801FBBE0) e o letreiro
 *    (tabela 0x8011EFC4, indexada pela posicao na tela de escolha), que e um
 *    quadro de sprite montado com a fonte 8x16 do proprio jogo;
 *  - acabamento do uniforme: a tabela u16[42] em 0x80117BE0 escolhe, por time,
 *    os 8 tiles fixos (pagina 0 da folha dos jogadores) que o montador de quadros
 *    (0x8001A540, pecas 0x6018-0x601F) desenha por cima da gola, do peito e dos
 *    ombros, com os indices 10/12-15 da paleta da cabeca; 0 = sem acabamento (o
 *    jogo pula a peca, como ja faz com ENG, AUS, CZE e URU). A vaga recebe o
 *    acabamento da selecao-base do time, ou 0 com TF_NO_TRIM (o uniforme pintado
 *    no ModKit aparece inteiro);
 *  - imagens: bandeira (6x80 palavras, 4 bpp), paleta da bandeira, nome pequeno
 *    do placar (32x8 no atlas de nomes), foto (24 faixas de 96x3) e a linha de
 *    512 bytes com as cores do uniforme. Todas passam por LoadImage
 *    (0x800F956C). O plugin observa a chamada, reconhece a imagem ORIGINAL pelo
 *    conteudo que esta saindo da RAM e troca os bytes ali mesmo, antes do
 *    envio; a funcao original roda em seguida, no tempo de sempre. As copias
 *    VRAM->VRAM que o jogo faz depois (placar da partida) levam a imagem ja
 *    trocada.
 *
 * Edicoes de selecao (aba Times do ModKit, clicando numa selecao) usam o mesmo
 * caminho: sao registros "fixos", presos a vaga da propria selecao; ficam no
 * lugar da selecao original e nao sao trocados com SELECT.
 *
 * Uniformes desenhados no jogador virado para a esquerda: ver "estampa sem
 * espelho", mais abaixo. Terceira aparencia (pele/cabelo) por time: ver
 * "aparencia 3". Pele e cabelo proprios de um jogador: ver "aparencia propria".
 *
 * As imagens originais decodificadas e os times novos vem de
 * <pasta do exe>/times/pack.bin, gravado pelo ModKit a partir do disco do
 * usuario. A escalacao (qual time ocupa qual vaga) fica em times/vagas.txt.
 * Sem pack.bin o mod nao faz nada.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#include <windows.h>
#elif defined(__APPLE__)
#include <unistd.h>
#include <mach-o/dyld.h>
#else
#include <unistd.h>
#endif

#include "cpu_state.h"
#include "func_override.h"
#include "gpu.h"
#include "host_osd.h"
#include "iss_mods.h"
#include "mod_plugins.h"

#define NAT      36          /* selecoes */
#define SLOTS    42          /* selecoes + combinados */
#define PAGE_N   6           /* posicoes da pagina de times criados (os combinados) */
#define PLAYERS  20
#define MAX_TEAMS 64

/* ---- enderecos do SLES_005.11 --------------------------------------------- */
#define FN_LOADIMAGE   0x800F956Cu   /* LoadImage(RECT*, u_long*) */
#define FN_TEAM_PANEL  0x8006F8D4u   /* painel do time na tela de escolha; a0 = posicao */
#define ORDER_TABLE    0x8011F114u   /* u16[42]: posicao na tela -> selecao */
#define NAME_PTRS      0x80125AD0u   /* u32[36] -> u32[20] -> nome */
#define NAMES_RAM      0x801CB098u   /* 42 x 20 x 9 bytes */
#define UNLOCK_BYTE    0x801DE984u   /* bit 0x80: combinados liberados (7a pagina) */
#define UNLOCK_BIT     0x80u
#define PAGE_TITLE     0x8017D4CCu   /* texto "ALLSTAR" (8 bytes com o zero): titulo da 7a pagina */
#define STAT_PTRS      0x80119D48u   /* u32[42] -> 20 x 7 bytes */
#define STATS_RAM      0x801FBBE0u   /* 42 x 90 bytes (copia compacta) */
#define BANNER_TABLE   0x8011EFC4u   /* u32[42] por posicao na tela */
#define TRIM_TABLE     0x80117BE0u   /* u16[42]: tile-base do acabamento do uniforme de cada time (0 = nenhum) */
#define INIT_FLAG      0x8017D304u   /* byte: tabelas da RAM ja copiadas (gp+36) */
#define PHOTO_COUNTER  0x8017D48Cu   /* u16: faixa da foto em decodificacao (gp+428) */
#define PAD_HELD       0x801FEDD8u   /* u16 por jogador, a cada 8 bytes */
#define PAD_SELECT     0x0100u       /* o jogo guarda os dois bytes do controle trocados */
#define MATCH_TEAM_A   0x801C7BBCu   /* u16: selecao do time A da partida */
#define MATCH_TEAM_B   0x801C7C54u

#define FLAG_BYTES   960
#define STRIPS       24
#define STRIP_BYTES  576
#define ROW_BYTES    512
#define ATLAS_BYTES  8192
#define LABEL_BYTES  128

typedef struct Orig {
    uint8_t  ci[SLOTS], lu[SLOTS], lv[SLOTS];
    uint32_t banner[SLOTS];                /* por posicao na tela */
    uint8_t  stats[NAT][PLAYERS * 7];
    uint8_t  kit[SLOTS][ROW_BYTES];
    uint8_t  clut[3][ROW_BYTES];
    uint8_t  atlas[ATLAS_BYTES];
    uint8_t  flag[NAT][FLAG_BYTES];
    uint8_t  photo[NAT][STRIPS][STRIP_BYTES];
} Orig;

typedef struct Team {
    char    id[24];
    char    name[48];
    char    banner[12];
    int32_t slot, base;
    uint32_t flags;                        /* TF_* */
    uint8_t names[PLAYERS][9];
    uint8_t stats[PLAYERS][7];
    uint8_t kit[ROW_BYTES];
    uint8_t fclut[32];
    uint8_t flag[FLAG_BYTES];
    uint8_t label[LABEL_BYTES];
    uint8_t photo[STRIPS][STRIP_BYTES];
} Team;

#define TF_FIXED        1u   /* edicao de selecao: presa a vaga `slot` */
#define TF_KEEP_BANNER  2u   /* usa o letreiro original da vaga */
#define TF_NO_TRIM      4u   /* sem o acabamento do uniforme (gola/peito) da selecao */

/* Linha de cores de uma selecao trocada por outro mod (uniformes do ModKit). */
#define MAX_ALT_KITS 144
typedef struct AltKit { uint32_t team; uint8_t line[ROW_BYTES]; } AltKit;

static Orig *s_orig;
static AltKit *s_alt;
static int   s_nalt;
static Team *s_team;
static int   s_nteam;
static int   s_on;                 /* mod ativo e pack carregado */
static int   s_occ[SLOTS];         /* time em cada vaga, ou -1 (original) */
static int   s_home[SLOTS];        /* registro fixo (edicao) de cada selecao, ou -1 */
static int   s_cust[MAX_TEAMS];    /* times criados (nao fixos), na ordem do pacote */
static int   s_ncust;
static int   s_unlock_set;         /* o mod ligou o bit dos combinados */
static uint8_t s_unlock_orig;      /* valor original do bit */
static uint8_t s_order[42], s_disp[42];
static int   s_tables_ok;
static uint16_t s_trim_orig[SLOTS];  /* tabela de acabamentos como o jogo a carregou */
static int   s_trim_ok;
static int   s_adopt;              /* savestate carregado: a escalacao vem da RAM */
static uint32_t s_banner_mem;      /* memoria do mod: um quadro de letreiro por time */
#define BANNER_DEF_BYTES 80

static uint32_t s_vb;              /* vblanks desde a ativacao */
static uint32_t s_panel_vb;        /* ultimo vblank em que o painel foi desenhado */
static int   s_hover = -1;         /* posicao sob o cursor na tela de escolha */
static uint16_t s_pad_prev;
static int   s_refresh[SLOTS];     /* vagas com imagens a reenviar */
static int   s_cmd_cycle, s_cmd_set_slot = -1, s_cmd_set_team;
static char  s_dir[1100];

/* contadores de diagnostico (mod_cmd iss.times) */
static struct { uint32_t calls, flag, strip, kit, clut, atlas, ambiguous, refresh, skipped, rebuilt; } s_n;
static struct { int16_t x, y, w, h; uint8_t kind; } s_ring[32];
static unsigned s_ring_n;

/* ---- arquivos ---------------------------------------------------------------- */
static int exe_dir(char *out, size_t cap) {
#ifdef _WIN32
    DWORD n = GetModuleFileNameA(NULL, out, (DWORD)cap);
    if (!n || n >= cap) return 0;
#elif defined(__APPLE__)
    uint32_t size = (uint32_t)cap;
    if (_NSGetExecutablePath(out, &size) != 0) return 0;
    char resolved[4096];
    if (realpath(out, resolved)) snprintf(out, cap, "%s", resolved);
#else
    ssize_t n = readlink("/proc/self/exe", out, cap - 1);
    if (n <= 0) return 0;
    out[n] = 0;
#endif
    char *s = strrchr(out, '\\');
    char *s2 = strrchr(out, '/');
    if (s2 > s) s = s2;
    if (!s) return 0;
    *s = 0;
    return 1;
}

static int rd(FILE *f, void *p, size_t n) { return fread(p, 1, n, f) == n; }

static int pack_load(void) {
    char path[1200];
    snprintf(path, sizeof path, "%s/times/pack.bin", s_dir);
    FILE *f = fopen(path, "rb");
    if (!f) return 0;
    char magic[8];
    uint32_t n = 0, nat = 0;
    int ok = rd(f, magic, 8) && memcmp(magic, "ISSTIME5", 8) == 0 && rd(f, &n, 4) && rd(f, &nat, 4) &&
             nat == SLOTS && n <= MAX_TEAMS;
    Orig *o = ok ? (Orig *)malloc(sizeof *o) : NULL;
    Team *t = (ok && n) ? (Team *)calloc(n, sizeof *t) : NULL;
    ok = ok && o && (t || !n);
    ok = ok && rd(f, o->ci, SLOTS) && rd(f, o->lu, SLOTS) && rd(f, o->lv, SLOTS) && rd(f, o->banner, sizeof o->banner) &&
         rd(f, o->stats, sizeof o->stats) && rd(f, o->kit, sizeof o->kit) && rd(f, o->clut, sizeof o->clut) &&
         rd(f, o->atlas, sizeof o->atlas) && rd(f, o->flag, sizeof o->flag) && rd(f, o->photo, sizeof o->photo);
    uint32_t nalt = 0;
    ok = ok && rd(f, &nalt, 4) && nalt <= MAX_ALT_KITS;
    AltKit *alt = (ok && nalt) ? (AltKit *)calloc(nalt, sizeof *alt) : NULL;
    ok = ok && (alt || !nalt);
    for (uint32_t i = 0; ok && i < nalt; i++)
        ok = rd(f, &alt[i].team, 4) && rd(f, alt[i].line, ROW_BYTES) && alt[i].team < SLOTS;
    for (uint32_t i = 0; ok && i < n; i++) {
        Team *q = &t[i];
        ok = rd(f, q->id, 24) && rd(f, q->name, 48) && rd(f, q->banner, 12) && rd(f, &q->slot, 4) && rd(f, &q->base, 4) &&
             rd(f, &q->flags, 4) &&
             rd(f, q->names, sizeof q->names) && rd(f, q->stats, sizeof q->stats) && rd(f, q->kit, ROW_BYTES) &&
             rd(f, q->fclut, 32) && rd(f, q->flag, FLAG_BYTES) && rd(f, q->label, LABEL_BYTES) &&
             rd(f, q->photo, sizeof q->photo);
        q->id[23] = q->name[47] = q->banner[11] = 0;
    }
    fclose(f);
    for (int i = 0; ok && i < SLOTS; i++)
        if (o->ci[i] >= 48 || o->lu[i] > 96 || (o->lu[i] & 3) || o->lv[i] > 120) ok = 0;
    if (!ok) { free(o); free(t); free(alt); return 0; }
    free(s_orig); free(s_team); free(s_alt);
    s_orig = o; s_team = t; s_nteam = (int)n;
    s_alt = alt; s_nalt = (int)nalt;
    for (int i = 0; i < SLOTS; i++) s_home[i] = -1;
    s_ncust = 0;
    for (int i = 0; i < s_nteam; i++) {
        Team *q = &s_team[i];
        if (q->flags & TF_FIXED) {
            if (q->slot >= 0 && q->slot < NAT && s_home[q->slot] < 0) { s_home[q->slot] = i; continue; }
            q->flags = 0;                /* vaga invalida ou repetida: vira time criado */
        }
        s_cust[s_ncust++] = i;
    }
    return 1;
}

static int is_fixed(int t) { return t >= 0 && t < s_nteam && (s_team[t].flags & TF_FIXED); }

static int team_by_id(const char *id) {
    for (int i = 0; i < s_nteam; i++) if (strcmp(s_team[i].id, id) == 0) return i;
    return -1;
}

/* Selecoes: ocupante padrao (a edicao, se houver). Pagina de times criados:
 * os times em ordem, repetidos ate completar as 6 posicoes; times/vagas.txt
 * ("vaga=id", vagas 36..41) guarda as trocas feitas com SELECT. */
static int is_fixed(int t);
static void slots_load(void) {
    char path[1200], line[128];
    for (int i = 0; i < SLOTS; i++) s_occ[i] = i < NAT ? s_home[i] : (s_ncust ? s_cust[(i - NAT) % s_ncust] : -1);
    snprintf(path, sizeof path, "%s/times/vagas.txt", s_dir);
    FILE *f = fopen(path, "r");
    if (!f) return;
    while (fgets(line, sizeof line, f)) {
        char *eq = strchr(line, '=');
        if (!eq) continue;
        *eq++ = 0;
        eq[strcspn(eq, "\r\n")] = 0;
        const int s = atoi(line), t = team_by_id(eq);
        if (s < NAT || s >= SLOTS || t < 0 || is_fixed(t)) continue;   /* so a pagina de times criados */
        s_occ[s] = t;
    }
    fclose(f);
}

static void slots_save(void) {
    char path[1200];
    snprintf(path, sizeof path, "%s/times/vagas.txt", s_dir);
    FILE *f = fopen(path, "w");
    if (!f) return;
    for (int i = NAT; i < SLOTS; i++)
        if (s_occ[i] >= 0) fprintf(f, "%d=%s\n", i, s_team[s_occ[i]].id);
    fclose(f);
}

/* ---- RAM do jogo ----------------------------------------------------------------- */
static void wr_bytes(uint32_t a, const uint8_t *p, unsigned n) {
    for (unsigned i = 0; i < n; i++)
        if (psx_mod_read_byte(a + i) != p[i]) psx_mod_write_byte(a + i, p[i]);
}

/* A tabela de ordem vem do jogo; so vale se for uma permutacao de 0..41. */
static int tables_read(void) {
    uint8_t seen[42] = {0};
    for (int d = 0; d < 42; d++) {
        const uint32_t t = psx_mod_read_half(ORDER_TABLE + 2u * d);
        if (t >= 42 || seen[t]) return 0;
        seen[t] = 1;
        s_order[d] = (uint8_t)t;
        s_disp[t] = (uint8_t)d;
    }
    return 1;
}

static void write_stats(int slot, const uint8_t *st /* 20 x 7 */) {
    const uint32_t rec = psx_mod_read_word(STAT_PTRS + 4u * slot);
    if ((rec >> 24) != 0x80) return;
    wr_bytes(rec, st, PLAYERS * 7);
    uint8_t packed[90];
    for (int j = 0; j < PLAYERS / 2; j++) {
        const uint8_t *a = st + 14 * j, *b = a + 7;
        memcpy(packed + 9 * j, a, 4);
        memcpy(packed + 9 * j + 4, b, 4);
        packed[9 * j + 8] = (uint8_t)(((a[4] & 15) << 4) | (b[4] & 15));
    }
    wr_bytes(STATS_RAM + 90u * slot, packed, 90);
}

/* Letreiro: duas pecas 8x8 por letra (fonte 8x16 da pagina 512: A-P na linha
 * de tiles 0x80, Q-Z e o ponto na 0xA0), centrado como os originais. */
static void write_banner_def(int team) {
    uint8_t def[BANNER_DEF_BYTES];
    const char *s = s_team[team].banner;
    int len = (int)strlen(s);
    if (len > 8) len = 8;
    int n = 0, o = 1;
    for (int i = 0; i < len; i++) {
        const char ch = s[i];
        int g;
        if (ch >= 'A' && ch <= 'Z') g = ch - 'A';
        else if (ch == '.') g = 26;
        else continue;
        const uint8_t top = (uint8_t)(g < 16 ? 0x80 + g : 0xA0 + (g - 16));
        const uint8_t dx = (uint8_t)(36 - 4 * len + 8 * i);
        if (n == 0) { def[o++] = 0x0A; def[o++] = dx; def[o++] = 8; def[o++] = (uint8_t)(top + 0x10); def[o++] = 0; }
        else        { def[o++] = 0x2A; def[o++] = dx; def[o++] = 8; def[o++] = (uint8_t)(top + 0x10); }
        def[o++] = 0x2A; def[o++] = dx; def[o++] = 0; def[o++] = top;
        n += 2;
    }
    if (!n) { def[o++] = 0x0A; def[o++] = 28; def[o++] = 8; def[o++] = 0xBA; def[o++] = 0; n = 1; }
    def[0] = (uint8_t)n;
    wr_bytes(s_banner_mem + (uint32_t)team * BANNER_DEF_BYTES, def, (unsigned)o);
}

/* Acabamento do uniforme da vaga: o da selecao-base do time (ou nenhum com
 * TF_NO_TRIM); sem time novo, o original da vaga. */
static void write_trim(int slot, int t) {
    if (!s_trim_ok) return;
    uint16_t v = s_trim_orig[slot];
    if (t >= 0) {
        const int base = s_team[t].base;
        v = (s_team[t].flags & TF_NO_TRIM) ? 0 : (base >= 0 && base < SLOTS ? s_trim_orig[base] : v);
    }
    if (psx_mod_read_half(TRIM_TABLE + 2u * slot) != v) psx_mod_write_half(TRIM_TABLE + 2u * slot, v);
}

/* Escreve na RAM os dados de quem ocupa a vaga (time novo ou a selecao). */
static void apply_slot(int slot) {
    const int t = s_occ[slot];
    const uint32_t names = NAMES_RAM + 180u * slot;
    write_trim(slot, t);
    if (t >= 0) {
        for (int i = 0; i < PLAYERS; i++) wr_bytes(names + 9u * i, s_team[t].names[i], 9);
        write_stats(slot, &s_team[t].stats[0][0]);
        if (s_team[t].flags & TF_KEEP_BANNER)
            psx_mod_write_word(BANNER_TABLE + 4u * s_disp[slot], s_orig->banner[s_disp[slot]]);
        else if (s_banner_mem) {
            write_banner_def(t);
            psx_mod_write_word(BANNER_TABLE + 4u * s_disp[slot], s_banner_mem + (uint32_t)t * BANNER_DEF_BYTES);
        }
    } else if (slot < NAT) {
        const uint32_t list = psx_mod_read_word(NAME_PTRS + 4u * slot);
        for (int i = 0; i < PLAYERS && (list >> 24) == 0x80; i++) {
            const uint32_t p = psx_mod_read_word(list + 4u * i);
            uint8_t nm[9] = {0};
            for (int k = 0; k < 8 && (p >> 24) == 0x80; k++) {
                nm[k] = psx_mod_read_byte(p + k);
                if (!nm[k]) break;
            }
            wr_bytes(names + 9u * i, nm, 9);
        }
        write_stats(slot, s_orig->stats[slot]);
        psx_mod_write_word(BANNER_TABLE + 4u * s_disp[slot], s_orig->banner[s_disp[slot]]);
    }
}

/* Vaga cuja RAM tem dados de um time novo (letreiro na memoria do mod)? */
static int slot_ram_is_custom(int slot) {
    const uint32_t p = psx_mod_read_word(BANNER_TABLE + 4u * s_disp[slot]);
    return p != s_orig->banner[s_disp[slot]];
}

/* Depois de carregar um savestate: descobre pela RAM quem ocupava cada vaga
 * (o letreiro aponta para o quadro do time na memoria do mod) e confirma pelos
 * nomes dos jogadores. O que nao bater fica com a escalacao atual. */
static void adopt_from_ram(void) {
    int occ[SLOTS], changed = 0;
    for (int s = 0; s < SLOTS; s++) {
        occ[s] = s_occ[s];
        const uint32_t p = psx_mod_read_word(BANNER_TABLE + 4u * s_disp[s]);
        /* letreiro original: selecao original ou edicao que mantem o letreiro */
        if (p == s_orig->banner[s_disp[s]]) { if (s < NAT) occ[s] = s_home[s]; continue; }
        if (!s_banner_mem || p < s_banner_mem || (p - s_banner_mem) % BANNER_DEF_BYTES) continue;
        const uint32_t t = (p - s_banner_mem) / BANNER_DEF_BYTES;
        if (t >= (uint32_t)s_nteam) continue;
        if (s < NAT ? s_home[s] != (int)t : is_fixed((int)t)) continue;
        int same = 1;
        for (int i = 0; i < PLAYERS && same; i++)
            for (int k = 0; k < 9; k++)
                if (psx_mod_read_byte(NAMES_RAM + 180u * s + 9u * i + k) != s_team[t].names[i][k]) { same = 0; break; }
        if (same) occ[s] = (int)t;
    }
    for (int s = 0; s < SLOTS; s++)
        if (occ[s] != s_occ[s]) { s_occ[s] = occ[s]; changed = 1; }
    if (changed) slots_save();
}

/* O jogo remonta os elencos dos combinados (vagas 36..41, nomes e atributos
 * copiados de jogadores das selecoes) ao abrir a tela de escolha de times, por
 * cima do que o mod escreveu. Confere a vaga contra o time criado que a ocupa. */
static int custom_slot_intact(int slot) {
    const int t = s_occ[slot];
    const uint32_t names = NAMES_RAM + 180u * slot;
    for (int i = 0; i < PLAYERS; i++)
        for (int k = 0; k < 9; k++)
            if (psx_mod_read_byte(names + 9u * i + k) != s_team[t].names[i][k]) return 0;
    const uint32_t rec = psx_mod_read_word(STAT_PTRS + 4u * slot);
    if ((rec >> 24) != 0x80) return 1;
    const uint8_t *st = &s_team[t].stats[0][0];
    for (unsigned i = 0; i < PLAYERS * 7; i++)
        if (psx_mod_read_byte(rec + i) != st[i]) return 0;
    return 1;
}

static void keep_custom_slots(void) {
    for (int s = NAT; s < SLOTS; s++)
        if (s_occ[s] >= 0 && !custom_slot_intact(s)) { apply_slot(s); s_n.rebuilt++; }
}

/* Reescreve todas as vagas: as ocupadas recebem o time novo; as livres voltam a
 * selecao se a RAM ainda tiver um time novo (savestate salvo com outra escalacao). */
static void apply_all(void) {
    for (int s = 0; s < SLOTS; s++) {
        if (s >= NAT && s_occ[s] < 0) continue;     /* combinado sem time criado: intacto */
        if (s_occ[s] >= 0 || slot_ram_is_custom(s)) apply_slot(s);
    }
}

/* ---- imagens: troca no caminho de LoadImage ------------------------------------- */
static void ring_note(int x, int y, int w, int h, int kind) {
    unsigned i = s_ring_n++ % 32u;
    s_ring[i].x = (int16_t)x; s_ring[i].y = (int16_t)y; s_ring[i].w = (int16_t)w; s_ring[i].h = (int16_t)h;
    s_ring[i].kind = (uint8_t)kind;
}

static int in_ram(uint32_t a, uint32_t n) {
    const uint32_t p = a & 0x1FFFFFFFu;
    return a < 0xC0000000u && p < 0x200000u && n <= 0x200000u - p;
}

static void fetch(uint32_t src, uint8_t *buf, unsigned n) {
    for (unsigned i = 0; i < n; i += 4) {
        const uint32_t w = psx_mod_read_word(src + i);
        memcpy(buf + i, &w, 4);
    }
}

/* Posicao na tela a partir do lugar da bandeira no deposito da tela de escolha:
 * linhas de 20 bandeiras (x = 256 + 6*i, +2 a cada 5), 80 de altura. */
static int flag_store_display(int x, int y) {
    if (x < 256 || x >= 384 || y < 256 || y >= 496 || (y - 256) % 80) return -1;
    const int dx = x - 256;
    if ((dx % 32) % 6 || (dx % 32) / 6 >= 5) return -1;
    return 20 * ((y - 256) / 80) + (dx / 32) * 5 + (dx % 32) / 6;
}

static void on_flag(uint32_t src, int x, int y) {
    static uint8_t buf[FLAG_BYTES];
    fetch(src, buf, FLAG_BYTES);
    int found = -1, count = 0;
    const int d = flag_store_display(x, y);
    int by_pos = (d >= 0 && d < SLOTS) ? s_order[d] : -1;
    /* Partida aberta sem passar pela tela de escolha (demonstracao, campeonatos):
     * as duas bandeiras vao direto para a pagina do placar, na ordem dos times. */
    if (by_pos < 0 && y == 128 && (x == 400 || x == 406)) {
        const uint32_t id = psx_mod_read_half(x == 400 ? MATCH_TEAM_A : MATCH_TEAM_B);
        if (id < SLOTS) by_pos = (int)id;
    }
    /* Pagina de times criados (combinados): vale a posicao, sem comparar conteudo. */
    if (by_pos >= NAT && by_pos < SLOTS) {
        if (s_occ[by_pos] < 0) return;
        s_n.flag++;
        ring_note(x, y, 6, 80, 1);
        (void)psx_mod_host_write_ram(src, s_team[s_occ[by_pos]].flag, FLAG_BYTES);
        return;
    }
    for (int t = 0; t < NAT; t++) {
        if (memcmp(buf, s_orig->flag[t], FLAG_BYTES) != 0) continue;
        count++;
        if (found < 0 || t == by_pos) found = t;
    }
    /* Varias selecoes tem o mesmo desenho (so a paleta muda): vale a posicao. */
    if (count > 1 && found != by_pos) { s_n.ambiguous++; ring_note(x, y, 6, 80, 9); return; }
    if (found < 0) return;
    s_n.flag++;
    ring_note(x, y, 6, 80, 1);
    if (s_occ[found] >= 0) (void)psx_mod_host_write_ram(src, s_team[s_occ[found]].flag, FLAG_BYTES);
}

static void on_strip(uint32_t src, int x, int y) {
    static uint8_t buf[STRIP_BYTES];
    fetch(src, buf, STRIP_BYTES);
    int team = -1, strip = -1;
    /* Combinado sob o cursor com time criado: a faixa e do time criado. */
    if (x == 896 && y >= 80 && y < 152 && (y - 80) % 3 == 0 && s_hover >= 0 && s_hover < SLOTS &&
        s_order[s_hover] >= NAT && s_occ[s_order[s_hover]] >= 0) {
        s_n.strip++;
        (void)psx_mod_host_write_ram(src, s_team[s_occ[s_order[s_hover]]].photo[(y - 80) / 3], STRIP_BYTES);
        return;
    }
    /* Na tela de escolha a faixa k vai para (896, 80 + 3k) e o time e o do cursor. */
    if (x == 896 && y >= 80 && y < 152 && (y - 80) % 3 == 0 && s_hover >= 0 && s_hover < 42 &&
        s_order[s_hover] < NAT) {
        const int t = s_order[s_hover], k = (y - 80) / 3;
        if (memcmp(buf, s_orig->photo[t][k], STRIP_BYTES) == 0) { team = t; strip = k; }
    }
    if (team < 0) {
        int count = 0;
        for (int t = 0; t < NAT; t++)
            for (int k = 0; k < STRIPS; k++)
                if (memcmp(buf, s_orig->photo[t][k], STRIP_BYTES) == 0) { count++; team = t; strip = k; }
        if (count != 1) { if (count > 1) s_n.ambiguous++; return; }
    }
    s_n.strip++;
    ring_note(x, y, 96, 3, 2);
    if (s_occ[team] >= 0) (void)psx_mod_host_write_ram(src, s_team[s_occ[team]].photo[strip], STRIP_BYTES);
}

/* Linha de paletas das bandeiras com as paletas dos times novos no lugar. */
static void clut_row_current(int row, uint8_t *out) {
    memcpy(out, s_orig->clut[row], ROW_BYTES);
    for (int t = 0; t < SLOTS; t++)
        if (s_occ[t] >= 0 && s_orig->ci[t] / 16 == row)
            memcpy(out + (s_orig->ci[t] % 16) * 32, s_team[s_occ[t]].fclut, 32);
}

static void on_row(uint32_t src, int x, int y) {
    static uint8_t buf[ROW_BYTES], cur[ROW_BYTES];
    fetch(src, buf, ROW_BYTES);
    for (int r = 0; r < 3; r++) {
        if (memcmp(buf, s_orig->clut[r], ROW_BYTES) != 0) continue;
        s_n.clut++;
        ring_note(x, y, 256, 1, 4);
        clut_row_current(r, cur);
        if (memcmp(cur, buf, ROW_BYTES) != 0) (void)psx_mod_host_write_ram(src, cur, ROW_BYTES);
        return;
    }
    int team = -1;
    for (int t = 0; t < SLOTS && team < 0; t++)
        if (memcmp(buf, s_orig->kit[t], ROW_BYTES) == 0) team = t;
    for (int i = 0; i < s_nalt && team < 0; i++)
        if (memcmp(buf, s_alt[i].line, ROW_BYTES) == 0) team = (int)s_alt[i].team;
    if (team < 0) return;
    s_n.kit++;
    ring_note(x, y, 256, 1, 3);
    if (s_occ[team] >= 0) (void)psx_mod_host_write_ram(src, s_team[s_occ[team]].kit, ROW_BYTES);
}

static void atlas_put_label(uint8_t *atlas, int slot, const uint8_t *label) {
    const int u = s_orig->lu[slot], v = s_orig->lv[slot];
    for (int r = 0; r < 8; r++) memcpy(atlas + (v + r) * 64 + u / 2, label + r * 16, 16);
}

static void on_atlas(uint32_t src, int x, int y) {
    static uint8_t buf[ATLAS_BYTES];
    fetch(src, buf, ATLAS_BYTES);
    if (memcmp(buf, s_orig->atlas, ATLAS_BYTES) != 0) return;
    s_n.atlas++;
    ring_note(x, y, 32, 128, 5);
    int any = 0;
    for (int t = 0; t < SLOTS; t++)
        if (s_occ[t] >= 0) { atlas_put_label(buf, t, s_team[s_occ[t]].label); any = 1; }
    if (any) (void)psx_mod_host_write_ram(src, buf, ATLAS_BYTES);
}

static void mirror_vram_written(int x, int y, int w, int h);

/* Observa LoadImage e recusa sempre: a funcao original faz o envio. */
static int loadimage_seen(CPUState *cpu) {
    const uint32_t rect = cpu->gpr[4], src = cpu->gpr[5];
    if (!in_ram(rect, 8)) return 0;
    const int x = (int16_t)psx_mod_read_half(rect), y = (int16_t)psx_mod_read_half(rect + 2);
    const int w = (int16_t)psx_mod_read_half(rect + 4), h = (int16_t)psx_mod_read_half(rect + 6);
    mirror_vram_written(x, y, w, h);
    if (!s_on || !s_tables_ok || (src & 3u)) return 0;
    s_n.calls++;
    if (w == 6 && h == 80 && in_ram(src, FLAG_BYTES)) on_flag(src, x, y);
    else if (w == 96 && h == 3 && in_ram(src, STRIP_BYTES)) on_strip(src, x, y);
    else if (w == 32 && h == 128 && in_ram(src, ATLAS_BYTES)) on_atlas(src, x, y);
    else if (w == 256 && h >= 1 && h <= 16 && in_ram(src, (uint32_t)h * ROW_BYTES))
        for (int r = 0; r < h; r++) on_row(src + (uint32_t)r * ROW_BYTES, x, y + r);
    else ring_note(x, y, w, h, 0);
    return 0;
}

/* ---- reenvio na hora da troca ------------------------------------------------- */
static void vram_upload(int x, int y, int w, int h, const uint8_t *bytes) {
    const uint32_t words = ((uint32_t)w * (uint32_t)h + 1u) / 2u;
    gpu_write_gp1(0x04000000u);
    gpu_write_gp0(0x01000000u);
    gpu_write_gp0(0xA0000000u);
    gpu_write_gp0((uint32_t)x | ((uint32_t)y << 16));
    gpu_write_gp0((uint32_t)w | ((uint32_t)h << 16));
    for (uint32_t i = 0; i < words; i++) {
        uint32_t v = 0;
        const uint32_t left = (uint32_t)w * (uint32_t)h * 2u - i * 4u;
        memcpy(&v, bytes + i * 4u, left >= 4u ? 4u : left);
        gpu_write_gp0(v);
    }
    if (words >= 16u) gpu_write_gp1(0x04000002u);
}

/* ---- estampa sem espelho --------------------------------------------------------
 * O jogo so tem quadros de jogador virado para a direita: para a esquerda ele
 * espelha as pecas (bit 23 de +0x14 do objeto). As estampas do ModKit sao texturas
 * HD identificadas pela paleta, entao uma faixa diagonal ou uma manga de outra cor
 * trocava de lado. O ModKit grava tambem a textura com o desenho invertido, para uma
 * paleta quase igual (indice 14 com o bit mais baixo do vermelho trocado). Aqui a linha
 * de cores de cada time (y = 488/489) ganha uma copia com essa paleta em linhas livres
 * da VRAM, e a cada montagem o objeto passa a apontar para a linha normal ou para a
 * copia. O jogo so escreve +0x0E ao criar o objeto e so o le ao montar as pecas.
 * Alguns quadros (os de frente e de costas aos pares) ja tem todas as pecas do corpo
 * viradas nos dados; neles vale o contrario.
 * So mexe nas paletas listadas em times/espelho.bin (gravado pelo ModKit). */
#define FN_FRAME_BUILD 0x8001A540u   /* montador das pecas; a0 = objeto */
#define KIT_ROW        488           /* time A; o B fica na linha seguinte */
#define MIRROR_ROW     494
#define ROW_COLORS     256
#define OBJ_FRAME      0x04u
#define OBJ_CLUT_Y     0x0Eu
#define OBJ_FLAGS      0x14u
#define OBJ_MIRROR     0x00800000u
#define MIRROR_IDX     14
#define MAX_MIRROR     1024

static uint8_t (*s_mir_pal)[32];
static int      s_nmir;
static int      s_mir_on;            /* pacote ativo e lista carregada */
static int      s_mir_dirty[2];      /* reler a linha do time na VRAM */
static int      s_mir_use[2];        /* a copia desta linha esta pronta */
static uint16_t s_mir_row[2][ROW_COLORS];   /* ultima copia enviada */
static struct { uint32_t objects, uploads, refused; } s_mir_n;

/* ---- aparencia 3 -----------------------------------------------------------------
 * O jogo tem duas aparencias (pele/cabelo) por time: o bit 0x10 do 7o byte do jogador
 * vira +0x0C do objeto (x da paleta) = 0 ou 16, mais 48 com o uniforme 2. As colunas 2
 * e 10 (uniforme 1) e 5 e 13 (uniforme 2) da linha de cores sao enchimento (0x8000) em
 * quase todos os times: e onde x = 32 ou 80 cairia. O ModKit grava ali a aparencia 3 e
 * marca o jogador com o bit 0x20, que o jogo ignora (sem o plugin ele usa a 1a).
 * O goleiro fica de fora: o corpo dele usa a coluna 14 e sairia da linha. */
#define MATCH_STAT_PTRS 0x8011A57Cu  /* u32[2]: atributos dos times da partida, 10 bytes por jogador */
#define MATCH_STAT_SIZE 10u
#define OBJ_CLUT_X      0x0Cu
#define OBJ_SHIRT       0x82u        /* byte baixo: camisa - 1 */
#define OBJ_ROLE        0x94u        /* 0 = goleiro */
#define LOOK3_BIT       0x20u
#define LOOK3_X         32
#define KIT2_X          48
#define CLUT_FILL       0x8000u

static int      s_look_ok[2][2];     /* [time][uniforme]: a linha na VRAM tem a aparencia 3 */
static uint32_t s_look_n;

/* ---- aparencia propria ------------------------------------------------------------
 * Um jogador pode ter pele e cabelo so dele (times/jogadores.bin, gravado pelo ModKit).
 * A paleta dele e montada aqui, a partir da do uniforme na linha do time, e posta em
 * linhas livres da VRAM: cada linha tem 8 vagas, a cabeca na coluna c e o corpo na c+8,
 * a mesma distancia que o montador usa. As vagas sao achadas pelo conteudo, entao
 * jogadores iguais dividem uma, e a que ficou mais tempo sem uso e a primeira a sair.
 * O goleiro usa so a coluna 14: a paleta dele vai nas duas colunas da vaga e +0x0C e
 * calculado para c + 14 dar a volta e cair em c.
 * O time e reconhecido por uma assinatura na coluna 6 da linha de cores (enchimento que
 * o jogo nao usa). O montador ignora os 4 bits baixos de +0x0C: ali fica anotado de que
 * time e uniforme o objeto e, para voltar ao normal ate depois de um savestate.
 * Uma linha so e usada se estiver vazia ou com vagas feitas aqui; com outra coisa nela,
 * ou sem vaga, o jogador aparece com a aparencia 1, 2 ou 3 marcada nele. */
#define OWN_SIG_COL    6
#define OWN_SIG0       0x4A4Fu
#define OWN_SIG1       0x474Fu
#define OWN_REC        14u           /* camisa - 1, tem?, 6 cores */
#define MAX_OWN        256u
#define POOL_ROWS      4
#define POOL_COLS      8
#define POOL_KEEP      4u            /* vblanks em que uma vaga usada nao pode sair */
#define TAG_OWN        8u            /* bits baixos de +0x0C: 8 | uniforme 2 << 2 | time */
#define GK_COL         14

typedef struct { uint32_t key; uint8_t pl[PLAYERS][OWN_REC]; } OwnTeam;
typedef struct { uint16_t pal[32]; uint32_t used; int full; } PoolSlot;
enum { POOL_DIRTY, POOL_OK, POOL_BUSY };

static const int s_pool_y[POOL_ROWS] = { 493, 491, 492, 496 };
static OwnTeam  *s_own;
static uint32_t  s_nown;
static uint16_t  s_src[2][ROW_COLORS];    /* linha de cores de cada time, como esta na VRAM */
static int       s_src_own[2] = { -1, -1 };
static int       s_src_mir[2][2];         /* o uniforme tem estampa (lista de espelho.bin) */
static PoolSlot  s_pool[POOL_ROWS][POOL_COLS];
static int       s_pool_st[POOL_ROWS];
static struct { uint32_t objects, uploads, full; } s_own_n;

static void own_load(void) {
    char path[1200], magic[8];
    uint32_t n = 0;
    free(s_own);
    s_own = NULL;
    s_nown = 0;
    s_src_own[0] = s_src_own[1] = -1;
    memset(s_pool, 0, sizeof s_pool);
    memset(s_pool_st, 0, sizeof s_pool_st);
    memset(&s_own_n, 0, sizeof s_own_n);
    snprintf(path, sizeof path, "%s/times/jogadores.bin", s_dir);
    FILE *f = fopen(path, "rb");
    if (!f) return;
    if (rd(f, magic, 8) && memcmp(magic, "ISSJOG01", 8) == 0 && rd(f, &n, 4) && n && n <= MAX_OWN &&
        (s_own = malloc(n * sizeof *s_own)) != NULL) {
        uint32_t i = 0;
        while (i < n && rd(f, &s_own[i].key, 4) && rd(f, s_own[i].pl, sizeof s_own[i].pl)) i++;
        s_nown = i;
    }
    fclose(f);
}

static void own_row_read(int k, const uint16_t *row) {
    const uint16_t *sig = &row[OWN_SIG_COL * 16 + 1];
    memcpy(s_src[k], row, sizeof s_src[k]);
    s_src_own[k] = -1;
    if (sig[0] == OWN_SIG0 && sig[1] == OWN_SIG1) {
        const uint32_t key = sig[2] | ((uint32_t)sig[3] << 16);
        for (uint32_t i = 0; i < s_nown; i++)
            if (s_own[i].key == key) { s_src_own[k] = (int)i; break; }
    }
    for (int u = 0; u < 2; u++) {
        s_src_mir[k][u] = 0;
        for (int i = 0; s_mir_on && i < s_nmir && !s_src_mir[k][u]; i++)
            s_src_mir[k][u] = memcmp(&row[(8 + 3 * u) * 16], s_mir_pal[i], 32) == 0;
    }
}

/* As 6 cores do jogador com esta camisa (- 1), ou NULL se ele usa uma aparencia do time. */
static const uint8_t *own_colors(uint8_t shirt, int k) {
    if (s_src_own[k] < 0) return NULL;
    for (int i = 0; i < PLAYERS; i++) {
        const uint8_t *p = s_own[s_src_own[k]].pl[i];
        if (p[0] == shirt) return p[1] ? p + 2 : NULL;
    }
    return NULL;
}

static void pool_vram_written(int x, int y, int w, int h) {
    if (x >= ROW_COLORS || x + w <= 0) return;
    for (int r = 0; r < POOL_ROWS; r++)
        if (s_pool_y[r] >= y && s_pool_y[r] < y + h) s_pool_st[r] = POOL_DIRTY;
}

/* Le a linha: cada vaga tem de estar vazia ou ter o formato gravado aqui (transparente
 * no indice 0 e o mesmo cabelo e pele nas duas colunas). Vale tambem para as vagas que
 * voltaram com um savestate. */
static void pool_check(int r) {
    uint16_t row[ROW_COLORS];
    for (int i = 0; i < ROW_COLORS; i++) row[i] = gpu_vram_peek(i, s_pool_y[r]);
    s_pool_st[r] = POOL_OK;
    for (int c = 0; c < POOL_COLS; c++) {
        PoolSlot *p = &s_pool[r][c];
        uint16_t pal[32];
        int zero = 1;
        memcpy(pal, &row[c * 16], 32);
        memcpy(pal + 16, &row[(c + 8) * 16], 32);
        for (int i = 0; i < 32; i++) if (pal[i]) zero = 0;
        if (!zero && (pal[0] || pal[16] || !pal[1] || memcmp(pal + 1, pal + 17, 10) != 0)) {
            s_pool_st[r] = POOL_BUSY;
            return;
        }
        if (zero || !p->full || memcmp(p->pal, pal, sizeof pal) != 0) p->used = s_vb - POOL_KEEP;
        p->full = !zero;
        memcpy(p->pal, pal, sizeof pal);
    }
}

/* Vaga com esta paleta (linha * 8 + coluna), criada se preciso; -1 = nao ha lugar. */
static int pool_get(const uint16_t *pal) {
    int best = -1;
    uint32_t best_age = 0;
    for (int r = 0; r < POOL_ROWS; r++) {
        if (s_pool_st[r] == POOL_DIRTY) pool_check(r);
        if (s_pool_st[r] != POOL_OK) continue;
        for (int c = 0; c < POOL_COLS; c++) {
            PoolSlot *p = &s_pool[r][c];
            if (p->full && memcmp(p->pal, pal, sizeof p->pal) == 0) { p->used = s_vb; return r * POOL_COLS + c; }
            const uint32_t age = p->full ? s_vb - p->used : 0xFFFFFFFFu;
            if (age >= POOL_KEEP && age > best_age) { best = r * POOL_COLS + c; best_age = age; }
        }
    }
    if (best < 0) { s_own_n.full++; return -1; }
    const int r = best / POOL_COLS, c = best % POOL_COLS;
    PoolSlot *p = &s_pool[r][c];
    memcpy(p->pal, pal, sizeof p->pal);
    p->full = 1;
    p->used = s_vb;
    vram_upload(c * 16, s_pool_y[r], 16, 1, (const uint8_t *)pal);
    vram_upload((c + 8) * 16, s_pool_y[r], 16, 1, (const uint8_t *)(pal + 16));
    s_own_n.uploads++;
    return best;
}

/* Poe o objeto na vaga com a paleta do jogador. cols = colunas que o quadro usa. */
static int own_apply(uint32_t obj, int k, int kit2, uint32_t cols, int turned) {
    const int gk = cols == (1u << GK_COL);
    if (!gk && (!cols || (cols & ~0x101u))) return 0;
    const uint8_t *own = own_colors(psx_mod_read_byte(obj + OBJ_SHIRT), k);
    if (!own) return 0;
    uint16_t pal[32], look[6];
    memcpy(look, own, sizeof look);
    if (gk) {                                /* cabelo + 4 tons; o indice 6 ja e o uniforme */
        memcpy(pal, &s_src[k][GK_COL * 16], 32);
        pal[1] = look[0];
        memcpy(pal + 2, look + 2, 8);
        memcpy(pal + 16, pal, 32);
    } else {
        memcpy(pal, &s_src[k][(kit2 ? 3 : 0) * 16], 32);
        memcpy(pal + 16, &s_src[k][(kit2 ? 11 : 8) * 16], 32);
        memcpy(pal + 1, look, 12);
        memcpy(pal + 17, look, 12);
        if (turned && s_src_mir[k][kit2]) {
            pal[16 + MIRROR_IDX] ^= 1u;
            if (!pal[16 + MIRROR_IDX]) pal[16 + MIRROR_IDX] = 0x8000u;
        }
    }
    const int slot = pool_get(pal);
    if (slot < 0) return 0;
    const int col = slot % POOL_COLS;
    const int x = (gk ? ((col - GK_COL) & 63) : col) * 16;
    psx_mod_write_half(obj + OBJ_CLUT_X, (uint16_t)(x | (int)TAG_OWN | (kit2 << 2) | k));
    psx_mod_write_half(obj + OBJ_CLUT_Y, (uint16_t)s_pool_y[slot / POOL_COLS]);
    s_own_n.objects++;
    return 1;
}

static void mirror_load(void) {
    char path[1200], magic[8];
    uint32_t n = 0;
    free(s_mir_pal);
    s_mir_pal = NULL;
    s_nmir = s_mir_on = 0;
    s_mir_dirty[0] = s_mir_dirty[1] = 1;
    s_mir_use[0] = s_mir_use[1] = 0;
    memset(s_mir_row, 0, sizeof s_mir_row);
    memset(&s_mir_n, 0, sizeof s_mir_n);
    snprintf(path, sizeof path, "%s/times/espelho.bin", s_dir);
    FILE *f = fopen(path, "rb");
    if (!f) return;
    if (rd(f, magic, 8) && memcmp(magic, "ISSESP01", 8) == 0 && rd(f, &n, 4) && n && n <= MAX_MIRROR &&
        (s_mir_pal = malloc((size_t)n * 32u)) != NULL && rd(f, s_mir_pal, (size_t)n * 32u))
        s_nmir = (int)n;
    fclose(f);
    s_mir_on = s_nmir > 0;
}

/* Uma imagem vai para a VRAM: se passa pelas linhas dos times ou pelas copias,
 * elas sao conferidas de novo antes do proximo uso. */
static void mirror_vram_written(int x, int y, int w, int h) {
    pool_vram_written(x, y, w, h);
    if (x >= ROW_COLORS || x + w <= 0) return;
    for (int k = 0; k < 2; k++)
        if ((KIT_ROW + k >= y && KIT_ROW + k < y + h) || (MIRROR_ROW + k >= y && MIRROR_ROW + k < y + h))
            s_mir_dirty[k] = 1;
}

static void mirror_refresh(int k) {
    uint16_t row[ROW_COLORS];
    int found = 0, zero = 1, ours = 1, same = 1;
    s_mir_dirty[k] = s_mir_use[k] = 0;
    for (int i = 0; i < ROW_COLORS; i++) row[i] = gpu_vram_peek(i, KIT_ROW + k);
    for (int u = 0; u < 2; u++) {            /* cabelo na cabeca e no corpo */
        const int x = LOOK3_X + u * KIT2_X + 1;
        s_look_ok[k][u] = row[x] != CLUT_FILL && row[x + 128] != CLUT_FILL;
    }
    own_row_read(k, row);
    memset(s_pool_st, 0, sizeof s_pool_st);
    if (!s_mir_on) return;
    for (int c = 0; c < 16; c++)
        for (int i = 0; i < s_nmir; i++)
            if (memcmp(&row[c * 16], s_mir_pal[i], 32) == 0) {
                uint16_t *v = &row[c * 16 + MIRROR_IDX];
                *v ^= 1u;
                if (!*v) *v = 0x8000u;       /* 0 seria transparente */
                found = 1;
                break;
            }
    if (!found) return;
    /* A area so e usada se estiver vazia ou com uma copia feita aqui. */
    for (int i = 0; i < ROW_COLORS; i++) {
        const uint16_t v = gpu_vram_peek(i, MIRROR_ROW + k);
        if (v) zero = 0;
        if (v != s_mir_row[k][i]) ours = 0;
        if (v != row[i]) same = 0;
    }
    if (!zero && !ours && !same) { s_mir_n.refused++; return; }
    if (!same) { vram_upload(0, MIRROR_ROW + k, ROW_COLORS, 1, (const uint8_t *)row); s_mir_n.uploads++; }
    memcpy(s_mir_row[k], row, sizeof row);
    s_mir_use[k] = 1;
}

/* Colunas da paleta que as pecas do quadro usam (um bit cada). *turned = as pecas do
 * corpo (coluna 8) ja vem viradas nos dados do quadro. */
static uint32_t frame_scan(uint32_t fr, int *turned) {
    int body = 0, flipped = 0;
    uint32_t hi = 0, cols = 0;
    *turned = 0;
    if (!in_ram(fr, 1u + 24u * 5u)) return 0;
    const int n = psx_mod_read_byte(fr++);
    if (n > 24) return 0;
    for (int i = 0; i < n; i++) {
        const uint8_t f = psx_mod_read_byte(fr);
        if (!(f & 0x20u)) hi = psx_mod_read_byte(fr + 4u);
        fr += (f & 0x20u) ? 4u : 5u;
        cols |= 1u << (f & 15u);
        if ((f & 15u) != 8u || hi >= 0x60u) continue;
        body++;
        if (f & 0x80u) flipped++;
    }
    *turned = flipped * 2 > body;
    return cols;
}

/* 7o byte (aparencia) do jogador com esta camisa (- 1), achado pelo numero da camisa nos
 * atributos da partida (que acompanham as substituicoes); -1 = nao achou. */
static int player_look(uint8_t shirt, int k) {
    const uint32_t rec = psx_mod_read_word(MATCH_STAT_PTRS + 4u * k);
    if (!in_ram(rec, MATCH_STAT_SIZE * PLAYERS)) return -1;
    for (uint32_t i = 0; i < PLAYERS; i++)
        if (psx_mod_read_byte(rec + MATCH_STAT_SIZE * i + 5u) == shirt)
            return psx_mod_read_byte(rec + MATCH_STAT_SIZE * i + 6u);
    return -1;
}

static void look_apply(uint32_t obj, int k, int kit2, int x) {
    const int look = player_look(psx_mod_read_byte(obj + OBJ_SHIRT), k);
    int want = kit2 ? KIT2_X : 0;
    if (look >= 0) want += look & 0x10;
    else if (!(x & 15)) return;              /* fica como o jogo deixou */
    if (look >= 0 && (look & LOOK3_BIT) && s_look_ok[k][kit2] && psx_mod_read_half(obj + OBJ_ROLE)) {
        want = LOOK3_X + (kit2 ? KIT2_X : 0);
        s_look_n++;
    }
    if (want != x) psx_mod_write_half(obj + OBJ_CLUT_X, (uint16_t)want);
}

/* ---- cobrador de penalti ----------------------------------------------------------
 * Na disputa o cobrador e outro desenho, maior, com uma paleta por peca nas linhas
 * 240..243 (2 x time + uniforme), prontas no disco para as selecoes originais. Quando o
 * time tem outras cores ou estampa, as pecas afetadas sao refeitas aqui a partir da linha
 * de cores do time: cada indice e uma mistura, em 1/64, dos tons da peca. As tabelas da
 * camisa, do calcao e do meiao tem de ser iguais as de modkit/issmodkit/cobrador.py: as
 * estampas (texturas HD) sao achadas pela paleta que sai daqui. */
#define PK_ROW        240
#define PK_X          256
#define PK_SHIRT_NO   0x8017F440u          /* u16: numero da camisa do cobrador */
enum { PK_NUMBER = 2, PK_SKIN = 6, PK_SHIRT = 8, PK_SHORTS = 10, PK_SOCKS = 12, PK_HEAD = 14 };

typedef uint8_t Mix3[3];
static const Mix3 PK_SHIRT_W[15] = {
    {40,0,0},{46,0,0},{52,0,0},{58,0,0},{64,0,0},{43,21,0},{21,43,0},{0,64,0},{0,43,21},{0,21,43},{0,0,64},
    {44,0,0},{54,0,0},{64,0,0},{0,64,0} };           /* 12-15: gola e punhos (calcao) */
static const Mix3 PK_SHORTS_W[15] = {
    {26,0,0},{32,0,0},{44,0,0},{54,0,0},{64,0,0},{51,13,0},{38,26,0},{26,38,0},{13,51,0},{0,64,0},
    {0,51,13},{0,38,26},{0,26,38},{0,13,51},{0,0,64} };
static const Mix3 PK_SOCKS_W[15] = {
    {40,0,0},{46,0,0},{52,0,0},{58,0,0},{64,0,0},{48,0,16},{32,0,32},{16,0,48},{0,0,64},{0,0,64},
    {54,0,0},{64,0,0},{0,64,0},{0,32,32},{0,0,64} }; /* 11-15: faixa (camisa) */
/* Pele: do tom t para o t + 1 (0..4), com w/64 do segundo; os dois primeiros, mais escuros. */
static const uint8_t PK_SKIN_W[15][2] = {
    {0,0},{0,0},{0,0},{0,21},{0,43},{1,0},{1,21},{1,43},{2,0},{2,21},{2,43},{3,0},{3,21},{3,43},{4,0} };
static uint32_t s_pk_n;

static uint16_t mix(const uint16_t *tone, const uint8_t *w, int n, int lift) {
    uint32_t out = 0;
    for (int sh = 0; sh < 15; sh += 5) {
        int v = 32;
        for (int i = 0; i < n; i++) v += w[i] * ((tone[i] >> sh) & 31);
        v = (v >> 6) + lift;
        out |= (uint32_t)(v > 31 ? 31 : v) << sh;
    }
    return out ? (uint16_t)out : 0x8000u;            /* 0 seria transparente */
}

static void pk_put(int x, int y, const uint16_t *pal) {
    for (int i = 0; i < 16; i++)
        if (gpu_vram_peek(x + i, y) != pal[i]) {
            vram_upload(x, y, 16, 1, (const uint8_t *)pal);
            s_pk_n++;
            return;
        }
}

static void pk_taker(int x, int y) {
    const int k = (y - PK_ROW) >> 1, kit2 = (y - PK_ROW) & 1, look = (x - PK_X) / 16;
    const uint32_t slot = psx_mod_read_half(k ? MATCH_TEAM_B : MATCH_TEAM_A);
    const uint8_t shirt = (uint8_t)(psx_mod_read_half(PK_SHIRT_NO) - 1u);
    uint16_t base[ROW_COLORS], pal[16];
    if (slot >= SLOTS) return;
    if (s_mir_dirty[k]) mirror_refresh(k);
    memcpy(base, s_orig->kit[slot], sizeof base);
    const uint16_t *row = s_src[k], *kit = &row[(8 + 3 * kit2) * 16];
    pal[0] = 0;
    if (s_src_mir[k][kit2] || memcmp(kit + 7, &base[(8 + 3 * kit2) * 16 + 7], 16) != 0) {
        const uint16_t socks[3] = { kit[13], kit[13], kit[14] };
        for (int i = 0; i < 15; i++) pal[i + 1] = mix(i < 11 ? kit + 7 : kit + 10, PK_SHIRT_W[i], 3, 0);
        pk_put(x + PK_SHIRT * 16, y, pal);
        for (int i = 0; i < 15; i++) pal[i + 1] = mix(kit + 10, PK_SHORTS_W[i], 3, 0);
        pk_put(x + PK_SHORTS * 16, y, pal);
        for (int i = 0; i < 15; i++) pal[i + 1] = mix(i < 10 ? socks : kit + 7, PK_SOCKS_W[i], 3, 0);
        pk_put(x + PK_SOCKS * 16, y, pal);
    }
    const int num = 3 * kit2 * 16 + 12;
    if (row[num] != base[num]) {
        for (int i = 0; i < 15; i++) {
            const uint8_t w = (uint8_t)(15 + 3 * i);
            pal[i + 1] = mix(&row[num], &w, 1, 2);
        }
        pk_put(x + PK_NUMBER * 16, y, pal);
    }
    /* pele e cabelo: do jogador, da aparencia 3 ou da aparencia do time */
    const uint8_t *own = own_colors(shirt, k);
    const int bits = player_look(shirt, k);
    const int third = bits >= 0 && (bits & (int)LOOK3_BIT) && s_look_ok[k][kit2];
    const int src = (8 + 3 * kit2 + (third ? 2 : look)) * 16 + 1;
    uint16_t c[6];
    memcpy(c, &row[src], sizeof c);
    if (own) memcpy(c, own, sizeof c);
    const int several = s_occ[slot] >= 0 && (s_src_own[k] >= 0 || s_look_ok[k][kit2]);
    if (!own && !third && !several && memcmp(c, &base[src], sizeof c) == 0) return;
    for (int i = 0; i < 15; i++) {
        const int t = PK_SKIN_W[i][0], b = PK_SKIN_W[i][1];
        const uint8_t w[2] = { (uint8_t)(i == 0 ? 40 : i == 1 ? 51 : 64 - b), (uint8_t)b };
        pal[i + 1] = mix(&c[1 + t], w, b ? 2 : 1, 0);
    }
    pk_put(x + PK_SKIN * 16, y, pal);
    const int dark = (c[0] & 31) < 10 && (c[0] >> 5 & 31) < 10 && (c[0] >> 10 & 31) < 10;
    for (int i = 0; i < 16; i++) pal[i] = gpu_vram_peek(x + PK_HEAD * 16 + i, y);
    for (int i = 0; i < 6; i++) {                    /* 7-12: cabelo; o resto e chuteira e sombra */
        const uint8_t w = (uint8_t)(32 + 6 * i);
        pal[7 + i] = mix(c, &w, 1, dark ? i + 1 : 0);
    }
    pk_put(x + PK_HEAD * 16, y, pal);
}

/* Roda antes do montador e recusa sempre: a funcao original monta as pecas. */
static int frame_build(CPUState *cpu) {
    if (!s_on) return 0;
    const uint32_t obj = cpu->gpr[4];
    if (!in_ram(obj, 0x118u)) return 0;
    const int x = (int)psx_mod_read_half(obj + OBJ_CLUT_X), y = (int)psx_mod_read_half(obj + OBJ_CLUT_Y);
    if (y >= PK_ROW && y < PK_ROW + 4 && (x == PK_X || x == PK_X + 16)) {
        /* o numero da camisa usa a mesma linha; ele nao tem as pecas do corpo */
        int t;
        if (frame_scan(psx_mod_read_word(obj + OBJ_FRAME), &t) != (1u << PK_NUMBER)) pk_taker(x, y);
        return 0;
    }
    int k = y - KIT_ROW, kit2 = x >= KIT2_X, known = !(x & 15) && x <= KIT2_X + LOOK3_X, flipped;
    if (k < 0 || k > 1) k = y - MIRROR_ROW;
    if (k < 0 || k > 1) {                    /* numa vaga: time e uniforme anotados em x */
        int r = 0;
        while (r < POOL_ROWS && s_pool_y[r] != y) r++;
        if (r == POOL_ROWS || !(x & (int)TAG_OWN)) return 0;
        k = x & 1;
        kit2 = (x >> 2) & 1;
        known = 1;
    }
    if (s_mir_dirty[k]) mirror_refresh(k);
    const uint32_t cols = frame_scan(psx_mod_read_word(obj + OBJ_FRAME), &flipped);
    const int turned = ((psx_mod_read_word(obj + OBJ_FLAGS) & OBJ_MIRROR) != 0) != flipped;
    /* cara ou coroa: os capitaes nao tem o numero da camisa no objeto */
    if (known && iss_scene_kind() != ISS_SCENE_TOSS) {
        if (own_apply(obj, k, kit2, cols, turned)) return 0;
        look_apply(obj, k, kit2, x);
    }
    int want = KIT_ROW + k;
    if (s_mir_use[k] && turned) { want = MIRROR_ROW + k; s_mir_n.objects++; }
    if (want != y) psx_mod_write_half(obj + OBJ_CLUT_Y, (uint16_t)want);
    return 0;
}

/* Lugares fixos da tela de escolha (os mesmos em todos os modos): deposito das
 * bandeiras em (256,256), paletas nas linhas 509..511 e nomes pequenos na
 * metade direita do atlas, em (672,0). Antes de escrever, confere se a VRAM
 * tem ali uma imagem conhecida (a original ou a de algum time novo): outra
 * tela pode estar usando a area. */
#define ATLAS_X 672
#define ATLAS_Y 0
#define CLUT_Y  509

static int vram_is(int x, int y, int w, int h, const uint8_t *bytes, int stride) {
    for (int r = 0; r < h; r++)
        for (int i = 0; i < w; i++) {
            uint16_t v;
            memcpy(&v, bytes + r * stride + 2 * i, 2);
            if (gpu_vram_peek(x + i, y + r) != v) return 0;
        }
    return 1;
}

static void orig_label(int slot, uint8_t *lab) {
    for (int r = 0; r < 8; r++)
        memcpy(lab + r * 16, s_orig->atlas + (s_orig->lv[slot] + r) * 64 + s_orig->lu[slot] / 2, 16);
}

static void refresh_slot(int slot) {
    const int t = s_occ[slot];
    int known;
    /* bandeira: linha 70 (quadro reto), onde os desenhos diferem mais */
    const int d = s_disp[slot], i = d % 20;
    const int fx = 256 + (i / 5) * 32 + (i % 5) * 6, fy = 256 + 80 * (d / 20);
    known = slot < NAT && vram_is(fx, fy + 70, 6, 1, s_orig->flag[slot] + 70 * 12, 12);
    for (int k = 0; k < s_nteam && !known; k++) known = vram_is(fx, fy + 70, 6, 1, s_team[k].flag + 70 * 12, 12);
    if (known && (t >= 0 || slot < NAT)) { vram_upload(fx, fy, 6, 80, t >= 0 ? s_team[t].flag : s_orig->flag[slot]); s_n.refresh++; }
    else s_n.skipped++;
    /* paleta da bandeira */
    const int ci = s_orig->ci[slot];
    const int cx = 16 * (ci % 16), cy = CLUT_Y + ci / 16;
    const uint8_t *oc = s_orig->clut[ci / 16] + (ci % 16) * 32;
    known = vram_is(cx, cy, 16, 1, oc, 32);
    for (int k = 0; k < s_nteam && !known; k++) known = vram_is(cx, cy, 16, 1, s_team[k].fclut, 32);
    if (known) vram_upload(cx, cy, 16, 1, t >= 0 ? s_team[t].fclut : oc);
    else s_n.skipped++;
    /* nome pequeno */
    uint8_t lab[LABEL_BYTES];
    const int lx = ATLAS_X + s_orig->lu[slot] / 4, ly = ATLAS_Y + s_orig->lv[slot];
    orig_label(slot, lab);
    known = vram_is(lx, ly, 8, 8, lab, 16);
    for (int k = 0; k < s_nteam && !known; k++) known = vram_is(lx, ly, 8, 8, s_team[k].label, 16);
    if (known) vram_upload(lx, ly, 8, 8, t >= 0 ? s_team[t].label : lab);
    else s_n.skipped++;
    /* A foto e redecodificada pelo proprio jogo: volta a contagem das faixas. */
    if (s_hover >= 0 && s_hover < 42 && s_order[s_hover] == slot) psx_mod_write_half(PHOTO_COUNTER, 0);
}

static void cycle_hovered(void);

/* Titulo da 7a pagina: "CRIADOS" no lugar de "ALLSTAR" (mesmo tamanho), so se o
 * texto la for o esperado. */
static void page_title(int custom) {
    static const char from[8] = "ALLSTAR", to[8] = "CRIADOS";
    const char *want = custom ? to : from, *have = custom ? from : to;
    for (int i = 0; i < 8; i++) if (psx_mod_read_byte(PAGE_TITLE + i) != (uint8_t)have[i]) return;
    for (int i = 0; i < 8; i++) psx_mod_write_byte(PAGE_TITLE + i, (uint8_t)want[i]);
}

/* Painel do time (tela de escolha), uma vez por quadro. E um ponto seguro do
 * fluxo do jogo para ler o controle (ja amostrado neste quadro) e falar com a
 * GPU (nenhum envio esta pela metade aqui). SELECT de qualquer um dos dois
 * controles troca quem ocupa a vaga sob o cursor. */
static int panel_seen(CPUState *cpu) {
    if (!s_on || !s_tables_ok) return 0;
    s_hover = (int)(cpu->gpr[4] & 0xFFu);
    const uint16_t held = (uint16_t)(psx_mod_read_half(PAD_HELD) | psx_mod_read_half(PAD_HELD + 8));
    /* Primeiro quadro na tela: so memoriza o controle (SELECT pode vir apertado). */
    const uint16_t edge = (s_vb - s_panel_vb <= 3u) ? (uint16_t)(held & ~s_pad_prev) : 0;
    s_pad_prev = held;
    s_panel_vb = s_vb;
    /* Libera a 7a pagina (combinados = times criados) enquanto a tela esta aberta. */
    if (s_ncust) {
        const uint8_t b = psx_mod_read_byte(UNLOCK_BYTE);
        if (!s_unlock_set) { s_unlock_orig = b & UNLOCK_BIT; s_unlock_set = 1; }
        if (!(b & UNLOCK_BIT)) psx_mod_write_byte(UNLOCK_BYTE, (uint8_t)(b | UNLOCK_BIT));
        page_title(1);
    }
    if ((edge & PAD_SELECT) || s_cmd_cycle) { s_cmd_cycle = 0; cycle_hovered(); }
    for (int s = 0; s < SLOTS; s++)
        if (s_refresh[s]) { s_refresh[s] = 0; refresh_slot(s); }
    return 0;
}

/* ---- escalacao ----------------------------------------------------------------- */
/* Selecoes: so o ocupante padrao (a edicao). Pagina de times criados (36..41):
 * qualquer time criado; o mesmo time pode estar em mais de uma posicao. */
static void set_occupant(int slot, int team) {
    if (slot < 0 || slot >= SLOTS || team < -1 || team >= s_nteam) return;
    if (slot < NAT) team = s_home[slot];
    else if (team < 0 || is_fixed(team)) return;
    if (s_occ[slot] == team) return;
    s_occ[slot] = team;
    apply_slot(slot);
    s_refresh[slot] = 1;
    slots_save();
    char msg[128];
    if (team >= 0 && slot >= NAT) snprintf(msg, sizeof msg, "Times criados %d: %s", slot - NAT + 1, s_team[team].name);
    else if (team >= 0) snprintf(msg, sizeof msg, "%s (editada)", s_team[team].name);
    else snprintf(msg, sizeof msg, "Selecao original");
    host_osd_push(msg, 1800);
}

static void cycle_hovered(void) {
    if (s_hover < 0 || s_hover >= SLOTS || !s_ncust) return;
    const int slot = s_order[s_hover];
    if (slot < NAT) { host_osd_push("Times criados: use R1/L1 ate a pagina deles", 2000); return; }
    if (s_ncust < 2) return;
    int cur = 0;
    for (int i = 0; i < s_ncust; i++) if (s_cust[i] == s_occ[slot]) cur = i;
    set_occupant(slot, s_cust[(cur + 1) % s_ncust]);
}

/* Devolve o bit dos combinados ao valor original quando a tela de escolha fecha. */
static void unlock_restore(void) {
    if (!s_unlock_set) return;
    s_unlock_set = 0;
    page_title(0);
    const uint8_t b = psx_mod_read_byte(UNLOCK_BYTE);
    const uint8_t want = (uint8_t)((b & ~UNLOCK_BIT) | s_unlock_orig);
    if (b != want) psx_mod_write_byte(UNLOCK_BYTE, want);
}

static void times_vblank(void) {
    if (!s_on) return;
    s_vb++;
    if (!s_tables_ok) {
        /* Espera o jogo copiar as tabelas para a RAM (uma vez, no inicio). */
        if (psx_mod_read_byte(INIT_FLAG) != 1 || !tables_read()) return;
        s_tables_ok = 1;
        if (!s_trim_ok) {              /* uma vez por ativacao, antes de qualquer troca */
            for (int i = 0; i < SLOTS; i++) s_trim_orig[i] = psx_mod_read_half(TRIM_TABLE + 2u * i);
            s_trim_ok = 1;
        }
        if (s_adopt) { s_adopt = 0; adopt_from_ram(); }
        apply_all();
    }
    keep_custom_slots();
    if (s_cmd_set_slot >= 0) { set_occupant(s_cmd_set_slot, s_cmd_set_team); s_cmd_set_slot = -1; }
    if (s_vb - s_panel_vb > 3u) { s_hover = -1; s_cmd_cycle = 0; unlock_restore(); }
}

static void times_activate(void) {
    s_on = 0;
    s_tables_ok = 0;
    s_vb = s_panel_vb = 0;
    s_hover = -1;
    s_pad_prev = 0xFFFF;
    s_adopt = 0;
    s_unlock_set = 0;
    s_trim_ok = 0;
    memset(s_refresh, 0, sizeof s_refresh);
    memset(&s_n, 0, sizeof s_n);
    s_mir_on = 0;
    if (!exe_dir(s_dir, sizeof s_dir)) return;
    mirror_load();
    own_load();
    if (!pack_load()) return;
    slots_load();
    if (!s_banner_mem) s_banner_mem = psx_mod_alloc_guest_memory(MAX_TEAMS * BANNER_DEF_BYTES, 4);
    s_on = 1;
}

static void times_reset(void) { s_on = 0; s_mir_on = 0; }

/* Savestate: RAM e VRAM voltam como estavam quando o estado foi salvo, com a
 * escalacao daquele momento. No proximo vblank a escalacao e lida de volta da
 * RAM (adopt_from_ram), para o mod continuar de acordo com o que esta na tela. */
static void times_restored(void) {
    s_mir_dirty[0] = s_mir_dirty[1] = 1;
    if (!s_on) return;
    memset(s_refresh, 0, sizeof s_refresh);
    s_pad_prev = 0xFFFF;
    s_unlock_set = 0;                  /* a RAM voltou com o bit do momento do estado */
    s_adopt = 1;
    s_tables_ok = 0;
}

/* Roda na thread do servidor de debug: so le estado e deixa pedidos para o vblank. */
static int iss_times_cmd(const char *args, char *reply, int cap) {
    int a = 0, b = 0;
    if (args && sscanf(args, "set %d %d", &a, &b) == 2) { s_cmd_set_team = b; s_cmd_set_slot = a; }
    else if (args && strcmp(args, "next") == 0) s_cmd_cycle = 1;
    int o = snprintf(reply, (size_t)cap, "on=%d teams=%d tables=%d hover=%d screen=%d calls=%u flag=%u strip=%u kit=%u clut=%u atlas=%u amb=%u refresh=%u skip=%u rebuilt=%u occ=",
                     s_on, s_nteam, s_tables_ok, s_hover, (int)(s_vb - s_panel_vb <= 3u), s_n.calls, s_n.flag, s_n.strip,
                     s_n.kit, s_n.clut, s_n.atlas, s_n.ambiguous, s_n.refresh, s_n.skipped, s_n.rebuilt);
    for (int i = 0; s_on && i < SLOTS && o < cap - 40; i++)
        if (s_occ[i] >= 0) o += snprintf(reply + o, (size_t)(cap - o), "%d:%s,", i, s_team[s_occ[i]].id);
    o += snprintf(reply + o, (size_t)(cap - o), " mirror=%d pal=%d use=%d%d obj=%u up=%u ref=%u", s_mir_on, s_nmir,
                  s_mir_use[0], s_mir_use[1], s_mir_n.objects, s_mir_n.uploads, s_mir_n.refused);
    o += snprintf(reply + o, (size_t)(cap - o), " look3=%d%d%d%d n=%u", s_look_ok[0][0], s_look_ok[0][1],
                  s_look_ok[1][0], s_look_ok[1][1], s_look_n);
    int busy = 0;
    for (int r = 0; r < POOL_ROWS; r++) busy = busy * 10 + s_pool_st[r];
    o += snprintf(reply + o, (size_t)(cap - o), " own=%u src=%d,%d pool=%04d obj=%u up=%u full=%u", s_nown,
                  s_src_own[0], s_src_own[1], busy, s_own_n.objects, s_own_n.uploads, s_own_n.full);
    if (args && strcmp(args, "ring") == 0) {
        o += snprintf(reply + o, (size_t)(cap - o), " ring=");
        for (unsigned i = 0; i < 32 && o < cap - 32; i++) {
            const unsigned k = (s_ring_n + i) % 32u;
            if (!s_ring[k].w) continue;
            o += snprintf(reply + o, (size_t)(cap - o), "%d:%d,%d,%dx%d;", s_ring[k].kind, s_ring[k].x, s_ring[k].y,
                          s_ring[k].w, s_ring[k].h);
        }
    }
    return o;
}

PSX_MOD_CONSTRUCTOR(iss_register_times) {
    (void)psx_mod_register_activation_plugin("iss.times", times_activate);
    (void)psx_mod_register_session_reset_plugin("iss.times", times_reset);
    (void)psx_mod_register_vblank_plugin("iss.times", times_vblank);
    (void)psx_mod_register_savestate_plugin("iss.times", times_restored);
    (void)psx_mod_register_command("iss.times", iss_times_cmd);
    /* Guardas: as primeiras instrucoes de cada funcao no SLES_005.11. Todas
     * recusam sempre: credito 0, o original cobra o tempo. */
    static const uint32_t kLoadImage[4] = { 0x27BDFFE0u, 0xAFB00010u, 0x00808021u, 0xAFB10014u };
    static const uint32_t kPanel[4]     = { 0x27BDFFE0u, 0x00807021u, 0x00005821u, 0x00003021u };
    (void)func_override_add_guarded("iss.times:loadimage", FN_LOADIMAGE, loadimage_seen, kLoadImage, 4, 0);
    static const uint32_t kBuild[4]     = { 0x27BDFF78u, 0xAFB00068u, 0x00808021u, 0xAFBF0084u };
    (void)func_override_add_guarded("iss.times:montador", FN_FRAME_BUILD, frame_build, kBuild, 4, 0);
    (void)func_override_add_guarded("iss.times:painel", FN_TEAM_PANEL, panel_seen, kPanel, 4, 0);
}
