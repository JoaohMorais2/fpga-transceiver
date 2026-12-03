`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// IP: Datapath TX (LFSR PRBS -> Modulador Paralelo)
// ----------------------------------------------------------------------
// - Sem gearbox: PARALLEL_BITS do LFSR = N_SYM * log2(M) (casamento exato).
// - Latência total: 2 ciclos de i_enable até o_valid
//     ciclo 1: registro de saída do lfsr_prbs
//     ciclo 2: registro de saída do modulator
// - o_prbs_data e o_finish são atrasados 1 ciclo para ficarem ALINHADOS
//   com os símbolos (o_valid). Assim, cada pulso de o_valid entrega um
//   "lote" coerente: bits brutos + N_SYM símbolos I/Q + flag de fim.
// ----------------------------------------------------------------------

module tx_top #(
    parameter int    PRBS_ORDER = 7,
    parameter string MOD_TYPE   = "qam",
    parameter int    M          = 16,
    parameter int    N_SYM      = 8,
    parameter int    SYM_WIDTH  = 16,
    parameter int    FRAC_BITS  = 0,
    parameter int    NORM_ENERGY = 0
)(
    input  logic                                 i_clk,
    input  logic                                 i_rst_n,
    input  logic                                 i_enable,

    // Lote alinhado (válido quando o_valid = 1)
    output logic                                 o_valid,
    output logic [(N_SYM * $clog2(M)) - 1 : 0]   o_prbs_data,
    output logic                                 o_finish,
    output logic signed [SYM_WIDTH-1:0]          o_sym_i [0:N_SYM-1],
    output logic signed [SYM_WIDTH-1:0]          o_sym_q [0:N_SYM-1]
);

    localparam int BITS_PER_SYM = $clog2(M);
    localparam int PRBS_WIDTH   = N_SYM * BITS_PER_SYM;

    // --- Fios internos ---
    logic                  w_prbs_valid;
    logic                  w_prbs_finish;
    logic [PRBS_WIDTH-1:0] w_prbs_data;

    // --- Gerador de bits (PARALLEL_BITS amarrado ao modulador) ---
    lfsr_prbs #(
        .PRBS_ORDER   (PRBS_ORDER),
        .PARALLEL_BITS(PRBS_WIDTH)
    ) uu_lfsr_prbs (
        .clk         (i_clk),
        .rst_n       (i_rst_n),
        .i_enable    (i_enable),
        .o_valid     (w_prbs_valid),
        .state_out   (),
        .o_prbs_data (w_prbs_data),
        .o_finish    (w_prbs_finish)
    );

    // --- Modulador paralelo (consome todos os bits do LFSR no mesmo ciclo) ---
    modulator #(
        .MOD_TYPE  (MOD_TYPE),
        .M         (M),
        .N_SYM     (N_SYM),
        .SYM_WIDTH (SYM_WIDTH),
        .FRAC_BITS (FRAC_BITS),
        .NORM_ENERGY(NORM_ENERGY)
    ) uu_modulator (
        .i_clk   (i_clk),
        .i_rst_n (i_rst_n),
        .i_valid (w_prbs_valid),
        .i_bits  (w_prbs_data),
        .o_valid (o_valid),
        .o_sym_i (o_sym_i),
        .o_sym_q (o_sym_q)
    );

    // --- Alinhamento dos bits brutos e do finish com a latência do modulador ---
    always_ff @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            o_prbs_data <= '0;
            o_finish    <= 1'b0;
        end else begin
            if (w_prbs_valid) begin
                o_prbs_data <= w_prbs_data;
            end
            o_finish <= w_prbs_valid & w_prbs_finish;
        end
    end

endmodule
