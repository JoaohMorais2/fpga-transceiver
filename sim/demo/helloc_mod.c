// ----------------------------------------------------------------------
// Firmware bare-metal (LiteX / RISC-V): teste do TX LFSR -> Modulador
// ----------------------------------------------------------------------
// Fluxo por lote:
//   polling de STATUS.Done -> lê SYM[0..N_SYM-1] -> lê DATA_HI -> lê DATA
//   (por último: a leitura de DATA faz Auto-Clear do Done e libera o próximo lote)
// Repete até STATUS.Finish e compara tudo com o modelo golden (tx_golden.h).
//
// Compilar junto com tx_golden.h (mesma pasta). Ajuste os #defines abaixo para baterem com os parâmetros do lfsr_wb_top
// instanciado no lfsr_soc.py.
// ----------------------------------------------------------------------
#include <stdio.h>
#include <stdint.h>


#include "tx_golden.h"

// --- Parâmetros do hardware (devem bater com o lfsr_wb_top) ---
#ifndef TX_BASE
#define TX_BASE      0x80000000u
#endif
#ifndef MOD_IS_QAM
#define MOD_IS_QAM   1        // 1 = "qam", 0 = "pam"
#endif
#ifndef MOD_M
#define MOD_M        16
#endif
#ifndef N_SYM
#define N_SYM        8
#endif
#ifndef SYM_WIDTH
#define SYM_WIDTH    16
#endif
#ifndef FRAC_BITS
#define FRAC_BITS    0
#endif
#ifndef PRBS_ORDER
#define PRBS_ORDER   7
#endif

// --- Derivados ---
#define BPS           ((MOD_M >= 256) ? 8 : (MOD_M >= 128) ? 7 : (MOD_M >= 64) ? 6 : \
                       (MOD_M >= 32)  ? 5 : (MOD_M >= 16)  ? 4 : (MOD_M >= 8)  ? 3 : \
                       (MOD_M >= 4)   ? 2 : 1)
#define PB            (N_SYM * BPS)
#define N_PRBS_WORDS  ((PB + 31) / 32)

// --- Mapa de registradores (índice de palavra) ---
#define ADDR_DATA          0
#define ADDR_CONFIG        1
#define ADDR_STATUS        2
#define ADDR_INFO          3
#define ADDR_SYM_BASE      4
#define ADDR_DATA_HI_BASE  (ADDR_SYM_BASE + N_SYM)

#define STATUS_DONE    0x1u
#define STATUS_FINISH  0x2u

#define POLL_TIMEOUT    1000000u
#define PRINT_BATCHES   2        // Quantos lotes imprimir por completo
#define MAX_ERR_PRINTS  10

#ifdef HOST_TEST
uint32_t host_reg_read(uint32_t idx);
void     host_reg_write(uint32_t idx, uint32_t val);
#define REG_RD(i)     host_reg_read(i)
#define REG_WR(i, v)  host_reg_write((i), (v))
#else
#define REG(i)        (*(volatile uint32_t *)(uintptr_t)(TX_BASE + 4u * (uint32_t)(i)))
#define REG_RD(i)     REG(i)
#define REG_WR(i, v)  (REG(i) = (v))
#endif

static void print_hex64(uint64_t v)
{
    printf("0x%08lx%08lx", (unsigned long)(v >> 32), (unsigned long)(v & 0xFFFFFFFFu));
}

// Chamada pelo comando "helloc" do console da demo LiteX (main.c da demo).
// Uso: copie este arquivo por cima de demo/helloc.c (junto com tx_golden.h).
int tx_mod_test(void);
void helloc(void);

void helloc(void)
{
    tx_mod_test();
}

