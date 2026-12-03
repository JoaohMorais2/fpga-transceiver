`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// IP Top: Banco de Registradores + Datapath TX (LFSR PRBS -> Modulador)
// ----------------------------------------------------------------------

module lfsr_top #(
    parameter integer DATA_WIDTH = 32,
    parameter integer ADDR_WIDTH = 32,
    parameter integer PRBS_ORDER = 7,
    parameter string  MOD_TYPE   = "qam",
    parameter integer M          = 16,
    parameter integer N_SYM      = 8,
    parameter integer SYM_WIDTH  = 16,
    parameter integer FRAC_BITS  = 0,
    parameter integer NORM_ENERGY = 0
)(
    // Sinais globais
    input  logic                         i_clk,
    input  logic                         i_rst_n,

    // Interface externa (CPU)
    input  logic                         i_valid, // Requisição válida do Wishbone
    input  logic                         i_w_r,   // 1 para Escrita, 0 para Leitura
    input  logic [ADDR_WIDTH-1:0]        i_addr,
    input  logic [DATA_WIDTH-1:0]        i_data,
    output logic [DATA_WIDTH-1:0]        o_data,

    // Saída de símbolos em tempo real (futuro DAC / ILA)
    output logic                         o_sym_valid,
    output logic signed [SYM_WIDTH-1:0]  o_sym_i [0:N_SYM-1],
    output logic signed [SYM_WIDTH-1:0]  o_sym_q [0:N_SYM-1]
);

    localparam integer BITS_PER_SYM = $clog2(M);
    localparam integer PRBS_WIDTH   = N_SYM * BITS_PER_SYM;
    localparam integer IS_QAM       = (MOD_TYPE == "qam" || MOD_TYPE == "QAM") ? 1 : 0;

    // --- Fios de Interconexão Interna ---
    logic                  w_lfsr_run;
    logic                  w_batch_valid;
    logic                  w_batch_finish;
    logic [PRBS_WIDTH-1:0] w_batch_data;

    // --- Banco de Registradores ---
    register_bank #(
        .DATA_WIDTH   (DATA_WIDTH),
        .ADDR_WIDTH   (ADDR_WIDTH),
        .N_SYM        (N_SYM),
        .SYM_WIDTH    (SYM_WIDTH),
        .BITS_PER_SYM (BITS_PER_SYM),
        .PRBS_ORDER   (PRBS_ORDER),
        .IS_QAM       (IS_QAM),
        .FRAC_BITS    (FRAC_BITS),
        .NORM_ENERGY  (NORM_ENERGY),
        .PRBS_WIDTH   (PRBS_WIDTH)
    ) uu_register_bank (
        .i_clk         (i_clk),
        .i_rst_n       (i_rst_n),
        .i_valid       (i_valid),
        .i_w_r         (i_w_r),
        .i_addr        (i_addr),
        .i_data        (i_data),
        .o_data        (o_data),

        .o_lfsr_run    (w_lfsr_run),
        .i_batch_valid (w_batch_valid),
        .i_prbs_data   (w_batch_data),
        .i_prbs_finish (w_batch_finish),
        .i_sym_i       (o_sym_i),
        .i_sym_q       (o_sym_q)
    );

    // --- Datapath TX: LFSR -> Modulador (sem gearbox) ---
    tx_top #(
        .PRBS_ORDER (PRBS_ORDER),
        .MOD_TYPE   (MOD_TYPE),
        .M          (M),
        .N_SYM      (N_SYM),
        .SYM_WIDTH  (SYM_WIDTH),
        .FRAC_BITS  (FRAC_BITS),
        .NORM_ENERGY(NORM_ENERGY)
    ) uu_tx_top (
        .i_clk       (i_clk),
        .i_rst_n     (i_rst_n),
        .i_enable    (w_lfsr_run),
        .o_valid     (w_batch_valid),
        .o_prbs_data (w_batch_data),
        .o_finish    (w_batch_finish),
        .o_sym_i     (o_sym_i),
        .o_sym_q     (o_sym_q)
    );

    assign o_sym_valid = w_batch_valid;

endmodule
