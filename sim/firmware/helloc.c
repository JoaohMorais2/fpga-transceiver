// ----------------------------------------------------------------------
// Firmware de demonstração: TX LFSR PRBS -> Modulador M-QAM / M-PAM
// ----------------------------------------------------------------------
// Fonte versionada em sim/firmware/helloc.c (a pasta sim/demo é recriada pelo LiteX).
// Uso: cp firmware/helloc.c demo/helloc.c, recompile a demo e rode "helloc" no console.
//
// O firmware DETECTA a configuração do hardware pelo registrador INFO
// (ordem do PRBS, QAM/PAM, bits por símbolo, N_SYM). Para trocar a
// configuração, mude apenas os parâmetros do SoC (--prbs-order, --mod-type,
// --mod-m, --n-sym) e gere o bitstream de novo; este arquivo não muda.
//
// O que ele mostra, em tempo real:
//   1. Configuração detectada e taxa de bits do datapath
//   2. Constelação em ASCII sendo preenchida lote a lote
//   3. Verificação de cada bit e símbolo contra um modelo golden
//   4. Propriedades da sequência PRBS (equilíbrio de 1s/0s, maiores corridas)
//   5. Energia média dos símbolos (= 1,000 com --norm-energy)
// Pressione qualquer tecla para interromper.
// ----------------------------------------------------------------------
#include <stdio.h>
#include <stdint.h>
#include <string.h>

#ifndef HOST_TEST
#include <generated/csr.h>
#include <generated/soc.h>
#include <libbase/console.h>
#endif

// --- Hardware ---
#ifndef TX_BASE
#define TX_BASE        0x80000000u
#endif

#define ADDR_DATA      0
#define ADDR_CONFIG    1
#define ADDR_STATUS    2
#define ADDR_INFO      3
#define ADDR_SYM_BASE  4

#define STATUS_DONE    0x1u
#define STATUS_FINISH  0x2u

// --- Limites do demo ---
#define MAX_NSYM       60         // Região Wishbone de 0x100 bytes = 64 registradores
#define MAX_WORDS      16         // Até 512 bits por lote
#define MAX_LEVELS     16         // Até 256-QAM (16 níveis por eixo) / 16-PAM
#define MAX_BATCHES    20000u     // Limite de lotes por execução (PRBS longos)
#define POLL_TIMEOUT   1000000u
#define MAX_ERR_PRINTS 8

#ifdef HOST_TEST
uint32_t host_reg_read(uint32_t idx);
void     host_reg_write(uint32_t idx, uint32_t val);
int      host_key(void);
uint32_t host_cycles(void);
#define REG_RD(i)      host_reg_read(i)
#define REG_WR(i, v)   host_reg_write((i), (v))
#define KEY_PRESSED()  host_key()
#define CLK_FREQ       125000000u
#else
#define REG(i)         (*(volatile uint32_t *)(uintptr_t)(TX_BASE + 4u * (uint32_t)(i)))
#define REG_RD(i)      REG(i)
#define REG_WR(i, v)   (REG(i) = (v))
#define KEY_PRESSED()  readchar_nonblock()
#define CLK_FREQ       ((uint32_t)CONFIG_CLOCK_FREQUENCY)
#endif

// ----------------------------------------------------------------------
// Contador de ciclos (timer0 do LiteX, decrescente)
// ----------------------------------------------------------------------
static void cycles_init(void)
{
#if !defined(HOST_TEST) && defined(CSR_TIMER0_BASE)
    timer0_en_write(0);
    timer0_reload_write(0xFFFFFFFFu);
    timer0_load_write(0xFFFFFFFFu);
    timer0_en_write(1);
#endif
}

static uint32_t cycles_now(void)
{
#ifdef HOST_TEST
    return host_cycles();
#elif defined(CSR_TIMER0_BASE)
    timer0_update_value_write(1);
    return 0xFFFFFFFFu - timer0_value_read();   // vira crescente
#else
    return 0;
#endif
}

// ----------------------------------------------------------------------
// Modelo golden do LFSR (taps idênticos ao lfsr_prbs.sv, ordens 3..63)
// fb = XNOR(s[0], s[t1], s[t2], ...);  s = {fb, s[N-1:1]}
// ----------------------------------------------------------------------
typedef struct { uint8_t n; uint8_t t[5]; } taps_t;

