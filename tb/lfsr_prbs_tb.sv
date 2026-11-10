`timescale 1ns / 1ps
module lfsr_prbs_tb();
    parameter int TEST_ORDER = 58;
    parameter int NUM_CYCLES = 200;

    logic clk;
    logic rst_n;
    logic o_valid;
    logic [TEST_ORDER-1:0] state_out;

    logic [TEST_ORDER-1:0] golden_vectors [0:NUM_CYCLES-1];
    integer erros = 0;
    integer i;

    lfsr_prbs #(.DATA_OUT_SIZE(TEST_ORDER)) uut (
        .clk(clk), .rst_n(rst_n), .o_valid(o_valid), .state_out(state_out)
    );

    always #5 clk = ~clk;

    initial begin
        // Lê o arquivo gerado na raiz
        $readmemb("golden_prbs.txt", golden_vectors);
        clk = 0; rst_n = 0; #15; rst_n = 1;
        
        @(posedge o_valid);
        for (i = 0; i < NUM_CYCLES; i++) begin
            #1; // Amostra
            if (state_out !== golden_vectors[i]) begin
                erros++;
            end
            @(posedge clk);
        end

        if (erros == 0) $display("=== VEREDICTO: SUCESSO_PRBS ===");
        else $display("=== VEREDICTO: FALHA_PRBS ===");
        
        $finish;
    end
endmodule
