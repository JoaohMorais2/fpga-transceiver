`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// IP: Banco de Registradores (Memory-Mapped Interface)
// ----------------------------------------------------------------------

module register_bank #(
    parameter integer DATA_WIDTH = 32,
    parameter integer ADDR_WIDTH = 32
)(
    // --- Interface com o Processador (CPU / Wishbone Shim) ---
    input  logic                  i_clk,
    input  logic                  i_rst_n,
    input  logic                  i_valid,
    input  logic                  i_w_r,   // 1: Escrita (Write), 0: Leitura (Read)
    input  logic [ADDR_WIDTH-1:0] i_addr,
    input  logic [DATA_WIDTH-1:0] i_data,
    output logic [DATA_WIDTH-1:0] o_data,

    // --- Interface com o Hardware Interno (LFSR PRBS) ---
    output logic                  o_lfsr_run,    
    input  logic                  i_prbs_valid,  
    input  logic [DATA_WIDTH-1:0] i_prbs_data,   
    input  logic                  i_prbs_finish  
);

    // Mapeamento de Endereços
    localparam integer ADDR_DATA   = 0; 
    localparam integer ADDR_CONFIG = 1; 
    localparam integer ADDR_STATUS = 2; 

    logic [DATA_WIDTH-1:0] mem [0:2];

    // --- Lógica Combinacional ---
    assign o_data = mem[i_addr];

    // O LFSR só avança se:
    // 1. Estiver habilitado (CONFIG[0] == 1)
    // 2. O lote anterior já tiver sido lido pela CPU (STATUS[0]/Done == 0)
    // 3. Não estiver entregando um lote válido neste exato ciclo (!i_prbs_valid evita gerar 2 lotes seguidos)
    assign o_lfsr_run = mem[ADDR_CONFIG][0] && !mem[ADDR_STATUS][0] && !i_prbs_valid;

    // --- Lógica Sequencial de Atualização ---
    always_ff @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            mem[ADDR_DATA]   <= '0;
            mem[ADDR_CONFIG] <= '0;
            mem[ADDR_STATUS] <= '0;
        end
        else begin
            // 1. Acesso da CPU
            if (i_valid) begin
                if (i_w_r) begin
                    mem[i_addr] <= i_data;
                    // Se a CPU está ligando o IP (escrevendo Enable=1 no CONFIG), limpa o STATUS antigo
                    if (i_addr == ADDR_CONFIG && i_data[0]) begin
                        mem[ADDR_STATUS] <= '0;
                    end
                end
                else if (i_addr == ADDR_DATA) begin
                    // Auto-Clear do bit Done (Bit 0) ao ler ADDR_DATA, preservando o Finish (Bit 1)
                    mem[ADDR_STATUS] <= {mem[ADDR_STATUS][31:2], mem[ADDR_STATUS][1], 1'b0};
                end
            end

            // 2. Atualização pelo Hardware (LFSR)
            // Como o LFSR só levanta i_prbs_valid após um ciclo autorizado por o_lfsr_run,
            // basta checar i_prbs_valid aqui.
            if (i_prbs_valid) begin
                mem[ADDR_DATA] <= i_prbs_data; 
                
                if (i_prbs_finish) begin
                    // Seta Done (Bit 0) e Finish (Bit 1)
                    mem[ADDR_STATUS] <= {mem[ADDR_STATUS][31:2], 1'b1, 1'b1};
                    // Desliga o Enable automaticamente ao fim do período estatístico
                    mem[ADDR_CONFIG] <= {mem[ADDR_CONFIG][31:1], 1'b0}; 
                end else begin
                    // Seta apenas o Done (Bit 0)
                    mem[ADDR_STATUS] <= {mem[ADDR_STATUS][31:2], mem[ADDR_STATUS][1], 1'b1};
                end
            end
        end
    end

endmodule