static const taps_t TAPS[64] = {
    [3] = {1, {1}},
    [4] = {1, {1}},
    [5] = {1, {2}},
    [6] = {1, {1}},
    [7] = {1, {1}},
    [8] = {3, {2, 3, 4}},
    [9] = {1, {4}},
    [10] = {1, {3}},
    [11] = {1, {2}},
    [12] = {3, {6, 8, 11}},
    [13] = {3, {9, 10, 12}},
    [14] = {3, {9, 11, 13}},
    [15] = {1, {1}},
    [16] = {3, {1, 3, 12}},
    [17] = {1, {3}},
    [18] = {1, {7}},
    [19] = {3, {13, 17, 18}},
    [20] = {1, {3}},
    [21] = {1, {2}},
    [22] = {1, {1}},
    [23] = {1, {5}},
    [24] = {3, {1, 2, 7}},
    [25] = {1, {3}},
    [26] = {3, {20, 24, 25}},
    [27] = {3, {22, 25, 26}},
    [28] = {1, {3}},
    [29] = {1, {2}},
    [30] = {3, {24, 26, 29}},
    [31] = {1, {3}},
    [32] = {3, {10, 30, 31}},
    [33] = {1, {13}},
    [34] = {3, {7, 32, 33}},
    [35] = {1, {2}},
    [36] = {1, {11}},
    [37] = {5, {32, 33, 34, 35, 36}},
    [38] = {3, {32, 33, 37}},
    [39] = {1, {4}},
    [40] = {3, {2, 19, 21}},
    [41] = {1, {3}},
    [42] = {3, {1, 22, 23}},
    [43] = {3, {1, 5, 6}},
    [44] = {3, {1, 26, 27}},
    [45] = {3, {1, 3, 4}},
    [46] = {3, {1, 20, 21}},
    [47] = {1, {5}},
    [48] = {3, {1, 27, 28}},
    [49] = {1, {9}},
    [50] = {3, {1, 26, 27}},
    [51] = {3, {1, 15, 16}},
    [52] = {1, {3}},
    [53] = {3, {1, 15, 16}},
    [54] = {3, {1, 36, 37}},
    [55] = {1, {24}},
    [56] = {3, {1, 21, 22}},
    [57] = {1, {7}},
    [58] = {1, {19}},
    [59] = {3, {1, 21, 22}},
    [60] = {1, {1}},
    [61] = {3, {1, 15, 16}},
    [62] = {3, {1, 56, 57}},
    [63] = {1, {1}},};

typedef struct {
    uint64_t state, seed, period, counter;
    int      order, pb;
} prbs_t;

static int prbs_init(prbs_t *m, int order, int pb)
{
    if (order < 3 || order > 63 || TAPS[order].n == 0) return -1;
    m->order   = order;
    m->pb      = pb;
    m->period  = (1ULL << order) - 1ULL;
    m->seed    = 1ULL << (order - 1);
    m->state   = m->seed;
    m->counter = 0;
    return 0;
}

static uint32_t prbs_step(prbs_t *m, uint64_t *s)
{
    uint64_t x = *s;
    uint32_t fb = (uint32_t)(x & 1ULL);
    for (int k = 0; k < TAPS[m->order].n; k++)
        fb ^= (uint32_t)((x >> TAPS[m->order].t[k]) & 1ULL);
    fb = (~fb) & 1u;
    *s = (x >> 1) | ((uint64_t)fb << (m->order - 1));
    return fb;
}

// Próximo lote em w[] (bit i do lote = bit i%32 da palavra i/32). Retorna 1 no Finish.
static int prbs_next(prbs_t *m, uint32_t *w, int nwords)
{
    uint64_t s = m->state;
    memset(w, 0, (size_t)nwords * sizeof(uint32_t));
    for (int i = 0; i < m->pb; i++)
        w[i >> 5] |= prbs_step(m, &s) << (i & 31);
    if (m->counter + (uint64_t)m->pb >= m->period) {
        m->state   = m->seed;
        m->counter = 0;
        return 1;
    }
    m->state    = s;
    m->counter += (uint64_t)m->pb;
    return 0;
}

