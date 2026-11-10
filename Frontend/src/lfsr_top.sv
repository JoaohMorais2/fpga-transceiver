`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// IP Top: Integração LFSR PRBS + Banco de Registradores
// ----------------------------------------------------------------------

module lfsr_top #(
    parameter integer DATA_WIDTH = 32,
    parameter integer ADDR_WIDTH = 32,
    parameter integer PRBS_ORDER = 7
)(
    // Sinais globais
    input  logic                  i_clk,
    input  logic                  i_rst_n, 
    
    // Interface externa (CPU)
    input  logic                  i_valid, // NOVO SINAL: Requisicao valida do Wishbone
    input  logic                  i_w_r,   // 1 para Escrita, 0 para Leitura
    input  logic [ADDR_WIDTH-1:0] i_addr,
    input  logic [DATA_WIDTH-1:0] i_data,
    output logic [DATA_WIDTH-1:0] o_data
);

    // --- Fios (Wires) de Interconexão Interna ---
    logic                  w_lfsr_run;
    logic                  w_prbs_valid;
    logic                  w_prbs_finish;
    logic [DATA_WIDTH-1:0] w_prbs_data;

    // --- Instanciação do Banco de Registradores ---
    register_bank #(
        .DATA_WIDTH(DATA_WIDTH),
        .ADDR_WIDTH(ADDR_WIDTH)
    ) uu_register_bank (
        // Conexão com o mundo exterior (CPU)
        .i_clk        (i_clk),
        .i_rst_n      (i_rst_n),      // LIGADO: Repassando o reset para limpar a memória
        .i_valid      (i_valid),      // LIGADO: Repassando o sinal de Valid
        .i_w_r        (i_w_r),
        .i_addr       (i_addr),
        .i_data       (i_data),
        .o_data       (o_data),
        
        // Conexão com o mundo interno (LFSR)
        .o_lfsr_run   (w_lfsr_run),
        .i_prbs_valid (w_prbs_valid),
        .i_prbs_data  (w_prbs_data),
        .i_prbs_finish(w_prbs_finish)
    );

    // --- Instanciação do Núcleo LFSR PRBS ---
    lfsr_prbs #(
        .PRBS_ORDER   (PRBS_ORDER),
        .PARALLEL_BITS(DATA_WIDTH) // O LFSR gera exatamente a largura do barramento
    ) uu_lfsr_core (
        .clk          (i_clk),
        .rst_n        (i_rst_n),
        .i_enable     (w_lfsr_run),    // Recebe a permissão do Banco de Registradores
        .o_valid      (w_prbs_valid),  // Avisa o Banco que gerou o dado
        .o_prbs_data  (w_prbs_data),   // Envia o dado para o Banco
        .o_finish     (w_prbs_finish)  // Avisa o Banco se encerrou a sequência
    );

endmodule