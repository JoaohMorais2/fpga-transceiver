`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// Testbench: lfsr_wb_top (Interface Wishbone Completa)
// Adaptado da infraestrutura madura de testes VIRTUS-UFCG
// ----------------------------------------------------------------------

typedef enum {
    RETURN_ACK,
    RETURN_ERR
} ret_t;

module lfsr_wb_top_tb();

    // ----------------------------------------------------
    // Parâmetros e Constantes (Adaptados para o LFSR)
    // ----------------------------------------------------
    localparam PERIOD             = 10.0; // 100 MHz (Clock padrão)
    localparam integer PRBS_ORDER = 7;
    localparam integer REGISTER_NUM = 3;  // ADDR 0 (Data), 1 (Config), 2 (Status)
    localparam integer DATA_WIDTH   = 32;
    localparam integer GRANULE      = 8;
    localparam integer ADDR_WIDTH   = 32;
    localparam integer SEL_WIDTH    = DATA_WIDTH / GRANULE;

    // ----------------------------------------------------
    // Variáveis
    // ----------------------------------------------------
    logic clk_i;
    logic rst_i;
    logic done = 0;
    logic finish_flag = 0;
    
    // Interface Wishbone
    logic [ADDR_WIDTH-1:0]     adr_i;
    logic [DATA_WIDTH-1:0]     dat_i;
    logic [DATA_WIDTH-1:0]     dat_o;
    logic [SEL_WIDTH-1:0]      sel_i;
    logic                      we_i;
    logic                      stb_i;
    logic                      ack_o;
    logic                      err_o;
    logic                      cyc_i;

    // Variáveis auxiliares para leitura
    logic [ADDR_WIDTH-1:0] addr;
    logic [DATA_WIDTH-1:0] rc_data;  // Dado lido do barramento

    // ----------------------------------------------------
    // Geração do Clock
    // ----------------------------------------------------
    always #(PERIOD/2) clk_i = !clk_i;

    // ----------------------------------------------------
    // Instanciação do DUT (O SoC Wrapper do LFSR)
    // ----------------------------------------------------
    lfsr_wb_top #(
        .PRBS_ORDER  (PRBS_ORDER  ),
        .ADDR_WIDTH  (ADDR_WIDTH  ),
        .DATA_WIDTH  (DATA_WIDTH  ),
        .GRANULE     (GRANULE     ),
        .REGISTER_NUM(REGISTER_NUM),
        .SEL_WIDTH   (SEL_WIDTH   )
    ) dut (
        .i_clk(clk_i),
        .rst_i(rst_i),
        .adr_i(adr_i),
        .dat_i(dat_i),
        .dat_o(dat_o),
        .sel_i(sel_i),
        .we_i(we_i),
        .stb_i(stb_i),
        .cyc_i(cyc_i),
        .ack_o(ack_o),
        .err_o(err_o)
    );

    // ----------------------------------------------------
    // Tarefas Wishbone (Transplantadas do adder_wb_top_tb)
    // ----------------------------------------------------
    task wb_reset;
        cyc_i = 0;
        stb_i = 0;
        we_i = 0;
        adr_i = 0;
        dat_i = 0;
    endtask

    task wb_single_write(
        input  logic [ADDR_WIDTH-1:0] addr,
        input  logic [SEL_WIDTH-1:0]  selection,
        input  logic [DATA_WIDTH-1:0] data
    );
        @(posedge clk_i);
        $display(".. %03g: WB WRITE (adr: 0x%x, data: 0x%x)", $time, addr, data);
        
        adr_i = addr;
        dat_i = data;
        sel_i = selection;
        we_i  = 1'h1;
        cyc_i = 1'h1;
        stb_i = 1'h1;

        // Aguarda a resposta (handshake) do escravo
        while (ack_o != 1'h1 && err_o != 1'h1) begin
            @(posedge clk_i);
        end

        if (err_o == 1'h1) begin
            $display(".. %03g: WRITE ERROR", $time);
        end else begin
            $display(".. %03g: WRITE ACK", $time);
        end

        stb_i = 1'h0;
        cyc_i = 1'h0;
        we_i  = 1'h0;
        @(posedge clk_i);
    endtask

    task wb_single_read(
        input  logic [ADDR_WIDTH-1:0] addr,
        input  logic [SEL_WIDTH-1:0]  selection,
        output logic [DATA_WIDTH-1:0] data
    );
        @(posedge clk_i);
        $display(".. %03g: WB READ (adr: 0x%x)", $time, addr);
        
        adr_i = addr;
        sel_i = selection;
        we_i  = 1'h0;
        cyc_i = 1'h1;
        stb_i = 1'h1;

        while (ack_o != 1'h1 && err_o != 1'h1) begin
            //$display(".. %03g: Waiting for ACK or ERR...", $time);
            @(posedge clk_i);
            #1; // Ajuste fino para não ler no meio da borda
        end

        if (err_o == 1'h1) begin
            $display(".. %03g: Got ERR", $time);
            data = '0; // Limpa em caso de erro
        end else if (ack_o == 1'h1) begin
            $display(".. %03g: Got ACK", $time);
            data = dat_o;
            $display(".. %03g: Received data: 0x%x", $time, data);
        end

        stb_i = 1'h0;
        cyc_i = 1'h0;
        @(posedge clk_i);
    endtask

    // ----------------------------------------------------
    // Main (Rotina de Integração LFSR)
    // ----------------------------------------------------
    initial begin
        $display("---------------------------------------------------------");
        $display("[CPU] Starting lfsr_wb_top testbench (VIRTUS Protocol)...");
        $display("---------------------------------------------------------");
        
        clk_i = 1'b0;
        wb_reset();
        
        // Sequência de Reset (Lembrando que o rst_i do wb_slave é ativo em baixo)
        rst_i = 1'b0;
        repeat(5) @(posedge clk_i);
        rst_i = 1'b1;
        repeat(5) @(posedge clk_i);
        
        // 1. Ativar computação (Escrever 1 no ADDR 1 = CONFIG)
        $display("[CPU] Enabling computation (START LFSR)...");
        addr = 32'd1;
        wb_single_write(addr, {SEL_WIDTH{1'b1}}, 32'd1);
        
        // 2. Polling até a flag Finish subir (Simulando o while do C)
        $display("[CPU] Starting polling status loop...");
        finish_flag = 0;
        
        while (finish_flag == 0) begin
            addr = 32'd2; // Endereço de STATUS
            
            // Pausa entre as leituras (similar ao código do adder)
            repeat(15) @(posedge clk_i);
            
            wb_single_read(addr, {SEL_WIDTH{1'b1}}, rc_data);
            
            // Verifica o Bit 0 (Done)
            if (rc_data[0] == 1'b1) begin
                $display("---------------------------------------------------------");
                $display("[CPU] Lote Pronto! (Status lido: 0x%08x)", rc_data);
                
                // Lê o resgistrador de DATA (ADDR 0)
                addr = 32'd0;
                wb_single_read(addr, {SEL_WIDTH{1'b1}}, rc_data);
                
                $display("[CPU] -> Dado PRBS resgatado: 0x%08x", rc_data);
                $display("---------------------------------------------------------");
            end
            
            // Verifica o Bit 1 (Finish)
            if (rc_data[1] == 1'b1) begin
                finish_flag = 1;
                $display("[CPU] Hardware acusou Finish (Fim do polinomio).");
            end
        end

        // 3. Teste de segurança de acesso à memória
        $display("[CPU] Verificando protecao do barramento (Endereço invalido 5)...");
        addr = 32'd5;
        wb_single_read(addr, {SEL_WIDTH{1'b1}}, rc_data);
        
        $display("---------------------------------------------------------");
        $display("[CPU] Testbench concluido com sucesso!");
        $display("---------------------------------------------------------");
        $finish;
    end

endmodule