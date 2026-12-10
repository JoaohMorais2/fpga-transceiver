`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// Testbench: fft_r2sdf (FFT DIF / IFFT DIT em pipeline R2SDF)
// ----------------------------------------------------------------------
// Vetores gerados por model/gen_fft_vectors.py em tb/vectors/<config>/:
//   tw.mem (ROM de twiddles), in.mem (entrada), out.mem (saída esperada),
//   todos {im, re} em complemento de 2.
// Alimenta N_BLOCKS blocos de N amostras + N zeros (esvazia o pipeline), com
// lacunas aleatórias em i_valid (VALID_PCT % de ciclos válidos), e compara
// bit a bit as N_BLOCKS*N primeiras saídas válidas.
//
// Rodar pelo sim/run.py:  python run.py --block fft_r2sdf
// ----------------------------------------------------------------------

module fft_r2sdf_tb #(
    parameter int    N          = 64,
    parameter int    DATA_BITS  = 18,
    parameter int    TW_BITS    = 12,
    parameter bit    DIT        = 1'b0,
    parameter int    SCALE_MASK = 6'b111111,
    parameter int    N_BLOCKS   = 3,
    parameter string VEC_DIR    = "../tb/vectors/fft64_dif",
    parameter int    VALID_PCT  = 70,
    parameter int    MAX_ERRORS = 10
);

    localparam int TOTAL = N_BLOCKS * N;

    logic                        clk = 1'b0;
    logic                        rst_n;
    logic                        in_valid;
    logic signed [DATA_BITS-1:0] in_re, in_im;
    logic                        out_valid;
    logic signed [DATA_BITS-1:0] out_re, out_im;

    always #4 clk = ~clk;   // 125 MHz

    fft_r2sdf #(
        .N          (N),
        .DATA_BITS  (DATA_BITS),
        .TW_BITS    (TW_BITS),
        .DIT        (DIT),
        .SCALE_MASK (SCALE_MASK),
        .TW_FILE    ({VEC_DIR, "/tw.mem"})
    ) dut (
        .i_clk   (clk),
        .i_rst_n (rst_n),
        .i_valid (in_valid),
        .i_re    (in_re),
        .i_im    (in_im),
        .o_valid (out_valid),
        .o_re    (out_re),
        .o_im    (out_im)
    );

    logic [2*DATA_BITS-1:0] vec_in  [0:TOTAL-1];
    logic [2*DATA_BITS-1:0] vec_out [0:TOTAL-1];

    int n_out  = 0;
    int errors = 0;

    // --- Monitor: compara cada saída válida com out.mem ---
    always @(posedge clk) begin
        if (rst_n && out_valid && n_out < TOTAL) begin
            logic signed [DATA_BITS-1:0] exp_re, exp_im;
            exp_re = vec_out[n_out][DATA_BITS-1:0];
            exp_im = vec_out[n_out][2*DATA_BITS-1:DATA_BITS];
            if (out_re !== exp_re || out_im !== exp_im) begin
                errors++;
                if (errors <= MAX_ERRORS)
                    $display("[ERRO] bloco %0d amostra %0d: obtido (%0d, %0d) esperado (%0d, %0d)",
                             n_out / N, n_out % N, out_re, out_im, exp_re, exp_im);
            end
            n_out++;
        end
    end

    // --- Estímulo ---
    task automatic push(input logic signed [DATA_BITS-1:0] re, input logic signed [DATA_BITS-1:0] im);
        while ($urandom_range(99) >= VALID_PCT) begin
            in_valid <= 1'b0;
            @(posedge clk);
        end
        in_valid <= 1'b1;
        in_re    <= re;
        in_im    <= im;
        @(posedge clk);
        in_valid <= 1'b0;
    endtask

    initial begin
        $readmemh({VEC_DIR, "/in.mem"},  vec_in);
        $readmemh({VEC_DIR, "/out.mem"}, vec_out);
        $display("[TB] fft_r2sdf N=%0d %s DATA_BITS=%0d TW_BITS=%0d SCALE_MASK=%b VEC_DIR=%s",
                 N, DIT ? "IFFT DIT" : "FFT DIF", DATA_BITS, TW_BITS, SCALE_MASK[$clog2(N)-1:0], VEC_DIR);

        rst_n    = 1'b0;
        in_valid = 1'b0;
        in_re    = '0;
        in_im    = '0;
        repeat (5) @(posedge clk);
        rst_n = 1'b1;
        @(posedge clk);

        for (int i = 0; i < TOTAL; i++)
            push(vec_in[i][DATA_BITS-1:0], vec_in[i][2*DATA_BITS-1:DATA_BITS]);
        for (int i = 0; i < N; i++)          // esvazia o pipeline
            push('0, '0);

        repeat (4 * $clog2(N) + 10) @(posedge clk);

        if (n_out < TOTAL) begin
            $display("[ERRO] só %0d de %0d saídas válidas recebidas", n_out, TOTAL);
            errors++;
        end
        if (errors == 0)
            $display("[TB] %0d amostras conferidas bit a bit. TESTE PASSOU", TOTAL);
        else
            $display("[TB] %0d erros em %0d amostras. TESTE FALHOU", errors, n_out);
        $finish;
    end

    // Watchdog
    initial begin
        #(64'd20 * (TOTAL + N) * 8 * 100 / VALID_PCT + 64'd10000);
        $display("[ERRO] timeout. TESTE FALHOU");
        $finish;
    end

endmodule
