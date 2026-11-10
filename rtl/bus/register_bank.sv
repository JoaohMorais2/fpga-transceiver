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
    input  logic                  i_rst_n, // Recomendado adicionar para limpar a memória
    input  logic                  i_valid, // NOVO SINAL: Indica requisição válida do SoC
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

    // O array de memória inicializado
    logic [DATA_WIDTH-1:0] mem [0:2];

    // --- Lógica Combinacional ---
    // A CPU lê continuamente o endereço solicitado
    assign o_data = mem[i_addr];

    // Hardware roda se: Enable (Bit 0 do CONFIG) == 1 E Done (Bit 0 do STATUS) == 0
    assign o_lfsr_run = mem[ADDR_CONFIG][0] && !mem[ADDR_STATUS][0];

    // --- Lógica Sequencial de Atualização ---
    always_ff @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            mem[ADDR_DATA]   <= '0;
            mem[ADDR_CONFIG] <= '0;
            mem[ADDR_STATUS] <= '0;
        end
        else begin
            // 1. Acesso da CPU (Prioridade Externa)
            if (i_valid) begin
                if (i_w_r) begin
                    // CPU está a escrever
                    mem[i_addr] <= i_data;
                end
                else if (i_addr == ADDR_DATA) begin
                    // CPU está a ler o DATA: Aciona o Auto-Clear do Done (preservando o Finish)
                    mem[ADDR_STATUS] <= {mem[ADDR_STATUS][31:2], mem[ADDR_STATUS][1], 1'b0};
                end
            end

            // 2. Atualização pelo Hardware (LFSR)
            // Se o gerador entregou um lote válido E estava autorizado
            if (i_prbs_valid && o_lfsr_run) begin
                mem[ADDR_DATA] <= i_prbs_data; 
                
                // Trata o evento de Fim de Ciclo (Finish)
                if (i_prbs_finish) begin
                    // Seta Done (Bit 0) e Finish (Bit 1)
                    mem[ADDR_STATUS] <= {mem[ADDR_STATUS][31:2], 1'b1, 1'b1};
                    // Desliga o Enable
                    mem[ADDR_CONFIG] <= {mem[ADDR_CONFIG][31:1], 1'b0}; 
                end else begin
                    // Seta apenas o Done (Bit 0)
                    mem[ADDR_STATUS] <= {mem[ADDR_STATUS][31:2], mem[ADDR_STATUS][1], 1'b1};
                end
            end
        end
    end

endmodule