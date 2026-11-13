`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// IP Upper Top: Wishbone Wrapper para LFSR PRBS
// ----------------------------------------------------------------------

module lfsr_wb_top #(
    parameter integer PRBS_ORDER   = 7,
    parameter integer ADDR_WIDTH   = 32,
    parameter integer DATA_WIDTH   = 32,
    parameter integer GRANULE      = 8,
    parameter integer REGISTER_NUM = 3, 
    parameter integer SEL_WIDTH    = DATA_WIDTH / GRANULE
)(
    // --- Interface Wishbone Padrão ---
    input  logic                   rst_i,   // Reset ativo em zero (segundo o wb_slave referenciado)
    input  logic                   i_clk,
    input  logic [ADDR_WIDTH-1:0]  adr_i,
    input  logic [DATA_WIDTH-1:0]  dat_i,
    output logic [DATA_WIDTH-1:0]  dat_o,
    input  logic [SEL_WIDTH-1:0]   sel_i,
    input  logic                   we_i,
    input  logic                   stb_i,
    output logic                   ack_o,
    output logic                   err_o,
    input  logic                   cyc_i
);

    // --- Sinais da "Cola" (Shim Logic / Handshake Backend) ---
    logic                   w_mem_valid;
    logic                   w_mem_we;
    logic [ADDR_WIDTH-1:0]  w_mem_addr;
    logic [DATA_WIDTH-1:0]  w_mem_data_w;
    logic [DATA_WIDTH-1:0]  w_data_r;
    logic                   w_mem_ready;

    // --- Lógica de Adaptação (Shim Logic) ---
    // Como o 'lfsr_top' (Banco de Registradores) é de ciclo único e não possui latência 
    // ou estados de espera, ele está sempre pronto para processar a requisição de memória.
    assign w_mem_ready = 1'b1;

    // --- Instanciação da Ponte Wishbone (wb_slave) ---
    wb_slave #(
        .ADDR_WIDTH  (ADDR_WIDTH),
        .DATA_WIDTH  (DATA_WIDTH),
        .GRANULE     (GRANULE),
        .REGISTER_NUM(REGISTER_NUM), // Limita as transações aos endereços 0, 1 e 2
        .SEL_WIDTH   (SEL_WIDTH)
    ) uu_wb_slave (
        // Conexão com o barramento do SoC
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

        // Conexão com o Backend (Nosso IP)
        .o_mem_valid  (w_mem_valid),
        .o_mem_we     (w_mem_we),
        .o_mem_addr   (w_mem_addr),
        .o_mem_data_w (w_mem_data_w),
        .i_mem_data_r (w_data_r),
        .i_mem_ready  (w_mem_ready)
    );

    // --- Instanciação do IP Central (lfsr_top) ---
// --- Instanciação do IP Central (lfsr_top) ---
    lfsr_top #(
        .DATA_WIDTH (DATA_WIDTH),
        .ADDR_WIDTH (ADDR_WIDTH),
        .PRBS_ORDER (PRBS_ORDER)
    ) uu_lfsr_top (
        .i_clk    (i_clk),
        .i_rst_n  (rst_i), // rst_i no wb_slave é ativo em baixo (negedge), compatível com i_rst_n
        
        // CORREÇÃO: Passando o Valid separadamente
        .i_valid  (w_mem_valid), 
        
        // CORREÇÃO: O i_w_r agora recebe apenas a intenção de escrita pura
        .i_w_r    (w_mem_we), 
        
        .i_addr   (w_mem_addr),
        .i_data   (w_mem_data_w),
        .o_data   (w_data_r)
    );

endmodule