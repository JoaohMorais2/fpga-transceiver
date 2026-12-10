`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// IP: FFT / IFFT R2SDF em pipeline (1 amostra complexa por ciclo)
// ----------------------------------------------------------------------
//   DIT = 0: FFT DIF  -> entrada em ordem natural, saída em ordem bit-reversa
//   DIT = 1: IFFT DIT -> entrada em ordem bit-reversa, saída em ordem natural
//            (não normalizada: o fator 1/N vem do escalonamento SCALE_MASK)
//   Encadeando FFT DIF -> (× H[k] em ordem bit-reversa) -> IFFT DIT, a
//   convolução rápida não precisa de buffer de reordenação.
//
//   SCALE_MASK: bit s = 1 divide por 2 no estágio s (s = 0 é o da entrada).
//   Latência: N-1 amostras válidas (+1 ciclo por estágio). Para obter o último
//   bloco, alimente mais N amostras (por exemplo, o próximo bloco ou zeros).
//
// Parâmetros e ROMs gerados por model/fft_filter_ref.py e model/gen_fft_vectors.py.
// ----------------------------------------------------------------------

module fft_r2sdf #(
    parameter int    N          = 64,
    parameter int    DATA_BITS  = 18,
    parameter int    TW_BITS    = 12,
    parameter bit    DIT        = 1'b0,
    parameter int    SCALE_MASK = 0,
    parameter string TW_FILE    = "tw.mem"
)(
    input  logic                        i_clk,
    input  logic                        i_rst_n,
    input  logic                        i_valid,
    input  logic signed [DATA_BITS-1:0] i_re,
    input  logic signed [DATA_BITS-1:0] i_im,
    output logic                        o_valid,
    output logic signed [DATA_BITS-1:0] o_re,
    output logic signed [DATA_BITS-1:0] o_im
);

    localparam int L = $clog2(N);

    logic                        v  [0:L];
    logic signed [DATA_BITS-1:0] re [0:L];
    logic signed [DATA_BITS-1:0] im [0:L];

    assign v[0]  = i_valid;
    assign re[0] = i_re;
    assign im[0] = i_im;

    genvar s;
    generate
        for (s = 0; s < L; s++) begin : gen_stage
            fft_sdf_stage #(
                .N         (N),
                .STAGE     (s),
                .DIT       (DIT),
                .SCALE     (((SCALE_MASK >> s) & 1) != 0),
                .DATA_BITS (DATA_BITS),
                .TW_BITS   (TW_BITS),
                .TW_FILE   (TW_FILE)
            ) uu_stage (
                .i_clk   (i_clk),
                .i_rst_n (i_rst_n),
                .i_valid (v[s]),
                .i_re    (re[s]),
                .i_im    (im[s]),
                .o_valid (v[s+1]),
                .o_re    (re[s+1]),
                .o_im    (im[s+1])
            );
        end
    endgenerate

    assign o_valid = v[L];
    assign o_re    = re[L];
    assign o_im    = im[L];

endmodule
