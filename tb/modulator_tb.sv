`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// Testbench Auto-Verificável para o Modulador (QuestaSim)
// Valida: 4-PAM, 4-QAM (QPSK) e 16-QAM
// ----------------------------------------------------------------------

module modulator_tb;

    localparam int  SYM_WIDTH  = 16;
    localparam time CLK_PERIOD = 8ns; // 125 MHz (mesmo clock da VCU118)

    logic clk;
    logic rst_n;
    int   total_errors = 0;

    // Geração de Clock
    initial clk = 1'b0;
    always #(CLK_PERIOD/2) clk = ~clk;

    // ==================================================================
    // Sinais dos 3 DUTs
    // ==================================================================
    // DUT 1: 4-PAM
    logic                        pam4_i_valid, pam4_o_valid;
    logic [1:0]                  pam4_i_bits;
    logic signed [SYM_WIDTH-1:0] pam4_o_i, pam4_o_q;

    // DUT 2: 4-QAM (QPSK)
    logic                        qam4_i_valid, qam4_o_valid;
    logic [1:0]                  qam4_i_bits;
    logic signed [SYM_WIDTH-1:0] qam4_o_i, qam4_o_q;

    // DUT 3: 16-QAM
    logic                        qam16_i_valid, qam16_o_valid;
    logic [3:0]                  qam16_i_bits;
    logic signed [SYM_WIDTH-1:0] qam16_o_i, qam16_o_q;

    // ==================================================================
    // Instanciação dos DUTs
    // ==================================================================
    modulator #(.MOD_TYPE("pam"), .M(4), .SYM_WIDTH(SYM_WIDTH)) dut_pam4 (
        .i_clk   (clk),
        .i_rst_n (rst_n),
        .i_valid (pam4_i_valid),
        .i_bits  (pam4_i_bits),
        .o_valid (pam4_o_valid),
        .o_sym_i (pam4_o_i),
        .o_sym_q (pam4_o_q)
    );

    modulator #(.MOD_TYPE("qam"), .M(4), .SYM_WIDTH(SYM_WIDTH)) dut_qam4 (
        .i_clk   (clk),
        .i_rst_n (rst_n),
        .i_valid (qam4_i_valid),
        .i_bits  (qam4_i_bits),
        .o_valid (qam4_o_valid),
        .o_sym_i (qam4_o_i),
        .o_sym_q (qam4_o_q)
    );

    modulator #(.MOD_TYPE("qam"), .M(16), .SYM_WIDTH(SYM_WIDTH)) dut_qam16 (
        .i_clk   (clk),
        .i_rst_n (rst_n),
        .i_valid (qam16_i_valid),
        .i_bits  (qam16_i_bits),
        .o_valid (qam16_o_valid),
        .o_sym_i (qam16_o_i),
        .o_sym_q (qam16_o_q)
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
                // Vizinhos mais próximos (distância 2 em I ou Q)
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
        int cap_i_pam4[4],  cap_q_pam4[4];
        int cap_i_qam4[4],  cap_q_qam4[4];
        int cap_i_qam16[16], cap_q_qam16[16];
        int exp_i, exp_q;
        logic signed [SYM_WIDTH-1:0] prev_i, prev_q;

        // Inicialização
        rst_n         = 1'b0;
        pam4_i_valid  = 1'b0; pam4_i_bits  = '0;
        qam4_i_valid  = 1'b0; qam4_i_bits  = '0;
        qam16_i_valid = 1'b0; qam16_i_bits = '0;

        $display("\n====================================================");
        $display("  INICIANDO SIMULACAO: MODULADOR PAM / QAM (LUT)    ");
        $display("====================================================");

        // --- TESTE 1: RESET ---
        repeat (3) @(posedge clk);
        #1;
        if (pam4_o_valid || qam4_o_valid || qam16_o_valid ||
            pam4_o_i !== 0 || qam4_o_i !== 0 || qam16_o_i !== 0 ||
            pam4_o_q !== 0 || qam4_o_q !== 0 || qam16_o_q !== 0) begin
            $error("[RESET] Saidas nao foram zeradas corretamente durante o reset!");
            total_errors++;
        end else begin
            $display("[RESET] OK - Todas as saidas zeradas.");
        end

        @(negedge clk);
        rst_n = 1'b1;
        @(posedge clk);

        // --- TESTE 2: VARREDURA EXAUSTIVA 4-PAM ---
        $display("\n--- Teste 4-PAM (Varredura 0..3) ---");
        for (int b = 0; b < 4; b++) begin
            @(negedge clk);
            pam4_i_valid = 1'b1;
            pam4_i_bits  = b[1:0];

            @(posedge clk); #1;
            exp_i = ref_pam_level(b, 2);
            exp_q = 0;
            cap_i_pam4[b] = pam4_o_i;
            cap_q_pam4[b] = pam4_o_q;

            if (!pam4_o_valid || pam4_o_i !== exp_i || pam4_o_q !== exp_q) begin
                $error("[4-PAM] Bits=%02b | Esperado=(%0d, %0d) | Obtido=(%0d, %0d) valid=%0b",
                       b[1:0], exp_i, exp_q, pam4_o_i, pam4_o_q, pam4_o_valid);
                total_errors++;
            end else begin
                $display("[4-PAM]  Bits=%02b -> I=%3d, Q=%3d [OK]", b[1:0], pam4_o_i, pam4_o_q);
            end
        end
        @(negedge clk); pam4_i_valid = 1'b0;
        check_gray_property("4-PAM", 4, cap_i_pam4, cap_q_pam4);

        // --- TESTE 3: VARREDURA EXAUSTIVA 4-QAM (QPSK) ---
        $display("\n--- Teste 4-QAM / QPSK (Varredura 0..3) ---");
        for (int b = 0; b < 4; b++) begin
            @(negedge clk);
            qam4_i_valid = 1'b1;
            qam4_i_bits  = b[1:0];

            @(posedge clk); #1;
            exp_i = ref_pam_level(b[1], 1);
            exp_q = ref_pam_level(b[0], 1);
            cap_i_qam4[b] = qam4_o_i;
            cap_q_qam4[b] = qam4_o_q;

            if (!qam4_o_valid || qam4_o_i !== exp_i || qam4_o_q !== exp_q) begin
                $error("[4-QAM] Bits=%02b | Esperado=(%0d, %0d) | Obtido=(%0d, %0d) valid=%0b",
                       b[1:0], exp_i, exp_q, qam4_o_i, qam4_o_q, qam4_o_valid);
                total_errors++;
            end else begin
                $display("[4-QAM]  Bits=%02b -> I=%3d, Q=%3d [OK]", b[1:0], qam4_o_i, qam4_o_q);
            end
        end
        @(negedge clk); qam4_i_valid = 1'b0;
        check_gray_property("4-QAM", 4, cap_i_qam4, cap_q_qam4);

        // --- TESTE 4: VARREDURA EXAUSTIVA 16-QAM ---
        $display("\n--- Teste 16-QAM (Varredura 0..15) ---");
        for (int b = 0; b < 16; b++) begin
            @(negedge clk);
            qam16_i_valid = 1'b1;
            qam16_i_bits  = b[3:0];

            @(posedge clk); #1;
            exp_i = ref_pam_level(b[3:2], 2);
            exp_q = ref_pam_level(b[1:0], 2);
            cap_i_qam16[b] = qam16_o_i;
            cap_q_qam16[b] = qam16_o_q;

            if (!qam16_o_valid || qam16_o_i !== exp_i || qam16_o_q !== exp_q) begin
                $error("[16-QAM] Bits=%04b | Esperado=(%0d, %0d) | Obtido=(%0d, %0d) valid=%0b",
                       b[3:0], exp_i, exp_q, qam16_o_i, qam16_o_q, qam16_o_valid);
                total_errors++;
            end else begin
                $display("[16-QAM] Bits=%04b -> I=%3d, Q=%3d [OK]", b[3:0], qam16_o_i, qam16_o_q);
            end
        end
        check_gray_property("16-QAM", 16, cap_i_qam16, cap_q_qam16);

        // --- TESTE 5: BOLHAS DE VALID (i_valid = 0) ---
        $display("\n--- Teste de Bolhas (i_valid = 0) ---");
        prev_i = qam16_o_i;
        prev_q = qam16_o_q;
        @(negedge clk);
        qam16_i_valid = 1'b0;
        qam16_i_bits  = 4'b0000; // Muda entrada com valid=0

        @(posedge clk); #1;
        if (qam16_o_valid !== 1'b0 || qam16_o_i !== prev_i || qam16_o_q !== prev_q) begin
            $error("[BOLHA] Erro ao desabilitar i_valid: valid=%0b, I=%0d (esp %0d), Q=%0d (esp %0d)",
                   qam16_o_valid, qam16_o_i, prev_i, qam16_o_q, prev_q);
            total_errors++;
        end else begin
            $display("[BOLHA] OK - o_valid caiu e simbolo anterior foi mantido.");
        end

        // --- TESTE 6: STREAM PSEUDOALEATORIO (Visualizacao na Waveform) ---
        $display("\n--- Teste de Stream Aleatorio (20 simbolos em paralelo) ---");
        for (int k = 0; k < 20; k++) begin
            logic [3:0] rand_bits;
            rand_bits = $urandom_range(0, 15);
            @(negedge clk);
            pam4_i_valid  = 1'b1; pam4_i_bits  = rand_bits[1:0];
            qam4_i_valid  = 1'b1; qam4_i_bits  = rand_bits[1:0];
            qam16_i_valid = 1'b1; qam16_i_bits = rand_bits;

            @(posedge clk); #1;
            if (qam16_o_i !== ref_pam_level(rand_bits[3:2], 2) ||
                qam16_o_q !== ref_pam_level(rand_bits[1:0], 2)) begin
                $error("[STREAM] Mismatch no 16-QAM para bits %04b", rand_bits);
                total_errors++;
            end
        end

        @(negedge clk);
        pam4_i_valid  = 1'b0;
        qam4_i_valid  = 1'b0;
        qam16_i_valid = 1'b0;
        repeat (3) @(posedge clk);

        // --- RELATÓRIO FINAL ---
        $display("\n====================================================");
        if (total_errors == 0) begin
            $display("  RESULTADO FINAL: PASSOU (0 ERROS ENCONTRADOS)     ");
        end else begin
            $display("  RESULTADO FINAL: FALHOU (%0d ERROS ENCONTRADOS)   ", total_errors);
        end
        $display("====================================================\n");
        $stop;
    end

endmodule