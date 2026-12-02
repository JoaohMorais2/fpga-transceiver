`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// Testbench Auto-Verificável para o Modulador Paralelo (QuestaSim)
// Valida: 4-PAM (N_SYM=1), 4-QAM (N_SYM=4), 16-QAM (N_SYM=8) e 64-QAM (N_SYM=8)
// ----------------------------------------------------------------------

module modulator_tb;

    localparam int  SYM_WIDTH  = 16;
    localparam time CLK_PERIOD = 8ns; // 125 MHz (mesmo clock da VCU118)

    localparam int N_PAM4  = 1;
    localparam int N_QAM4  = 4;
    localparam int N_QAM16 = 8; // 8 * 4 bits = 32 bits/ciclo
    localparam int N_QAM64 = 8; // 8 * 6 bits = 48 bits/ciclo

    logic clk;
    logic rst_n;
    int   total_errors = 0;

    // Geração de Clock
    initial clk = 1'b0;
    always #(CLK_PERIOD/2) clk = ~clk;

    // ==================================================================
    // Sinais dos 4 DUTs
    // ==================================================================
    // DUT 1: 4-PAM (N_SYM = 1)
    logic                        pam4_i_valid, pam4_o_valid;
    logic [N_PAM4*2-1:0]         pam4_i_bits;
    logic signed [SYM_WIDTH-1:0] pam4_o_i [0:N_PAM4-1];
    logic signed [SYM_WIDTH-1:0] pam4_o_q [0:N_PAM4-1];

    // DUT 2: 4-QAM / QPSK (N_SYM = 4)
    logic                        qam4_i_valid, qam4_o_valid;
    logic [N_QAM4*2-1:0]         qam4_i_bits;
    logic signed [SYM_WIDTH-1:0] qam4_o_i [0:N_QAM4-1];
    logic signed [SYM_WIDTH-1:0] qam4_o_q [0:N_QAM4-1];

    // DUT 3: 16-QAM (N_SYM = 8 -> 32 bits)
    logic                        qam16_i_valid, qam16_o_valid;
    logic [N_QAM16*4-1:0]        qam16_i_bits;
    logic signed [SYM_WIDTH-1:0] qam16_o_i [0:N_QAM16-1];
    logic signed [SYM_WIDTH-1:0] qam16_o_q [0:N_QAM16-1];

    // DUT 4: 64-QAM (N_SYM = 8 -> 48 bits)
    logic                        qam64_i_valid, qam64_o_valid;
    logic [N_QAM64*6-1:0]        qam64_i_bits;
    logic signed [SYM_WIDTH-1:0] qam64_o_i [0:N_QAM64-1];
    logic signed [SYM_WIDTH-1:0] qam64_o_q [0:N_QAM64-1];

    // ==================================================================
    // Instanciação dos DUTs
    // ==================================================================
    modulator #(.MOD_TYPE("pam"), .M(4), .N_SYM(N_PAM4), .SYM_WIDTH(SYM_WIDTH)) dut_pam4 (
        .i_clk   (clk),
        .i_rst_n (rst_n),
        .i_valid (pam4_i_valid),
        .i_bits  (pam4_i_bits),
        .o_valid (pam4_o_valid),
        .o_sym_i (pam4_o_i),
        .o_sym_q (pam4_o_q)
    );

    modulator #(.MOD_TYPE("qam"), .M(4), .N_SYM(N_QAM4), .SYM_WIDTH(SYM_WIDTH)) dut_qam4 (
        .i_clk   (clk),
        .i_rst_n (rst_n),
        .i_valid (qam4_i_valid),
        .i_bits  (qam4_i_bits),
        .o_valid (qam4_o_valid),
        .o_sym_i (qam4_o_i),
        .o_sym_q (qam4_o_q)
    );

    modulator #(.MOD_TYPE("qam"), .M(16), .N_SYM(N_QAM16), .SYM_WIDTH(SYM_WIDTH)) dut_qam16 (
        .i_clk   (clk),
        .i_rst_n (rst_n),
        .i_valid (qam16_i_valid),
        .i_bits  (qam16_i_bits),
        .o_valid (qam16_o_valid),
        .o_sym_i (qam16_o_i),
        .o_sym_q (qam16_o_q)
    );

    modulator #(.MOD_TYPE("qam"), .M(64), .N_SYM(N_QAM64), .SYM_WIDTH(SYM_WIDTH)) dut_qam64 (
        .i_clk   (clk),
        .i_rst_n (rst_n),
        .i_valid (qam64_i_valid),
        .i_bits  (qam64_i_bits),
        .o_valid (qam64_o_valid),
        .o_sym_i (qam64_o_i),
        .o_sym_q (qam64_o_q)
    );

    // ==================================================================
    // Modelo de Referência (Golden Model)
    // ==================================================================
    function automatic int ref_pam_level(input int gray_val, input int k_bits);
        int bin_val;
        int L;
        L = 1 << k_bits;
        bin_val = 0;
        bin_val[k_bits-1] = gray_val[k_bits-1];
        for (int i = k_bits - 2; i >= 0; i--)
            bin_val[i] = bin_val[i+1] ^ gray_val[i];
        return (2 * bin_val) - (L - 1);
    endfunction

    // Auditoria de Propriedade Gray: vizinhos a distância 2 devem diferir em exatamente 1 bit
    task automatic check_gray_property(
        input string name,
        input int    M_order,
        input int    captured_i [],
        input int    captured_q []
    );
        int di, dq, hamming;
        int pairs_checked = 0;
        for (int a = 0; a < M_order; a++) begin
            for (int b = a + 1; b < M_order; b++) begin
                di = (captured_i[a] > captured_i[b]) ? (captured_i[a] - captured_i[b]) : (captured_i[b] - captured_i[a]);
                dq = (captured_q[a] > captured_q[b]) ? (captured_q[a] - captured_q[b]) : (captured_q[b] - captured_q[a]);
                if ((di == 2 && dq == 0) || (di == 0 && dq == 2)) begin
                    pairs_checked++;
                    hamming = $countones(a ^ b);
                    if (hamming != 1) begin
                        $error("[%s] FALHA GRAY: Simbolos (%0d,%0d) [bits %0b] e (%0d,%0d) [bits %0b] diferem em %0d bits!",
                               name, captured_i[a], captured_q[a], a, captured_i[b], captured_q[b], b, hamming);
                        total_errors++;
                    end
                end
            end
        end
        $display("[%s] Auditoria Gray concluida (%0d pares adjacentes verificados).", name, pairs_checked);
    endtask

    // ==================================================================
    // Rotina Principal de Testes
    // ==================================================================
    initial begin
        int cap_i_pam4[4],   cap_q_pam4[4];
        int cap_i_qam4[4],   cap_q_qam4[4];
        int cap_i_qam16[16], cap_q_qam16[16];
        int cap_i_qam64[64], cap_q_qam64[64];
        int exp_i, exp_q;
        logic signed [SYM_WIDTH-1:0] prev_i [0:N_QAM16-1];
        logic signed [SYM_WIDTH-1:0] prev_q [0:N_QAM16-1];

        // Inicialização
        rst_n         = 1'b0;
        pam4_i_valid  = 1'b0; pam4_i_bits  = '0;
        qam4_i_valid  = 1'b0; qam4_i_bits  = '0;
        qam16_i_valid = 1'b0; qam16_i_bits = '0;
        qam64_i_valid = 1'b0; qam64_i_bits = '0;

        $display("\n=======================================================");
        $display("  INICIANDO SIMULACAO: MODULADOR PAM / QAM PARALELO    ");
        $display("=======================================================");

        // --- TESTE 1: RESET ---
        repeat (3) @(posedge clk);
        #1;
        if (pam4_o_valid || qam4_o_valid || qam16_o_valid || qam64_o_valid) begin
            $error("[RESET] Sinais o_valid nao zerados no reset!");
            total_errors++;
        end
        for (int s = 0; s < N_QAM16; s++) begin
            if (qam16_o_i[s] !== 0 || qam16_o_q[s] !== 0 ||
                qam64_o_i[s] !== 0 || qam64_o_q[s] !== 0) begin
                $error("[RESET] Canal %0d nao zerado no reset!", s);
                total_errors++;
            end
        end
        if (total_errors == 0)
            $display("[RESET] OK - Todas as saidas paralelas zeradas.");

        @(negedge clk);
        rst_n = 1'b1;
        @(posedge clk);

        // --- TESTE 2: VARREDURA EXAUSTIVA 4-PAM (N_SYM = 1) ---
        $display("\n--- Teste 4-PAM (N_SYM=1, Varredura 0..3) ---");
        for (int b = 0; b < 4; b++) begin
            @(negedge clk);
            pam4_i_valid = 1'b1;
            pam4_i_bits  = b[1:0];

            @(posedge clk); #1;
            exp_i = ref_pam_level(b, 2);
            exp_q = 0;
            cap_i_pam4[b] = pam4_o_i[0];
            cap_q_pam4[b] = pam4_o_q[0];

            if (!pam4_o_valid || pam4_o_i[0] !== exp_i || pam4_o_q[0] !== exp_q) begin
                $error("[4-PAM] Bits=%02b | Esperado=(%0d, %0d) | Obtido=(%0d, %0d)",
                       b[1:0], exp_i, exp_q, pam4_o_i[0], pam4_o_q[0]);
                total_errors++;
            end
        end
        @(negedge clk); pam4_i_valid = 1'b0;
        check_gray_property("4-PAM", 4, cap_i_pam4, cap_q_pam4);

        // --- TESTE 3: VARREDURA EXAUSTIVA 4-QAM (N_SYM = 4) ---
        $display("\n--- Teste 4-QAM / QPSK (N_SYM=4, Varredura 0..3 em todos os canais) ---");
        for (int b = 0; b < 4; b++) begin
            @(negedge clk);
            qam4_i_valid = 1'b1;
            for (int s = 0; s < N_QAM4; s++)
                qam4_i_bits[s*2 +: 2] = b[1:0];

            @(posedge clk); #1;
            exp_i = ref_pam_level(b[1], 1);
            exp_q = ref_pam_level(b[0], 1);
            cap_i_qam4[b] = qam4_o_i[0];
            cap_q_qam4[b] = qam4_o_q[0];

            for (int s = 0; s < N_QAM4; s++) begin
                if (!qam4_o_valid || qam4_o_i[s] !== exp_i || qam4_o_q[s] !== exp_q) begin
                    $error("[4-QAM][Canal %0d] Bits=%02b | Esperado=(%0d, %0d) | Obtido=(%0d, %0d)",
                           s, b[1:0], exp_i, exp_q, qam4_o_i[s], qam4_o_q[s]);
                    total_errors++;
                end
            end
        end
        @(negedge clk); qam4_i_valid = 1'b0;
        check_gray_property("4-QAM", 4, cap_i_qam4, cap_q_qam4);

        // --- TESTE 4: VARREDURA EXAUSTIVA 16-QAM (N_SYM = 8, 32 bits/ciclo) ---
        $display("\n--- Teste 16-QAM (N_SYM=8, 32 bits/ciclo, Varredura 0..15) ---");
        for (int b = 0; b < 16; b++) begin
            @(negedge clk);
            qam16_i_valid = 1'b1;
            for (int s = 0; s < N_QAM16; s++)
                qam16_i_bits[s*4 +: 4] = b[3:0];

            @(posedge clk); #1;
            exp_i = ref_pam_level(b[3:2], 2);
            exp_q = ref_pam_level(b[1:0], 2);
            cap_i_qam16[b] = qam16_o_i[0];
            cap_q_qam16[b] = qam16_o_q[0];

            for (int s = 0; s < N_QAM16; s++) begin
                if (!qam16_o_valid || qam16_o_i[s] !== exp_i || qam16_o_q[s] !== exp_q) begin
                    $error("[16-QAM][Canal %0d] Bits=%04b | Esperado=(%0d, %0d) | Obtido=(%0d, %0d)",
                           s, b[3:0], exp_i, exp_q, qam16_o_i[s], qam16_o_q[s]);
                    total_errors++;
                end
            end
        end
        check_gray_property("16-QAM", 16, cap_i_qam16, cap_q_qam16);

        // --- TESTE 5: VARREDURA EXAUSTIVA 64-QAM (N_SYM = 8, 48 bits/ciclo) ---
        $display("\n--- Teste 64-QAM (N_SYM=8, 48 bits/ciclo, Varredura 0..63) ---");
        for (int b = 0; b < 64; b++) begin
            @(negedge clk);
            qam64_i_valid = 1'b1;
            for (int s = 0; s < N_QAM64; s++)
                qam64_i_bits[s*6 +: 6] = b[5:0];

            @(posedge clk); #1;
            exp_i = ref_pam_level(b[5:3], 3);
            exp_q = ref_pam_level(b[2:0], 3);
            cap_i_qam64[b] = qam64_o_i[0];
            cap_q_qam64[b] = qam64_o_q[0];

            for (int s = 0; s < N_QAM64; s++) begin
                if (!qam64_o_valid || qam64_o_i[s] !== exp_i || qam64_o_q[s] !== exp_q) begin
                    $error("[64-QAM][Canal %0d] Bits=%06b | Esperado=(%0d, %0d) | Obtido=(%0d, %0d)",
                           s, b[5:0], exp_i, exp_q, qam64_o_i[s], qam64_o_q[s]);
                    total_errors++;
                end
            end
        end
        @(negedge clk); qam64_i_valid = 1'b0;
        check_gray_property("64-QAM", 64, cap_i_qam64, cap_q_qam64);

        // --- TESTE 6: BOLHAS DE VALID (i_valid = 0) ---
        $display("\n--- Teste de Bolhas (i_valid = 0) ---");
        for (int s = 0; s < N_QAM16; s++) begin
            prev_i[s] = qam16_o_i[s];
            prev_q[s] = qam16_o_q[s];
        end
        @(negedge clk);
        qam16_i_valid = 1'b0;
        qam16_i_bits  = '0; // Muda entrada com valid=0

        @(posedge clk); #1;
        if (qam16_o_valid !== 1'b0) begin
            $error("[BOLHA] o_valid deveria ser 0!");
            total_errors++;
        end
        for (int s = 0; s < N_QAM16; s++) begin
            if (qam16_o_i[s] !== prev_i[s] || qam16_o_q[s] !== prev_q[s]) begin
                $error("[BOLHA][Canal %0d] Simbolo alterado durante valid=0!", s);
                total_errors++;
            end
        end
        $display("[BOLHA] OK - o_valid caiu e todos os %0d canais mantiveram o simbolo.", N_QAM16);

        // --- TESTE 7: STREAM PARALELO INDEPENDENTE (Símbolos distintos por canal) ---
        $display("\n--- Teste de Stream Paralelo Independente (20 ciclos) ---");
        for (int k = 0; k < 20; k++) begin
            logic [N_QAM16*4-1:0] rand_word_16;
            logic [N_QAM64*6-1:0] rand_word_64;

            rand_word_16 = $urandom();
            rand_word_64 = {$urandom(), $urandom()};

            @(negedge clk);
            qam16_i_valid = 1'b1;
            qam16_i_bits  = rand_word_16;
            qam64_i_valid = 1'b1;
            qam64_i_bits  = rand_word_64;

            @(posedge clk); #1;
            // Verifica cada um dos 8 canais do 16-QAM independentemente
            for (int s = 0; s < N_QAM16; s++) begin
                logic [3:0] ch_bits;
                ch_bits = rand_word_16[s*4 +: 4];
                if (qam16_o_i[s] !== ref_pam_level(ch_bits[3:2], 2) ||
                    qam16_o_q[s] !== ref_pam_level(ch_bits[1:0], 2)) begin
                    $error("[STREAM 16-QAM][Ciclo %0d][Canal %0d] Mismatch para bits %04b", k, s, ch_bits);
                    total_errors++;
                end
            end

            // Verifica cada um dos 8 canais do 64-QAM independentemente
            for (int s = 0; s < N_QAM64; s++) begin
                logic [5:0] ch_bits;
                ch_bits = rand_word_64[s*6 +: 6];
                if (qam64_o_i[s] !== ref_pam_level(ch_bits[5:3], 3) ||
                    qam64_o_q[s] !== ref_pam_level(ch_bits[2:0], 3)) begin
                    $error("[STREAM 64-QAM][Ciclo %0d][Canal %0d] Mismatch para bits %06b", k, s, ch_bits);
                    total_errors++;
                end
            end
        end

        @(negedge clk);
        qam16_i_valid = 1'b0;
        qam64_i_valid = 1'b0;
        repeat (3) @(posedge clk);

        // --- RELATÓRIO FINAL ---
        $display("\n=======================================================");
        if (total_errors == 0) begin
            $display("  RESULTADO FINAL: PASSOU (0 ERROS ENCONTRADOS)        ");
        end else begin
            $display("  RESULTADO FINAL: FALHOU (%0d ERROS ENCONTRADOS)      ", total_errors);
        end
        $display("=======================================================\n");
        $stop;
    end

endmodule