static uint32_t get_bits(const uint32_t *w, int pos, int n)
{
    uint32_t v = 0;
    for (int i = 0; i < n; i++)
        v |= ((w[(pos + i) >> 5] >> ((pos + i) & 31)) & 1u) << i;
    return v;
}

// Gray -> binário (XOR prefixo)
static uint32_t gray2bin(uint32_t g)
{
    uint32_t b = 0;
    for (; g; g >>= 1) b ^= g;
    return b;
}

// round(sqrt(n / d)) só com inteiros (o firmware não usa ponto flutuante)
static uint64_t isqrt_round(uint64_t n, uint64_t d)
{
    uint64_t lo = 0, hi = 1;
    while (hi * hi * d <= n) hi <<= 1;
    while (hi - lo > 1) {
        uint64_t mid = (lo + hi) >> 1;
        if (mid * mid * d <= n) lo = mid; else hi = mid;
    }
    if ((2 * lo + 1) * (2 * lo + 1) * d <= 4 * n) lo++;
    return lo;
}

// ----------------------------------------------------------------------
// Configuração detectada
// ----------------------------------------------------------------------
typedef struct {
    int nsym, bps, is_qam, sym_width, order, frac, norm;
    uint64_t es_num;       // Es = es_num / 3 (energia média dos níveis inteiros)
    int k1d, levels;       // bits e níveis por eixo
    int pb, nwords;        // bits por lote e palavras de 32 bits
    int m;
} cfg_t;

static int read_config(cfg_t *c)
{
    uint32_t info = REG_RD(ADDR_INFO);
    // [7:0] N_SYM | [11:8] BPS | [12] NORM | [15] QAM | [19:16] SYM_WIDTH-1 | [23:20] FRAC | [31:24] PRBS
    c->nsym      = (int)(info & 0xFFu);
    c->bps       = (int)((info >> 8) & 0xFu);
    c->norm      = (int)((info >> 12) & 1u);
    c->is_qam    = (int)((info >> 15) & 1u);
    c->sym_width = (int)((info >> 16) & 0xFu) + 1;
    c->frac      = (int)((info >> 20) & 0xFu);
    c->order     = (int)((info >> 24) & 0xFFu);
    c->m         = 1 << c->bps;
    c->k1d       = c->is_qam ? c->bps / 2 : c->bps;
    c->levels    = 1 << c->k1d;
    c->pb        = c->nsym * c->bps;
    c->nwords    = (c->pb + 31) / 32;
    c->es_num    = c->is_qam ? (uint64_t)(2 * (c->m - 1)) : (uint64_t)c->m * (uint64_t)c->m - 1u;

    printf("INFO = 0x%08lx\n", (unsigned long)info);
    if (c->nsym < 1 || c->nsym > MAX_NSYM || c->bps < 1 || c->bps > 8 ||
        (c->is_qam && (c->bps % 2)) || c->frac > 20 || c->nwords > MAX_WORDS || c->levels > MAX_LEVELS ||
        4 + c->nsym + c->nwords - 1 > 64) {
        printf("ERRO: configuracao fora dos limites do demo (ou INFO invalido).\n");
        return -1;
    }
    if (c->order < 3 || c->order > 63 || TAPS[c->order].n == 0) {
        printf("ERRO: PRBS%d sem modelo golden (suportado: 3..63).\n", c->order);
        return -1;
    }
    return 0;
}

// ----------------------------------------------------------------------
// Estado da execução
// ----------------------------------------------------------------------
typedef struct {
    uint32_t hist[MAX_LEVELS][MAX_LEVELS];  // [nível Q][nível I] (PAM: linha 0)
    uint32_t batches, symbols, errors;
    uint64_t bits_checked;
    // Propriedades da sequência (apenas dentro de 1 período exato)
    uint64_t ones, zeros, period_bits;
    uint32_t cur_run, max_run1, max_run0;
    uint32_t first_run;          // corrida inicial (para fechar o período em círculo)
    int      cur_bit, first_bit, first_done;
    int      full_period;
} stats_t;

static stats_t st;