int tx_mod_test(void)
{

    printf("\n=== Teste TX: LFSR PRBS%d -> %s-%d, N_SYM=%d (%d bits/ciclo) ===\n",
           PRBS_ORDER, MOD_IS_QAM ? "QAM" : "PAM", MOD_M, N_SYM, PB);

    // 1. Confere a parametrização do hardware (também detecta erro de endereçamento)
    uint32_t info     = REG_RD(ADDR_INFO);
    uint32_t info_exp = ((uint32_t)PRBS_ORDER << 24) | ((uint32_t)SYM_WIDTH << 16) |
                        ((uint32_t)BPS << 8) | (uint32_t)N_SYM;
    if (info != info_exp) {
        printf("ERRO: INFO = 0x%08lx, esperado 0x%08lx.\n", (unsigned long)info, (unsigned long)info_exp);
        printf("      Verifique os parametros do lfsr_wb_top e o WB_BYTE_ADDR.\n");
        return 1;
    }
    printf("INFO OK (0x%08lx)\n", (unsigned long)info);

    prbs_model_t gold;
    if (prbs_init(&gold, PRBS_ORDER, PB) != 0) {
        printf("ERRO: modelo golden nao suporta PRBS%d com %d bits/lote.\n", PRBS_ORDER, PB);
        return 1;
    }
    const uint64_t pb_mask      = (PB == 64) ? ~0ULL : ((1ULL << PB) - 1ULL);
    const uint32_t exp_batches  = (uint32_t)((gold.period + PB - 1) / PB);

    // 2. Start
    REG_WR(ADDR_CONFIG, 1u);

    uint32_t n_batches = 0, n_err = 0;
    int      finished  = 0;

    for (;;) {
        // 2a. Polling de Done
        uint32_t st, timeout = POLL_TIMEOUT;
        do {
            st = REG_RD(ADDR_STATUS);
        } while (!(st & STATUS_DONE) && --timeout);
        if (!timeout) {
            printf("ERRO: timeout esperando Done no lote %lu (STATUS=0x%08lx)\n",
                   (unsigned long)n_batches, (unsigned long)st);
            n_err++;
            break;
        }

        // 2b. Símbolos
        uint32_t sym_word[N_SYM];
        for (int s = 0; s < N_SYM; s++)
            sym_word[s] = REG_RD(ADDR_SYM_BASE + s);

        // 2c. Bits brutos (DATA por último -> Auto-Clear do Done)
        uint64_t hw_bits = 0;
        for (int w = 1; w < N_PRBS_WORDS; w++)
            hw_bits |= (uint64_t)REG_RD(ADDR_DATA_HI_BASE + w - 1) << (32 * w);
        hw_bits |= (uint64_t)REG_RD(ADDR_DATA);

        // 2d. Comparação com o modelo golden
        uint64_t gold_bits;
        int gold_fin = prbs_next(&gold, &gold_bits);

        if ((hw_bits & pb_mask) != gold_bits) {
            if (n_err < MAX_ERR_PRINTS) {
                printf("ERRO lote %lu: DATA = ", (unsigned long)n_batches);
                print_hex64(hw_bits);
                printf(" esperado ");
                print_hex64(gold_bits);
                printf("\n");
            }
            n_err++;
        }

        if (n_batches < PRINT_BATCHES) {
            printf("Lote %lu  bits = ", (unsigned long)n_batches);
            print_hex64(hw_bits);
            printf("\n");
        }

        for (int s = 0; s < N_SYM; s++) {
            int16_t hi = (int16_t)(sym_word[s] & 0xFFFFu);
            int16_t hq = (int16_t)(sym_word[s] >> 16);
            int16_t ei, eq;
            expected_sym(gold_bits, s, BPS, MOD_IS_QAM, FRAC_BITS, &ei, &eq);

            if (n_batches < PRINT_BATCHES)
                printf("  sym[%d] = (%3d, %3d)\n", s, hi, hq);

            if (hi != ei || hq != eq) {
                if (n_err < MAX_ERR_PRINTS)
                    printf("ERRO lote %lu sym[%d]: (%d, %d) esperado (%d, %d)\n",
                           (unsigned long)n_batches, s, hi, hq, ei, eq);
                n_err++;
            }
        }

        n_batches++;

        if (st & STATUS_FINISH) {
            if (!gold_fin) {
                printf("ERRO: Finish do HW chegou antes do modelo (lote %lu)\n", (unsigned long)n_batches);
                n_err++;
            }
            finished = 1;
            break;
        }
        if (n_batches > exp_batches) {
            printf("ERRO: Finish nao chegou apos %lu lotes\n", (unsigned long)n_batches);
            n_err++;
            break;
        }
    }

    // 3. Resumo
    uint32_t cfg = REG_RD(ADDR_CONFIG);
    if (finished && (cfg & 1u)) {
        printf("ERRO: Enable nao foi desligado apos o Finish\n");
        n_err++;
    }
    if (finished && n_batches != exp_batches) {
        printf("ERRO: %lu lotes recebidos, esperado %lu\n",
               (unsigned long)n_batches, (unsigned long)exp_batches);
        n_err++;
    }

    printf("--------------------------------------------------\n");
    printf("Lotes: %lu | Simbolos: %lu | Erros: %lu\n",
           (unsigned long)n_batches, (unsigned long)(n_batches * N_SYM), (unsigned long)n_err);
    printf(n_err == 0 ? "*** TESTE PASSOU ***\n" : "*** TESTE FALHOU ***\n");

    return (int)(n_err != 0);
}

#ifdef HOST_TEST
int main(void) { return tx_mod_test(); }
#endif
