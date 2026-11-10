module lfsr_prbs7 #(
    parameter DATA_OUT_SIZE = 7
)(
    input  logic                     clk,
    input  logic                     rst_n,    
    output logic                     o_valid,
    output logic [DATA_OUT_SIZE-1:0] state_out 
);

    logic [DATA_OUT_SIZE-1:0] lfsr_ff; //variável Sequencial
    logic [DATA_OUT_SIZE-1:0] lfsr_nx; //Variável Combinacional
    logic                     feedback;

    // Lógica Sequencial 
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            // seed de inicialização do modelo Python
            lfsr_ff  <= 7'b1010101;
            o_valid  <= 1'b0;
        end else begin
            // Deslocamento para a direita: 
            // Insere o feedback no bit 6 e desloca os restantes
            lfsr_ff  <= lfsr_nx;
            o_valid  <= 1'b1;
        end
    end

    //lógica Combinacinal
    always_comb begin 
        if(o_valid) begin
            lfsr_nx = {feedback, lfsr_ff[6:1]};
        end
        else begin
            lfsr_nx = lfsr_ff;
        end
    end

    // Os Taps 7 e 6 físicos correspondem aos bits [0] e [1] 
    assign feedback = ~(lfsr_ff[0] ^ lfsr_ff[1]); // Porta XNOR
    assign state_out = lfsr_ff;

endmodule












`timescale 1ns / 1ps

module lfsr_prbs_tb();

    // Sinais do ambiente de simulação
    logic       clk;
    logic       rst_n;
    logic       o_valid;
    logic [6:0] state_out;

    // Array (Memória RAM no simulador) para armazenar os 127 vetores do Python
    logic [6:0] golden_vectors [0:126];
    
    integer erros = 0;
    integer i;

    // Instanciação do seu gerador (UUT - Unit Under Test)
    lfsr_prbs7 uut (
        .clk      (clk      ),
        .rst_n    (rst_n    ),
        .o_valid  (o_valid  ),
        .state_out(state_out)
    );

    // Geração do Sinal de Clock (Exemplo: 100 MHz)
    always #5 clk = ~clk;

    initial begin
        // 1. CARREGAR O GOLDEN MODEL
        // O Vivado vai procurar este .txt na pasta raiz da simulação
        $readmemb("golden_vectors_prbs7.txt", golden_vectors);

        // 2. INICIALIZAÇÃO
        clk = 0;
        rst_n = 0; // Ativa o reset para carregar a semente

        // Aguarda alguns nanosegundos e libera o reset
        #15;
        rst_n = 1;

        // Aguarda a primeira borda de subida para o registrador estabilizar
        @(posedge o_valid);

        // 3. CO-SIMULAÇÃO (Comparando RTL contra Python ciclo a ciclo)
        $display("Iniciando Verificacao do PRBS-7...");
        
        for (i = 0; i < 127; i = i + 1) begin
            // Amostra o estado do hardware 1ns após a borda de subida
            #1;

            // Asserção: RTL == Golden Vector?
            if (state_out !== golden_vectors[i]) begin
                $display("ERRO Ciclo %03d: RTL = %b | Python = %b", i, state_out, golden_vectors[i]);
                erros = erros + 1;
            end else begin
                $display("Ciclo %03d OK: RTL = %b", i, state_out);
            end

            // Aguarda a próxima borda de subida do relógio
            @(posedge clk);
        end

        // 4. VEREDITO FINAL
        $display("\n==================================================");
        if (erros == 0) begin
            $display(" SUCESSO! O RTL esta compativel com o modelo Python.");

        end else begin
            $display(" FALHA! Foram encontrados %0d erros de sincronismo.", erros);
        end
        $display("==================================================\n");

        $finish(); // Para a simulação
    end

endmodule







module lfsr_prbs #(
    parameter int DATA_OUT_SIZE = 7,
    // A seed ajusta o seu tamanho e valor automaticamente de acordo com o PRBS escolhido
    parameter logic [DATA_OUT_SIZE-1:0] SEED = (DATA_OUT_SIZE == 7)  ? 7'b1010101 : 
                                               (DATA_OUT_SIZE == 15) ? 15'h5555 :
                                               (DATA_OUT_SIZE == 23) ? 23'h555555 :
                                               (DATA_OUT_SIZE == 31) ? 31'h55555555 : '0
)(
    input  logic                     clk,
    input  logic                     rst_n,    
    output logic                     o_valid,
    output logic [DATA_OUT_SIZE-1:0] state_out 
);

    logic [DATA_OUT_SIZE-1:0] lfsr_ff; // Variável Sequencial
    logic [DATA_OUT_SIZE-1:0] lfsr_nx; // Variável Combinacional
    logic                     feedback;

    // Lógica Sequencial 
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            // Inicialização com a seed paramétrica
            lfsr_ff  <= SEED;
            o_valid  <= 1'b0;
        end else begin
            // Deslocamento para a direita
            lfsr_ff  <= lfsr_nx;
            o_valid  <= 1'b1;
        end
    end

    // Lógica Combinacional
    always_comb begin 
        if(o_valid) begin
            // A concatenação agora suporta qualquer tamanho de barramento.
            // O feedback sempre entra no MSB (DATA_OUT_SIZE-1).
            lfsr_nx = {feedback, lfsr_ff[DATA_OUT_SIZE-1:1]};
        end
        else begin
            lfsr_nx = lfsr_ff;
        end
    end

    // Geração Estrutural: O Vivado avaliará este bloco durante a síntese 
    // e construirá a porta XNOR apenas nos fios correspondentes.
    generate
        if (DATA_OUT_SIZE == 7) begin
            // PRBS-7 (Taps 7 e 6) -> Índices físicos: [0] e [1]
            assign feedback = ~(lfsr_ff[0] ^ lfsr_ff[1]);
        end 
        else if (DATA_OUT_SIZE == 15) begin
            // PRBS-15 (Taps 15 e 14) -> Índices físicos: [0] e [1]
            assign feedback = ~(lfsr_ff[0] ^ lfsr_ff[1]);
        end 
        else if (DATA_OUT_SIZE == 23) begin
            // PRBS-23 (Taps 23 e 18) -> Índices físicos: [0] e [5][cite: 17]
            assign feedback = ~(lfsr_ff[0] ^ lfsr_ff[5]);
        end 
        else if (DATA_OUT_SIZE == 31) begin
            // PRBS-31 (Taps 31 e 28) -> Índices físicos: [0] e [3][cite: 17]
            assign feedback = ~(lfsr_ff[0] ^ lfsr_ff[3]);
        end 
        else begin
            // Proteção de fallback caso seja instanciado um tamanho não mapeado
            assign feedback = ~(lfsr_ff[0] ^ lfsr_ff[1]);
        end
    endgenerate

    // Saída de estado contínua
    assign state_out = lfsr_ff;

endmodule