// Nível esperado por índice Gray (lut_gray) e por posição crescente (lut_pos)
static int32_t lut_gray[MAX_LEVELS], lut_pos[MAX_LEVELS];

static void build_levels(const cfg_t *c)
{
    for (int b = 0; b < c->levels; b++) {
        int32_t a = 2 * b - (c->levels - 1);
        int32_t v;
        if (c->norm) {
            uint64_t a2  = (uint64_t)((int64_t)a * a);
            uint64_t mag = isqrt_round(3u * a2 << (2 * c->frac), c->es_num);
            v = a < 0 ? -(int32_t)mag : (int32_t)mag;
        } else {
            v = a * (1 << c->frac);
        }
        lut_pos[b] = v;
    }
    for (uint32_t g = 0; g < (uint32_t)c->levels; g++)
        lut_gray[g] = lut_pos[gray2bin(g)];
}

// Imprime texto alinhado à direita em 'width' colunas (sem snprintf nem %*)
static void print_right(const char *txt, int len, int width)
{
    for (int k = len; k < width; k++) putchar(' ');
    for (int k = 0; k < len; k++) putchar(txt[k]);
}

// Converte inteiro sem sinal em texto decimal; retorna o comprimento
static int utoa_dec(uint64_t v, char *out)
{
    char tmp[24];
    int n = 0, len = 0;
    do { tmp[n++] = (char)('0' + (int)(v % 10u)); v /= 10u; } while (v);
    while (n) out[len++] = tmp[--n];
    return len;
}

// Imprime inteiro sem sinal alinhado em 'width' colunas
static void print_u(uint64_t v, int width)
{
    char buf[24];
    int len = utoa_dec(v, buf);
    print_right(buf, len, width);
}

// Imprime valor em ponto fixo (frac bits) com 3 casas decimais, alinhado
static void print_fx(int32_t v, int frac, int width)
{
    char buf[24];
    int len = 0;
    int neg = v < 0;
    uint64_t a = (uint64_t)(neg ? -(int64_t)v : (int64_t)v);
    if (frac == 0) {
        if (neg) buf[len++] = '-';
        len += utoa_dec(a, buf + len);
    } else {
        uint64_t m = (a * 1000u + (1u << (frac - 1))) >> frac;   // milésimos, arredondado
        buf[len++] = neg ? '-' : '+';
        len += utoa_dec(m / 1000u, buf + len);
        buf[len++] = '.';
        buf[len++] = (char)('0' + (int)((m / 100u) % 10u));
        buf[len++] = (char)('0' + (int)((m / 10u) % 10u));
        buf[len++] = (char)('0' + (int)(m % 10u));
    }
    print_right(buf, len, width);
}

// Energia média acumulada (soma de I^2 + Q^2 em ponto fixo)
static uint64_t energy_sum;

static void seq_stats(const cfg_t *c, const prbs_t *g, const uint32_t *w, int fin)
{
    // Bits deste lote que pertencem ao período (o último lote passa do período)
    uint64_t take = (uint64_t)c->pb;
    if (fin) take = g->period - st.period_bits;
    for (uint64_t i = 0; i < take; i++) {
        int b = (int)((w[i >> 5] >> (i & 31)) & 1u);
        if (b) st.ones++; else st.zeros++;
        if (st.period_bits + i == 0) {
            st.first_bit = b;
            st.cur_run   = 1;
        } else if (b == st.cur_bit) {
            st.cur_run++;
        } else {
            if (!st.first_done) { st.first_run = st.cur_run; st.first_done = 1; }
            st.cur_run = 1;
        }
        st.cur_bit = b;
        if (b && st.cur_run > st.max_run1) st.max_run1 = st.cur_run;
        if (!b && st.cur_run > st.max_run0) st.max_run0 = st.cur_run;
    }
    st.period_bits += take;
    if (fin) {
        // A sequência é periódica: a última corrida continua na primeira
        if (st.first_done && st.cur_bit == st.first_bit) {
            uint32_t wrap = st.cur_run + st.first_run;
            if (st.cur_bit && wrap > st.max_run1)  st.max_run1 = wrap;
            if (!st.cur_bit && wrap > st.max_run0) st.max_run0 = wrap;
        }
        st.full_period = 1;
    }
}

