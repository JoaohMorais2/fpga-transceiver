`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// IP Upper Top: Wishbone Wrapper para o TX (LFSR PRBS + Modulador)
// ----------------------------------------------------------------------
// Mapa de registradores: ver register_bank.sv
// Saídas o_sym_* são planas (packed) para facilitar a instanciação pelo
// LiteX/Verilator e a futura ligação ao DAC/ILA:
//   símbolo s ocupa os bits [s*SYM_WIDTH +: SYM_WIDTH]
//   (s = 0 corresponde aos bits menos significativos do lote PRBS)
// ----------------------------------------------------------------------

module lfsr_wb_top #(
    parameter integer PRBS_ORDER   = 7,
    parameter integer ADDR_WIDTH   = 32,
    parameter integer DATA_WIDTH   = 32,
    parameter integer GRANULE      = 8,
    parameter integer SEL_WIDTH    = DATA_WIDTH / GRANULE,
    parameter integer WB_BYTE_ADDR = 0,      // 0: endereço de palavra (padrão LiteX) | 1: byte
    // --- Modulador ---
    parameter string  MOD_TYPE     = "qam",
    parameter integer M            = 16,
    parameter integer N_SYM        = 8,
    parameter integer SYM_WIDTH    = 16,
    parameter integer FRAC_BITS    = 0,
    parameter integer NORM_ENERGY  = 0       // 1: constelação com energia média unitária
)(
    // --- Interface Wishbone Padrão ---
    input  logic                         rst_i,   // Ativo em zero (mesma convenção do wb_slave)
    input  logic                         i_clk,
    input  logic [ADDR_WIDTH-1:0]        adr_i,
    input  logic [DATA_WIDTH-1:0]        dat_i,
    output logic [DATA_WIDTH-1:0]        dat_o,
    input  logic [SEL_WIDTH-1:0]         sel_i,
    input  logic                         we_i,
    input  logic                         stb_i,
    output logic                         ack_o,
    output logic                         err_o,
    input  logic                         cyc_i,

    // --- Saída de símbolos em tempo real (futuro DAC / ILA) ---
    output logic                         o_sym_valid,
    output logic [N_SYM*SYM_WIDTH-1:0]   o_sym_i,
    output logic [N_SYM*SYM_WIDTH-1:0]   o_sym_q
);

    // Número de registradores (deve bater com REG_COUNT do register_bank):
    // DATA, CONFIG, STATUS, INFO, N_SYM símbolos e palavras extras de PRBS
    localparam integer BITS_PER_SYM = $clog2(M);
    localparam integer PRBS_WIDTH   = N_SYM * BITS_PER_SYM;
    localparam integer N_PRBS_WORDS = (PRBS_WIDTH + DATA_WIDTH - 1) / DATA_WIDTH;
    localparam integer REGISTER_NUM = 4 + N_SYM + (N_PRBS_WORDS - 1);

    // --- Sinais da "Cola" (Shim Logic / Handshake Backend) ---
    logic                   w_mem_valid;
    logic                   w_mem_we;
    logic [ADDR_WIDTH-1:0]  w_mem_addr;
    logic [DATA_WIDTH-1:0]  w_mem_data_w;
    logic [DATA_WIDTH-1:0]  w_data_r;
    logic                   w_mem_ready;

    logic signed [SYM_WIDTH-1:0] w_sym_i [0:N_SYM-1];
    logic signed [SYM_WIDTH-1:0] w_sym_q [0:N_SYM-1];

    // O banco de registradores responde no mesmo ciclo: sempre pronto.
    assign w_mem_ready = 1'b1;

    // --- Ponte Wishbone (wb_slave) ---
    wb_slave #(
        .ADDR_WIDTH  (ADDR_WIDTH),
        .DATA_WIDTH  (DATA_WIDTH),
        .GRANULE     (GRANULE),
        .REGISTER_NUM(REGISTER_NUM),
        .SEL_WIDTH   (SEL_WIDTH),
        .WB_BYTE_ADDR(WB_BYTE_ADDR)
    ) uu_wb_slave (
        .rst_i(rst_i),
        .i_clk(i_clk),
        .adr_i(adr_i),
        .dat_i(dat_i),
        .dat_o(dat_o),
        .sel_i(sel_i),
        .we_i (we_i),
        .stb_i(stb_i),
        .ack_o(ack_o),
        .err_o(err_o),
        .cyc_i(cyc_i),

        .o_mem_valid  (w_mem_valid),
        .o_mem_we     (w_mem_we),
        .o_mem_addr   (w_mem_addr),
        .o_mem_data_w (w_mem_data_w),
        .i_mem_data_r (w_data_r),
        .i_mem_ready  (w_mem_ready)
    );

    // --- IP Central (Banco de Registradores + LFSR -> Modulador) ---
    lfsr_top #(
        .DATA_WIDTH (DATA_WIDTH),
        .ADDR_WIDTH (ADDR_WIDTH),
        .PRBS_ORDER (PRBS_ORDER),
        .MOD_TYPE   (MOD_TYPE),
        .M          (M),
        .N_SYM      (N_SYM),
        .SYM_WIDTH  (SYM_WIDTH),
        .FRAC_BITS  (FRAC_BITS),
        .NORM_ENERGY(NORM_ENERGY)
    ) uu_lfsr_top (
        .i_clk       (i_clk),
        .i_rst_n     (rst_i),
        .i_valid     (w_mem_valid),
        .i_w_r       (w_mem_we),
        .i_addr      (w_mem_addr),
        .i_data      (w_mem_data_w),
        .o_data      (w_data_r),
        .o_sym_valid (o_sym_valid),
        .o_sym_i     (w_sym_i),
        .o_sym_q     (w_sym_q)
    );

    // --- Achatamento das saídas de símbolos ---
    genvar s;
    generate
        for (s = 0; s < N_SYM; s++) begin : gen_flatten
            assign o_sym_i[s*SYM_WIDTH +: SYM_WIDTH] = w_sym_i[s];
            assign o_sym_q[s*SYM_WIDTH +: SYM_WIDTH] = w_sym_q[s];
        end
    endgenerate

endmodule
