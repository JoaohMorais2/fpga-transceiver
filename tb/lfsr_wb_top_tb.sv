`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// Testbench auto-verificável: SoC TX via Wishbone (lfsr_wb_top)
// ----------------------------------------------------------------------
// Emula o firmware (helloc_mod.c) com um BFM Wishbone:
//   1. Lê INFO e confere a parametrização.
//   2. Acesso fora do mapa -> err_o (e nunca ack_o && err_o juntos).
//   3. Enable -> polling de Done -> lê SYM[0..N_SYM-1] -> lê DATA_HI -> lê DATA
//      (Auto-Clear) ... até Finish. Repete N_RUNS períodos completos.
//   4. Compara tudo com um modelo golden independente (LFSR serial + Gray).
// Um monitor paralelo confere as portas o_sym_* (caminho do DAC) a cada
// o_sym_valid e garante que o datapath gerou EXATAMENTE 1 lote por leitura.
//
// Parâmetros sobrescrevíveis no vsim com -G (ver sim/run.py):
//   -GPRBS_ORDER=7 -GMOD_TYPE="qam" -GM=16 -GN_SYM=8 -GSYM_WIDTH=16 -GFRAC_BITS=0 -GNORM_ENERGY=0
// ----------------------------------------------------------------------

module lfsr_wb_top_tb;

    // --- Parâmetros do DUT ---
    parameter int    PRBS_ORDER   = 7;
    parameter string MOD_TYPE     = "qam";
    parameter int    M            = 16;
    parameter int    N_SYM        = 8;
    parameter int    SYM_WIDTH    = 16;
    parameter int    FRAC_BITS    = 0;
    parameter int    NORM_ENERGY  = 0;     // 1: energia média unitária (use FRAC_BITS > 0)
    parameter int    WB_BYTE_ADDR = 0;
    parameter int    N_RUNS       = 2;     // Períodos PRBS completos a verificar

    // --- Derivados ---
    localparam int DATA_WIDTH   = 32;
    localparam int ADDR_WIDTH   = 32;
    localparam int HALF_W       = DATA_WIDTH / 2;
    localparam bit IS_QAM       = (MOD_TYPE == "qam" || MOD_TYPE == "QAM");
    localparam int BPS          = $clog2(M);
    localparam int K_1D         = IS_QAM ? (BPS / 2) : BPS;
    localparam int L_1D         = (1 << K_1D);
    localparam int PB           = N_SYM * BPS;
    localparam int N_PRBS_WORDS = (PB + DATA_WIDTH - 1) / DATA_WIDTH;

    localparam int ADDR_DATA         = 0;
    localparam int ADDR_CONFIG       = 1;
    localparam int ADDR_STATUS       = 2;
    localparam int ADDR_INFO         = 3;
    localparam int ADDR_SYM_BASE     = 4;
    localparam int ADDR_DATA_HI_BASE = ADDR_SYM_BASE + N_SYM;
    localparam int REGISTER_NUM      = ADDR_DATA_HI_BASE + (N_PRBS_WORDS - 1);

    localparam longint PERIOD            = (64'd1 << PRBS_ORDER) - 1;
    localparam longint BATCHES_PER_RUN   = (PERIOD + PB - 1) / PB;
    localparam logic [PRBS_ORDER-1:0] SEED = (1 << (PRBS_ORDER - 1));

    // --- Sinais ---
    logic                        clk = 1'b0;
    logic                        rst_n;
    logic [ADDR_WIDTH-1:0]       adr_i;
    logic [DATA_WIDTH-1:0]       dat_i;
    logic [DATA_WIDTH-1:0]       dat_o;
    logic [DATA_WIDTH/8-1:0]     sel_i;
    logic                        we_i, stb_i, cyc_i;
    logic                        ack_o, err_o;
    logic                        o_sym_valid;
    logic [N_SYM*SYM_WIDTH-1:0]  o_sym_i, o_sym_q;

    int errors      = 0;
    int mon_batches = 0;

    always #5 clk = ~clk; // 100 MHz

    // --- DUT ---
    lfsr_wb_top #(
        .PRBS_ORDER  (PRBS_ORDER),
        .ADDR_WIDTH  (ADDR_WIDTH),
        .DATA_WIDTH  (DATA_WIDTH),
        .WB_BYTE_ADDR(WB_BYTE_ADDR),
        .MOD_TYPE    (MOD_TYPE),
        .M           (M),
        .N_SYM       (N_SYM),
        .SYM_WIDTH   (SYM_WIDTH),
        .FRAC_BITS   (FRAC_BITS),
        .NORM_ENERGY (NORM_ENERGY)
    ) dut (
        .rst_i      (rst_n),
        .i_clk      (clk),
        .adr_i      (adr_i),
        .dat_i      (dat_i),
        .dat_o      (dat_o),
        .sel_i      (sel_i),
        .we_i       (we_i),
        .stb_i      (stb_i),
        .ack_o      (ack_o),
        .err_o      (err_o),
        .cyc_i      (cyc_i),
        .o_sym_valid(o_sym_valid),
        .o_sym_i    (o_sym_i),
        .o_sym_q    (o_sym_q)
    );

    // ==================================================================
    // Modelo golden (independente da implementação RTL)
    // ==================================================================
    class golden_tx;
        logic [PRBS_ORDER-1:0] state;
        longint                counter;

        function new();
            reset();
        endfunction

        function void reset();
            state   = SEED;
            counter = 0;
        endfunction

        // Realimentação XNOR (Fibonacci, deslocamento à direita)
        function bit fb(logic [PRBS_ORDER-1:0] s);
            case (PRBS_ORDER)
                7:  return ~(s[0] ^ s[1]);
                9:  return ~(s[0] ^ s[4]);
                11: return ~(s[0] ^ s[2]);
                15: return ~(s[0] ^ s[1]);
                23: return ~(s[0] ^ s[5]);
                31: return ~(s[0] ^ s[3]);
                default: $fatal(1, "[TB] PRBS_ORDER=%0d sem modelo golden (use 7, 9, 11, 15, 23 ou 31).", PRBS_ORDER);
            endcase
        endfunction

        // Gera o próximo lote de PB bits, replicando o reinício da SEED no Finish
        function void next(output logic [PB-1:0] bits, output bit fin);
            logic [PRBS_ORDER-1:0] s;
            bit b;
            s = state;
            for (int i = 0; i < PB; i++) begin
                b       = fb(s);
                bits[i] = b;
                s       = {b, s[PRBS_ORDER-1:1]};
            end
            if (counter + PB >= PERIOD) begin
                state   = SEED;
                counter = 0;
                fin     = 1'b1;
            end else begin
                state   = s;
                counter = counter + PB;
                fin     = 1'b0;
            end
        endfunction
    endclass

    // Amplitude 1D a partir do índice Gray: decodificação por XOR prefixo.
    // Com NORM_ENERGY, escala por 2^FRAC_BITS / sqrt(Es) em ponto flutuante
    // (independente da conta inteira usada no RTL) e arredonda.
    function automatic logic signed [SYM_WIDTH-1:0] amp_of(int g);
        int  b;
        int  a;
        real es, v;
        b = 0;
        for (int t = g; t != 0; t = t >> 1) b = b ^ t;
        a = (2 * b) - (L_1D - 1);
        if (NORM_ENERGY) begin
            es = IS_QAM ? (2.0 * (M - 1) / 3.0) : ((1.0 * M * M - 1.0) / 3.0);
            v  = a * (2.0 ** FRAC_BITS) / $sqrt(es);
            a  = (v >= 0.0) ? $rtoi(v + 0.5) : -$rtoi(-v + 0.5);
        end else begin
            a = a * (1 << FRAC_BITS);
        end
        return a[SYM_WIDTH-1:0];
    endfunction

    function automatic void expected_sym(input logic [PB-1:0] bits, input int s,
                                         output logic signed [SYM_WIDTH-1:0] ei,
                                         output logic signed [SYM_WIDTH-1:0] eq);
        int sb;
        sb = bits[s*BPS +: BPS];
        if (IS_QAM) begin
            ei = amp_of(sb >> K_1D);
            eq = amp_of(sb & (L_1D - 1));
        end else begin
            ei = amp_of(sb);
            eq = '0;
        end
    endfunction

    // ==================================================================
    // BFM Wishbone (mestre)
    // ==================================================================
    function automatic logic [ADDR_WIDTH-1:0] addr_of(int idx);
        if (WB_BYTE_ADDR != 0) return 32'h8000_0000 + (idx << 2);
        else                   return 32'h2000_0000 + idx;
    endfunction

    task automatic wb_xfer(input bit we, input int idx, input logic [DATA_WIDTH-1:0] wdata,
                           output logic [DATA_WIDTH-1:0] rdata, output bit err);
        int guard;
        guard = 0;
        @(posedge clk);
        adr_i <= addr_of(idx);
        dat_i <= wdata;
        we_i  <= we;
        sel_i <= '1;
        cyc_i <= 1'b1;
        stb_i <= 1'b1;
        do begin
            @(posedge clk);
            guard++;
            if (guard > 100) $fatal(1, "[TB] Timeout no Wishbone (idx=%0d).", idx);
        end while (!(ack_o || err_o));
        rdata = dat_o;
        err   = err_o;
        cyc_i <= 1'b0;
        stb_i <= 1'b0;
        we_i  <= 1'b0;
    endtask

    task automatic wb_write(input int idx, input logic [DATA_WIDTH-1:0] wdata);
        logic [DATA_WIDTH-1:0] dummy;
        bit err;
        wb_xfer(1'b1, idx, wdata, dummy, err);
        if (err) begin
            $error("[TB] err_o inesperado na escrita idx=%0d", idx);
            errors++;
        end
    endtask

    task automatic wb_read(input int idx, output logic [DATA_WIDTH-1:0] rdata);
        bit err;
        wb_xfer(1'b0, idx, '0, rdata, err);
        if (err) begin
            $error("[TB] err_o inesperado na leitura idx=%0d", idx);
            errors++;
        end
    endtask

    // ==================================================================
    // Checagens contínuas
    // ==================================================================
    // Exclusividade mútua do handshake
    always @(posedge clk) begin
        if (ack_o && err_o) begin
            $error("[TB] ack_o e err_o ativos simultaneamente!");
            errors++;
        end
    end

    // Monitor das portas de símbolos (caminho do DAC)
    golden_tx gold_mon = new();
    always @(posedge clk) begin
        if (rst_n && o_sym_valid) begin
            logic [PB-1:0] bits;
            bit fin;
            logic signed [SYM_WIDTH-1:0] ei, eq;
            gold_mon.next(bits, fin);
            for (int s = 0; s < N_SYM; s++) begin
                expected_sym(bits, s, ei, eq);
                if (o_sym_i[s*SYM_WIDTH +: SYM_WIDTH] !== ei ||
                    o_sym_q[s*SYM_WIDTH +: SYM_WIDTH] !== eq) begin
                    $error("[MON] Lote %0d sym %0d: obtido I=%0d Q=%0d | esperado I=%0d Q=%0d",
                           mon_batches, s,
                           $signed(o_sym_i[s*SYM_WIDTH +: SYM_WIDTH]),
                           $signed(o_sym_q[s*SYM_WIDTH +: SYM_WIDTH]), ei, eq);
                    errors++;
                end
            end
            mon_batches++;
        end
    end

    // Watchdog global
    initial begin
        #(64'd50_000 * (BATCHES_PER_RUN + 10) * N_RUNS);
        $fatal(1, "[TB] Watchdog global estourou: polling travado?");
    end

    // ==================================================================
    // Sequência principal (espelha o firmware)
    // ==================================================================
    golden_tx gold_cpu = new();

    initial begin
        logic [DATA_WIDTH-1:0] rd, st, exp_word;
        logic [PB-1:0]         bits;
        logic [N_PRBS_WORDS*DATA_WIDTH-1:0] got_bits;
        logic signed [SYM_WIDTH-1:0] ei, eq;
        bit  fin, err;
        int  batches, total_batches, polls;

        adr_i = '0; dat_i = '0; sel_i = '0; we_i = 1'b0; stb_i = 1'b0; cyc_i = 1'b0;
        rst_n = 1'b0;
        repeat (5) @(posedge clk);
        rst_n <= 1'b1;
        repeat (2) @(posedge clk);

        $display("------------------------------------------------------------");
        $display("[TB] %s M=%0d N_SYM=%0d PRBS%0d NORM=%0d FRAC=%0d -> %0d bits/ciclo, %0d lotes/periodo, %0d registradores",
                 MOD_TYPE, M, N_SYM, PRBS_ORDER, NORM_ENERGY, FRAC_BITS, PB, BATCHES_PER_RUN, REGISTER_NUM);
        $display("------------------------------------------------------------");

        // 1. INFO
        wb_read(ADDR_INFO, rd);
        exp_word = {8'(PRBS_ORDER), 4'(FRAC_BITS), 4'(SYM_WIDTH - 1), 1'(IS_QAM), 2'b00,
                    1'(NORM_ENERGY), 4'(BPS), 8'(N_SYM)};
        if (rd !== exp_word) begin
            $error("[TB] INFO = 0x%08h, esperado 0x%08h", rd, exp_word);
            errors++;
        end

        // 2. Acesso fora do mapa deve gerar err_o
        wb_xfer(1'b0, REGISTER_NUM, '0, rd, err);
        if (!err) begin
            $error("[TB] Leitura fora do mapa (idx=%0d) nao gerou err_o", REGISTER_NUM);
            errors++;
        end

        // 3. Sem Enable, nada deve ser gerado
        repeat (20) @(posedge clk);
        if (mon_batches != 0) begin
            $error("[TB] Datapath gerou lotes sem Enable");
            errors++;
        end

        // 4. Períodos completos via polling
        total_batches = 0;
        for (int run = 0; run < N_RUNS; run++) begin
            wb_write(ADDR_CONFIG, 32'h1);
            batches = 0;
            forever begin
                // Polling de Done com atraso aleatório (CPU lenta)
                polls = 0;
                do begin
                    repeat ($urandom_range(0, 6)) @(posedge clk);
                    wb_read(ADDR_STATUS, st);
                    polls++;
                    if (polls > 1000) $fatal(1, "[TB] Done nunca subiu (run %0d, lote %0d)", run, batches);
                end while (st[0] == 1'b0);

                gold_cpu.next(bits, fin);

                // Símbolos
                for (int s = 0; s < N_SYM; s++) begin
                    wb_read(ADDR_SYM_BASE + s, rd);
                    expected_sym(bits, s, ei, eq);
                    exp_word = {HALF_W'(int'(eq)), HALF_W'(int'(ei))};
                    if (rd !== exp_word) begin
                        $error("[TB] Run %0d lote %0d SYM[%0d] = 0x%08h, esperado 0x%08h (I=%0d Q=%0d)",
                               run, batches, s, rd, exp_word, ei, eq);
                        errors++;
                    end
                end

                // Bits brutos: palavras altas primeiro, DATA por último (Auto-Clear)
                got_bits = '0;
                for (int w = 1; w < N_PRBS_WORDS; w++) begin
                    wb_read(ADDR_DATA_HI_BASE + w - 1, rd);
                    got_bits[w*DATA_WIDTH +: DATA_WIDTH] = rd;
                end
                wb_read(ADDR_DATA, rd);
                got_bits[DATA_WIDTH-1:0] = rd;
                if (got_bits[PB-1:0] !== bits) begin
                    $error("[TB] Run %0d lote %0d DATA = 0x%0h, esperado 0x%0h", run, batches, got_bits, bits);
                    errors++;
                end

                // Finish deve coincidir com o modelo
                if (st[1] !== fin) begin
                    $error("[TB] Run %0d lote %0d: Finish HW=%0b, modelo=%0b", run, batches, st[1], fin);
                    errors++;
                end

                batches++;
                total_batches++;
                if (st[1]) break;
                if (batches > BATCHES_PER_RUN) begin
                    $error("[TB] Finish nao chegou apos %0d lotes", batches);
                    errors++;
                    break;
                end
            end

            if (batches != BATCHES_PER_RUN) begin
                $error("[TB] Run %0d: %0d lotes, esperado %0d", run, batches, BATCHES_PER_RUN);
                errors++;
            end

            // Enable deve ter sido desligado pelo HW
            wb_read(ADDR_CONFIG, rd);
            if (rd[0] !== 1'b0) begin
                $error("[TB] Enable nao foi desligado apos Finish");
                errors++;
            end

            // Nenhum lote extra pode ser gerado após o Finish
            repeat (30) @(posedge clk);
            if (mon_batches != total_batches) begin
                $error("[TB] Datapath gerou %0d lotes, CPU leu %0d (lote perdido/duplicado)",
                       mon_batches, total_batches);
                errors++;
            end
            $display("[TB] Run %0d concluido: %0d lotes verificados", run, batches);
        end

        $display("------------------------------------------------------------");
        if (errors == 0)
            $display("[TB] *** TESTE PASSOU *** %0d lotes, %0d simbolos verificados (registradores + portas)",
                     total_batches, total_batches * N_SYM);
        else
            $display("[TB] *** TESTE FALHOU *** %0d erros", errors);
        $display("------------------------------------------------------------");
        $finish;
    end

endmodule