// ----------------------------------------------------------------------
// Desenho
// ----------------------------------------------------------------------
static void draw_constellation(const cfg_t *c)
{
    uint32_t maxv = 1;
    for (int q = 0; q < MAX_LEVELS; q++)
        for (int i = 0; i < MAX_LEVELS; i++)
            if (st.hist[q][i] > maxv) maxv = st.hist[q][i];

    if (c->is_qam) {
        int w = c->frac ? 7 : 6;
        printf("\n  Constelacao %d-QAM (ocorrencias por ponto, eixo vertical = Q)\n\n", c->m);
        for (int q = c->levels - 1; q >= 0; q--) {
            print_fx(lut_pos[q], c->frac, 7);
            printf(" |");
            for (int i = 0; i < c->levels; i++)
                print_u(st.hist[q][i], w);
            printf("\n");
        }
        printf("        +");
        for (int i = 0; i < c->levels; i++) printf(c->frac ? "-------" : "------");
        printf("\n         ");
        for (int i = 0; i < c->levels; i++) print_fx(lut_pos[i], c->frac, w);
        printf("   (I)\n");
    } else {
        printf("\n  Histograma %d-PAM (eixo I)\n\n", c->m);
        for (int i = c->levels - 1; i >= 0; i--) {
            int bar = (int)((st.hist[0][i] * 40u) / maxv);
            print_fx(lut_pos[i], c->frac, 7);
            printf(" | ");
            for (int k = 0; k < bar; k++) putchar('#');
            printf(" %lu\n", (unsigned long)st.hist[0][i]);
        }
    }
}

static void draw_screen(const cfg_t *c, uint64_t period, uint32_t total_batches,
                        uint32_t cyc_per_batch)
{
    printf("\033[H\033[J");   // cursor no topo + limpa a tela (ANSI)
    printf("==================================================================\n");
    printf(" TX paralelo: PRBS%d -> %d-%s | N_SYM=%d | %d bits/ciclo\n",
           c->order, c->m, c->is_qam ? "QAM" : "PAM", c->nsym, c->pb);
    printf(" Niveis: %s (Q%d.%d, %d bits)\n",
           c->norm ? "energia media unitaria" : "inteiros", c->sym_width - c->frac, c->frac, c->sym_width);
    printf("==================================================================\n");
    printf(" Periodo PRBS       : %lu bits (%lu lotes)\n",
           (unsigned long)period, (unsigned long)total_batches);
    printf(" Lotes verificados  : %lu   Simbolos: %lu   Bits: %lu\n",
           (unsigned long)st.batches, (unsigned long)st.symbols,
           (unsigned long)st.bits_checked);
    printf(" Erros vs. golden   : %lu %s\n", (unsigned long)st.errors,
           st.errors ? "<<<<<< FALHA" : "(OK)");
    if (st.symbols) {
        // Energia média = soma(I^2+Q^2) / (N * 4^frac), mostrada com 3 casas
        uint64_t den = (uint64_t)st.symbols << (2 * c->frac);
        uint64_t mil = (energy_sum * 1000u + den / 2) / den;
        printf(" Energia media      : %lu.%03lu", (unsigned long)(mil / 1000u), (unsigned long)(mil % 1000u));
        printf(c->norm ? " (alvo 1.000)\n" : " (teoria Es = %lu.%03lu)\n",
               (unsigned long)(c->es_num / 3u), (unsigned long)((c->es_num % 3u) * 1000u / 3u));
    }
    if (cyc_per_batch)
        printf(" Leitura pela CPU   : %lu ciclos/lote (sem contar a impressao)\n", (unsigned long)cyc_per_batch);
    draw_constellation(c);
    printf("\n (qualquer tecla interrompe)\n");
}

// ----------------------------------------------------------------------
// Programa principal
// ----------------------------------------------------------------------
int tx_demo(void);
void helloc(void);

void helloc(void)
{
    tx_demo();
}

