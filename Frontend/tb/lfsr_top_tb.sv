`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// Testbench: lfsr_top (Banco de Registradores + LFSR)
// ----------------------------------------------------------------------

module lfsr_top_tb;

    // Parâmetros (PRBS-7 para simulação rápida)
    localparam integer DATA_WIDTH = 32;
    localparam integer ADDR_WIDTH = 32;
    localparam integer PRBS_ORDER = 7;

    // Sinais do DUT
    logic                  i_clk;
    logic                  i_rst_n;
    logic                  i_w_r;
    logic [ADDR_WIDTH-1:0] i_addr;
    logic [DATA_WIDTH-1:0] i_data;
    logic [DATA_WIDTH-1:0] o_data;

    // Variáveis de teste
    logic [DATA_WIDTH-1:0] read_val;

    // Instanciação do DUT (Design Under Test)
    lfsr_top #(
        .DATA_WIDTH(DATA_WIDTH),
        .ADDR_WIDTH(ADDR_WIDTH),
        .PRBS_ORDER(PRBS_ORDER)
    ) dut (
        .i_clk(i_clk),
        .i_rst_n(i_rst_n),
        .i_w_r(i_w_r),
        .i_addr(i_addr),
        .i_data(i_data),
        .o_data(o_data)
    );

    // Geração de Clock (100 MHz)
    always #5 i_clk = ~i_clk;

    // --- Tasks para simular as operações ---
    task write_reg(input [ADDR_WIDTH-1:0] addr, input [DATA_WIDTH-1:0] data);
        @(posedge i_clk);
        i_w_r  <= 1'b1;
        i_addr <= addr;
        i_data <= data;
        @(posedge i_clk);
        i_w_r  <= 1'b0; // Retorna para leitura padrão
    endtask

    task read_reg(input [ADDR_WIDTH-1:0] addr, output [DATA_WIDTH-1:0] data);
        @(posedge i_clk);
        i_w_r  <= 1'b0;
        i_addr <= addr;
        #1; // Pequeno delay para a lógica combinacional estabilizar
        data = o_data;
        @(posedge i_clk); // Espera a borda do clock para o auto-clear de Status atuar
    endtask

    // --- Rotina de Teste ---
    initial begin
        // Inicialização
        i_clk   = 0;
        i_rst_n = 0;
        i_w_r   = 0;
        i_addr  = 0;
        i_data  = 0;

        // Reset
        #20 i_rst_n = 1;
        $display("[TB] Reset liberado.");

        // 1. Escreve Enable no Config (Endereço 1, Bit 0 = 1)
        write_reg(32'd1, 32'd1);
        $display("[TB] Configuracao escrita: Enable = 1.");

        // 2. Loop de Polling (Aguardar Done ou Finish)
        read_val = 0;
        while (read_val[1] == 1'b0) begin // Enquanto Finish for 0
            
            // Lê o Status (Endereço 2)
            read_reg(32'd2, read_val);
            
            if (read_val[0] == 1'b1) begin // Se Done for 1
                $display("[TB] Flag DONE detectada! Status: %b", read_val);
                
                // Lê os dados gerados (Endereço 0). Isso deve causar o Auto-Clear do Done!
                read_reg(32'd0, read_val);
                $display("[TB] Dados Lidos: %h", read_val);
            end
            
            #10; // Evita loop infinito no tempo de simulação
        end

        $display("[TB] Flag FINISH detectada! O ciclo terminou.");
        $display("[TB] Simulacao Concluida com Sucesso.");
        $finish;
    end

endmodule