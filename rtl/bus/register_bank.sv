`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// IP: Banco de Registradores (Memory-Mapped Interface) - TX com Modulador
// ----------------------------------------------------------------------
// Mapa de registradores (índice de palavra de 32 bits):
//
//  Offset             Nome          Acesso  Descrição
//  0                  DATA          R       Bits PRBS do lote [31:0]. LER POR ÚLTIMO:
//                                           a leitura faz Auto-Clear do Done.
//  1                  CONFIG        R/W     [0] Enable (Start). Zerado pelo HW no Finish.
//  2                  STATUS        R       [0] Done (lote pronto) | [1] Finish (2^N-1 atingido)
//  3                  INFO          R       [7:0] N_SYM | [11:8] BITS_PER_SYM | [12] NORM_ENERGY |
//                                           [15] IS_QAM | [19:16] SYM_WIDTH-1 | [23:20] FRAC_BITS |
//                                           [31:24] PRBS_ORDER
//  4 .. 4+N_SYM-1     SYM[s]        R       {Q[s], I[s]}: Q nos 16 bits altos, I nos
//                                           16 bits baixos (complemento de 2, sign-ext)
//  4+N_SYM ..         DATA_HI[w]    R       Palavras extras do lote PRBS quando
//                                           N_SYM*log2(M) > 32 (ex.: 64-QAM, N_SYM=8 -> 48 bits)
//
// Handshake com o datapath (tx_top):
//  - o_lfsr_run é um PULSO de 1 ciclo: só dispara se Enable=1, Done=0 e não
//    houver lote em trânsito (r_pending). Isso garante exatamente 1 lote por
//    requisição, independente da latência do pipeline (LFSR + modulador).
//  - O lote completo (bits + símbolos + finish) chega alinhado em i_batch_valid,
//    quando então Done é setado e r_pending é liberado.
// ----------------------------------------------------------------------

module register_bank #(
    parameter integer DATA_WIDTH   = 32,
    parameter integer ADDR_WIDTH   = 32,
    parameter integer N_SYM        = 8,
    parameter integer SYM_WIDTH    = 16,
    parameter integer BITS_PER_SYM = 4,
    parameter integer PRBS_ORDER   = 7,
    parameter integer IS_QAM       = 1,     // 1: QAM, 0: PAM (informado no INFO[15])
    parameter integer FRAC_BITS    = 0,     // Informado no INFO[23:20]
    parameter integer NORM_ENERGY  = 0,     // Informado no INFO[12]
    parameter integer PRBS_WIDTH   = N_SYM * BITS_PER_SYM
)(
    // --- Interface com o Processador (CPU / Wishbone Shim) ---
    input  logic                         i_clk,
    input  logic                         i_rst_n,
    input  logic                         i_valid,
    input  logic                         i_w_r,   // 1: Escrita (Write), 0: Leitura (Read)
    input  logic [ADDR_WIDTH-1:0]        i_addr,
    input  logic [DATA_WIDTH-1:0]        i_data,
    output logic [DATA_WIDTH-1:0]        o_data,

    // --- Interface com o Datapath TX (tx_top) ---
    output logic                         o_lfsr_run,
    input  logic                         i_batch_valid,
    input  logic [PRBS_WIDTH-1:0]        i_prbs_data,
    input  logic                         i_prbs_finish,
    input  var logic signed [SYM_WIDTH-1:0] i_sym_i [0:N_SYM-1],
    input  var logic signed [SYM_WIDTH-1:0] i_sym_q [0:N_SYM-1]
);

    // --- Mapa de Endereços ---
    localparam integer ADDR_DATA         = 0;
    localparam integer ADDR_CONFIG       = 1;
    localparam integer ADDR_STATUS       = 2;
    localparam integer ADDR_INFO         = 3;
    localparam integer ADDR_SYM_BASE     = 4;
    localparam integer N_PRBS_WORDS      = (PRBS_WIDTH + DATA_WIDTH - 1) / DATA_WIDTH;
    localparam integer ADDR_DATA_HI_BASE = ADDR_SYM_BASE + N_SYM;
    // Total de registradores (deve bater com REGISTER_NUM do wb_slave)
    localparam integer REG_COUNT         = ADDR_DATA_HI_BASE + (N_PRBS_WORDS - 1);

    localparam integer HALF_W     = DATA_WIDTH / 2;
    localparam integer PRBS_PAD_W = N_PRBS_WORDS * DATA_WIDTH;

    localparam logic [DATA_WIDTH-1:0] INFO_VALUE =
        DATA_WIDTH'({8'(PRBS_ORDER), 4'(FRAC_BITS), 4'(SYM_WIDTH - 1), 1'(IS_QAM), 2'b00,
                    1'(NORM_ENERGY), 4'(BITS_PER_SYM), 8'(N_SYM)});

    // --- Verificação de Parâmetros em Simulação ---
    // synthesis translate_off
    initial begin
        if (FRAC_BITS > 15 || SYM_WIDTH > 16)
            $fatal(1, "[REGISTER_BANK] INFO comporta FRAC_BITS <= 15 e SYM_WIDTH <= 16.");
        if (SYM_WIDTH > HALF_W)
            $fatal(1, "[REGISTER_BANK] SYM_WIDTH=%0d nao cabe em meia palavra (%0d bits) para empacotar {Q,I}.",
                   SYM_WIDTH, HALF_W);
        if (PRBS_WIDTH != N_SYM * BITS_PER_SYM)
            $fatal(1, "[REGISTER_BANK] PRBS_WIDTH=%0d diferente de N_SYM*BITS_PER_SYM=%0d.",
                   PRBS_WIDTH, N_SYM * BITS_PER_SYM);
    end
    // synthesis translate_on

    // --- Registradores ---
    logic [DATA_WIDTH-1:0] r_config;
    logic [DATA_WIDTH-1:0] r_status;
    logic [PRBS_PAD_W-1:0] r_prbs;
    logic [DATA_WIDTH-1:0] r_sym [0:N_SYM-1];
    logic                  r_pending; // Lote requisitado ao datapath e ainda não recebido

    // --- Controle do datapath (pulso de 1 ciclo por lote) ---
    assign o_lfsr_run = r_config[0] && !r_status[0] && !r_pending;

    // --- Leitura combinacional (mux por endereço) ---
    always_comb begin
        o_data = '0;
        if      (i_addr == ADDR_DATA)   o_data = r_prbs[DATA_WIDTH-1:0];
        else if (i_addr == ADDR_CONFIG) o_data = r_config;
        else if (i_addr == ADDR_STATUS) o_data = r_status;
        else if (i_addr == ADDR_INFO)   o_data = INFO_VALUE;

        for (int k = 0; k < N_SYM; k++) begin
            if (i_addr == ADDR_SYM_BASE + k) o_data = r_sym[k];
        end

        for (int w = 1; w < N_PRBS_WORDS; w++) begin
            if (i_addr == ADDR_DATA_HI_BASE + w - 1) o_data = r_prbs[w*DATA_WIDTH +: DATA_WIDTH];
        end
    end

    // --- Lógica Sequencial de Atualização ---
    always_ff @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            r_config  <= '0;
            r_status  <= '0;
            r_prbs    <= '0;
            r_pending <= 1'b0;
            for (int k = 0; k < N_SYM; k++) r_sym[k] <= '0;
        end
        else begin
            // 0. Requisição de lote enviada ao datapath
            if (o_lfsr_run) begin
                r_pending <= 1'b1;
            end

            // 1. Acesso da CPU (apenas CONFIG é gravável)
            if (i_valid) begin
                if (i_w_r) begin
                    if (i_addr == ADDR_CONFIG) begin
                        r_config <= i_data;
                        // Ligando o IP (Enable=1): limpa o STATUS antigo
                        if (i_data[0]) r_status <= '0;
                    end
                end
                else if (i_addr == ADDR_DATA) begin
                    // Auto-Clear do Done ao ler DATA (Finish é preservado)
                    r_status[0] <= 1'b0;
                end
            end

            // 2. Chegada do lote completo (bits + símbolos alinhados)
            if (i_batch_valid) begin
                r_pending   <= 1'b0;
                r_prbs      <= PRBS_PAD_W'(i_prbs_data);
                for (int k = 0; k < N_SYM; k++) begin
                    // Sign-extension de cada eixo para meia palavra
                    r_sym[k] <= {HALF_W'(i_sym_q[k]), HALF_W'(i_sym_i[k])};
                end
                r_status[0] <= 1'b1;               // Done
                if (i_prbs_finish) begin
                    r_status[1] <= 1'b1;           // Finish
                    r_config[0] <= 1'b0;           // Desliga o Enable no fim do período
                end
            end
        end
    end

endmodule
