// ----------------------------------------------------------------------
// Modelo golden em C do datapath TX (LFSR PRBS XNOR + mapeamento Gray)
// Espelha o comportamento de rtl/tx/lfsr_prbs.sv + rtl/tx/modulator.sv
// Limites: PRBS_ORDER <= 63 e N_SYM*log2(M) <= 64 bits por lote.
// ----------------------------------------------------------------------
#ifndef TX_GOLDEN_H
#define TX_GOLDEN_H

#include <stdint.h>

typedef struct {
    uint64_t state;
    uint64_t counter;
    uint64_t period;
    uint64_t seed;
    int      order;
    int      tap;
    int      pb;      // bits por lote = N_SYM * log2(M)
} prbs_model_t;

// Tap secundário da realimentação ~(s[0] ^ s[tap]) usado no lfsr_prbs.sv
static inline int prbs_tap(int order)
{
    switch (order) {
        case 7:  return 1;
        case 9:  return 4;
        case 11: return 2;
        case 15: return 1;
        case 23: return 5;
        case 31: return 3;
        default: return -1;   // ordem sem modelo
    }
}

// Retorna 0 em sucesso, -1 se a ordem/largura não for suportada
static inline int prbs_init(prbs_model_t *m, int order, int pb)
{
    m->order   = order;
    m->tap     = prbs_tap(order);
    m->pb      = pb;
    m->period  = (1ULL << order) - 1ULL;
    m->seed    = 1ULL << (order - 1);
    m->state   = m->seed;
    m->counter = 0;
    return (m->tap < 0 || pb < 1 || pb > 64 || order > 63) ? -1 : 0;
}

// Um passo serial: fb = XNOR(s[0], s[tap]); s = {fb, s[N-1:1]}
static inline uint32_t prbs_step(uint64_t *s, int order, int tap)
{
    uint32_t fb = (uint32_t)(~((*s) ^ ((*s) >> tap)) & 1ULL);
    *s = ((*s) >> 1) | ((uint64_t)fb << (order - 1));
    return fb;
}

// Gera o próximo lote (bit i do lote = i-ésimo bit gerado). Retorna 1 no Finish.
static inline int prbs_next(prbs_model_t *m, uint64_t *bits)
{
    uint64_t s = m->state;
    uint64_t b = 0;
    for (int i = 0; i < m->pb; i++)
        b |= (uint64_t)prbs_step(&s, m->order, m->tap) << i;
    *bits = b;

    if (m->counter + (uint64_t)m->pb >= m->period) {
        m->state   = m->seed;   // lfsr_prbs restaura a SEED ao fechar o período
        m->counter = 0;
        return 1;
    }
    m->state    = s;
    m->counter += (uint64_t)m->pb;
    return 0;
}

// Amplitude 1D a partir do índice Gray: 2*bin - (L-1), escalada por 2^frac
static inline int32_t gray_amp(uint32_t g, int levels, int frac)
{
    uint32_t b = 0;
    for (; g; g >>= 1) b ^= g;   // Gray -> binário (XOR prefixo)
    return ((int32_t)(2 * b) - (levels - 1)) * (1 << frac);
}

// Símbolo esperado s de um lote (s = 0 nos bits menos significativos)
static inline void expected_sym(uint64_t bits, int s, int bps, int is_qam, int frac,
                                int16_t *ei, int16_t *eq)
{
    uint32_t sb = (uint32_t)((bits >> (s * bps)) & ((1ULL << bps) - 1ULL));
    if (is_qam) {
        int k = bps / 2;
        int l = 1 << k;
        *ei = (int16_t)gray_amp(sb >> k, l, frac);
        *eq = (int16_t)gray_amp(sb & (uint32_t)(l - 1), l, frac);
    } else {
        *ei = (int16_t)gray_amp(sb, 1 << bps, frac);
        *eq = 0;
    }
}

#endif // TX_GOLDEN_H