int tx_demo(void)
{
    cfg_t c;
    prbs_t gold;
    static uint32_t hw_w[MAX_WORDS], gold_w[MAX_WORDS];
    static uint32_t sym_word[MAX_NSYM];

    printf("\n=== Demo TX: LFSR PRBS -> Modulador ===\n");
    if (read_config(&c) != 0) return 1;
    if (prbs_init(&gold, c.order, c.pb) != 0) return 1;

    memset(&st, 0, sizeof(st));
    energy_sum = 0;
    build_levels(&c);
    uint32_t total_batches = (uint32_t)((gold.period + (uint64_t)c.pb - 1) / (uint64_t)c.pb);
    uint32_t run_batches   = total_batches < MAX_BATCHES ? total_batches : MAX_BATCHES;
    uint32_t refresh       = run_batches / 40 ? run_batches / 40 : 1;   // ~40 quadros
    uint32_t last_mask     = (c.pb % 32) ? ((1u << (c.pb % 32)) - 1u) : 0xFFFFFFFFu;

    cycles_init();
    while (KEY_PRESSED()) { }                 // descarta teclas pendentes

    REG_WR(ADDR_CONFIG, 1u);                  // Start
    uint64_t busy = 0;                        // Ciclos gastos lendo/verificando (sem a tela)
    int stopped = 0;

    while (st.batches < run_batches) {
        uint32_t tb = cycles_now();
        // 1. Espera o lote
        uint32_t s, timeout = POLL_TIMEOUT;
        do { s = REG_RD(ADDR_STATUS); } while (!(s & STATUS_DONE) && --timeout);
        if (!timeout) {
            printf("\nERRO: timeout esperando Done (lote %lu)\n", (unsigned long)st.batches);
            st.errors++;
            break;
        }

        // 2. Lê símbolos, palavras altas e DATA (por último: libera o próximo lote)
        for (int k = 0; k < c.nsym; k++)
            sym_word[k] = REG_RD(ADDR_SYM_BASE + k);
        for (int w = 1; w < c.nwords; w++)
            hw_w[w] = REG_RD(ADDR_SYM_BASE + c.nsym + w - 1);
        hw_w[0] = REG_RD(ADDR_DATA);
        hw_w[c.nwords - 1] &= last_mask;

        // 3. Compara com o golden
        int fin = prbs_next(&gold, gold_w, c.nwords);
        for (int w = 0; w < c.nwords; w++) {
            if (hw_w[w] != gold_w[w]) {
                if (st.errors < MAX_ERR_PRINTS)
                    printf("\nERRO lote %lu: DATA[%d] = 0x%08lx esperado 0x%08lx\n",
                           (unsigned long)st.batches, w,
                           (unsigned long)hw_w[w], (unsigned long)gold_w[w]);
                st.errors++;
            }
        }
        for (int k = 0; k < c.nsym; k++) {
            int16_t hi = (int16_t)(sym_word[k] & 0xFFFFu);
            int16_t hq = (int16_t)(sym_word[k] >> 16);
            uint32_t sb = get_bits(gold_w, k * c.bps, c.bps);
            uint32_t gi, gq;
            int16_t ei, eq;
            if (c.is_qam) {
                gi = sb >> c.k1d;
                gq = sb & (uint32_t)(c.levels - 1);
                ei = (int16_t)lut_gray[gi];
                eq = (int16_t)lut_gray[gq];
            } else {
                gi = sb; gq = 0;
                ei = (int16_t)lut_gray[gi];
                eq = 0;
            }
            energy_sum += (uint64_t)((int64_t)hi * hi) + (uint64_t)((int64_t)hq * hq);
            if (hi != ei || hq != eq) {
                if (st.errors < MAX_ERR_PRINTS)
                    printf("\nERRO lote %lu sym[%d]: (%d,%d) esperado (%d,%d)\n",
                           (unsigned long)st.batches, k, hi, hq, ei, eq);
                st.errors++;
            }
            // Histograma pela posição binária do ponto (eixo crescente)
            st.hist[c.is_qam ? gray2bin(gq) : 0][gray2bin(gi)]++;
        }

        seq_stats(&c, &gold, gold_w, fin);
        st.batches++;
        st.symbols      += (uint32_t)c.nsym;
        st.bits_checked += (uint64_t)c.pb;

        if ((s & STATUS_FINISH) && !fin) {
            printf("\nERRO: Finish do hardware antes do modelo (lote %lu)\n",
                   (unsigned long)st.batches);
            st.errors++;
        }

        busy += (uint64_t)(cycles_now() - tb);

        // 4. Atualiza a tela (fora da medição: a impressão pela serial é lenta)
        if (st.batches % refresh == 0 || fin)
            draw_screen(&c, gold.period, total_batches, (uint32_t)(busy / st.batches));

        if (fin) break;
        if (KEY_PRESSED()) { stopped = 1; break; }
    }

    REG_WR(ADDR_CONFIG, 0u);                  // Para o gerador

    // ------------------------------------------------------------------
    // Resumo final
    // ------------------------------------------------------------------
    uint32_t cpb = st.batches ? (uint32_t)(busy / st.batches) : 0;
    draw_screen(&c, gold.period, total_batches, cpb);

    printf("\n------------------------------------------------------------------\n");
    printf(" Propriedades da sequencia PRBS%d", c.order);
    if (st.full_period) {
        // LFSR com realimentação XNOR: sequência complementar à m-sequence XOR
        uint64_t half = 1ULL << (c.order - 1);
        printf(" (periodo completo, %lu bits, realimentacao XNOR)\n", (unsigned long)st.period_bits);
        printf("   Zeros : %lu (teoria 2^(N-1)   = %lu) %s\n", (unsigned long)st.zeros,
               (unsigned long)half, st.zeros == half ? "OK" : "DIVERGE");
        printf("   Uns   : %lu (teoria 2^(N-1)-1 = %lu) %s\n", (unsigned long)st.ones,
               (unsigned long)(half - 1), st.ones == half - 1 ? "OK" : "DIVERGE");
        printf("   Maior corrida de 0s: %lu (teoria N   = %d) %s\n", (unsigned long)st.max_run0,
               c.order, st.max_run0 == (uint32_t)c.order ? "OK" : "DIVERGE");
        printf("   Maior corrida de 1s: %lu (teoria N-1 = %d) %s\n", (unsigned long)st.max_run1,
               c.order - 1, st.max_run1 == (uint32_t)(c.order - 1) ? "OK" : "DIVERGE");
    } else {
        printf(" (parcial: %lu de %lu bits)\n", (unsigned long)st.period_bits,
               (unsigned long)gold.period);
        printf("   Uns: %lu | Zeros: %lu | Maior corrida 1s: %lu | 0s: %lu\n",
               (unsigned long)st.ones, (unsigned long)st.zeros,
               (unsigned long)st.max_run1, (unsigned long)st.max_run0);
        if (!stopped)
            printf("   Periodo longo: demo limitado a %lu lotes.\n", (unsigned long)MAX_BATCHES);
    }

    uint64_t rate = (uint64_t)c.pb * (uint64_t)CLK_FREQ;
    printf("\n Taxa do datapath (1 lote por ciclo): %d bits x %lu MHz = %lu.%03lu Gbps\n",
           c.pb, (unsigned long)(CLK_FREQ / 1000000u),
           (unsigned long)(rate / 1000000000ULL), (unsigned long)((rate / 1000000ULL) % 1000ULL));
    printf("                                      %d simbolos x %lu MHz = %lu Msimb/s\n",
           c.nsym, (unsigned long)(CLK_FREQ / 1000000u),
           (unsigned long)((uint64_t)c.nsym * CLK_FREQ / 1000000ULL));
    if (cpb)
        printf(" Neste demo a CPU le cada lote: %lu ciclos/lote (ritmo da CPU).\n",
               (unsigned long)cpb);
    printf("------------------------------------------------------------------\n");
    printf(st.errors == 0 ? " *** TESTE PASSOU *** (%lu lotes, %lu simbolos, 0 erros)\n"
                          : " *** TESTE FALHOU *** (%lu lotes, %lu simbolos)\n",
           (unsigned long)st.batches, (unsigned long)st.symbols);
    if (st.errors) printf(" Erros: %lu\n", (unsigned long)st.errors);
    return st.errors != 0;
}

#ifdef HOST_TEST
int main(void) { return tx_demo(); }
#endif
