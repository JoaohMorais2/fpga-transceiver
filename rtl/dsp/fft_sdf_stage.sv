`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// IP: Estágio R2SDF (Radix-2 Single-path Delay Feedback) - FFT DIF / IFFT DIT
// ----------------------------------------------------------------------
// Transcrição de model/sdf_stream.py (especificação ciclo a ciclo) e de
// model/fxp_fft.py (aritmética bit a bit).
//
// Processa 1 amostra complexa por i_valid. Contador c = 0..2D-1, j = c mod D:
//   fase 0 (c <  D): saída = mem[j] (diferença do grupo anterior), mem[j] <- entrada
//   fase 1 (c >= D): a = mem[j], b = entrada
//     DIF: s = a+b, d = a-b, (÷2 se SCALE), saída = sat(s), mem[j] <- sat(d·W^(j·2^STAGE))
//     DIT: t = b·W^(j·N/2D), s = a+t, d = a-t, (÷2 se SCALE), saída = sat(s), mem[j] <- sat(d)
//   D = N >> (STAGE+1) na DIF, D = 1 << STAGE na DIT.
//
// Aritmética:
//   - produto complexo com 4 multiplicações, deslocado (TW_BITS-1) bits com
//     arredondamento (x + 2^(TW_BITS-2)) >>> (TW_BITS-1); W^0 (j = 0) não multiplica;
//   - ÷2 com arredondamento (x + 1) >>> 1;
//   - saturação em DATA_BITS.
// Twiddles: ROM {im, re} de N/2 palavras carregada de TW_FILE ($readmemh);
// para a IFFT, usar os twiddles conjugados (tw_ifft).
//
// Versão funcional: caminho combinacional mem -> soma -> produto -> mem em um
// ciclo, com registro só na saída. Pipeline para fechar timing: próxima etapa.
// ----------------------------------------------------------------------

module fft_sdf_stage #(
    parameter int    N         = 64,
    parameter int    STAGE     = 0,
    parameter bit    DIT       = 1'b0,       // 0: FFT DIF | 1: IFFT DIT
    parameter bit    SCALE     = 1'b0,       // 1: divide por 2 neste estágio
    parameter int    DATA_BITS = 18,
    parameter int    TW_BITS   = 12,
    parameter string TW_FILE   = "tw.mem"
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

    // --- Parâmetros derivados ---
    localparam int D    = DIT ? (1 << STAGE) : (N >> (STAGE + 1));  // tamanho da linha de atraso
    localparam int STEP = DIT ? (N / (2 * D)) : (1 << STAGE);       // passo do índice de twiddle
    localparam int CW   = $clog2(2 * D);                            // largura do contador
    localparam int JW   = (D > 1) ? $clog2(D) : 1;
    localparam int TWA  = (N > 2) ? $clog2(N / 2) : 1;
    localparam int WW   = DATA_BITS + 2;                            // soma, diferença e produto
    localparam int PW   = WW + TW_BITS + 1;                         // produtos parciais

    localparam logic signed [PW-1:0] RND    = PW'(1) << (TW_BITS - 2);
    localparam logic signed [WW-1:0] ONE    = WW'(1);
    localparam logic signed [WW-1:0] SATMAX = (WW'(1) << (DATA_BITS - 1)) - WW'(1);
    localparam logic signed [WW-1:0] SATMIN = -(WW'(1) << (DATA_BITS - 1));

    // --- Verificação de parâmetros ---
    // synthesis translate_off
    initial begin
        if (N < 2 || (N & (N - 1)) != 0)
            $fatal(1, "[FFT_SDF_STAGE] N=%0d deve ser potencia de 2.", N);
        if (STAGE < 0 || (1 << STAGE) >= N)
            $fatal(1, "[FFT_SDF_STAGE] STAGE=%0d fora de 0..log2(N)-1.", STAGE);
        if (TW_BITS < 3)
            $fatal(1, "[FFT_SDF_STAGE] TW_BITS deve ser >= 3.");
    end
    // synthesis translate_on

    // --- ROM de twiddles {im, re} ---
    logic [2*TW_BITS-1:0] tw_rom [0:N/2-1];
    initial $readmemh(TW_FILE, tw_rom);

    // --- Linha de atraso (sem reset: infere SRL/RAM distribuída/BRAM) ---
    logic signed [DATA_BITS-1:0] mem_re [0:D-1];
    logic signed [DATA_BITS-1:0] mem_im [0:D-1];

    // --- Controle ---
    logic [CW-1:0] cnt;
    logic          primed;     // já existe um grupo de diferenças na linha de atraso
    logic          phase;
    logic [JW-1:0] j;
    logic [TWA-1:0] k;

    assign phase = cnt[CW-1];                          // c >= D
    assign j     = (D > 1) ? cnt[JW-1:0] : '0;
    assign k     = TWA'(j * STEP);

    // --- Caminho de dados (combinacional) ---
    logic signed [DATA_BITS-1:0] a_re, a_im;
    logic signed [TW_BITS-1:0]   w_re, w_im;
    logic                        bypass;
    logic signed [WW-1:0]        b_re, b_im;           // segundo operando (DIT: já multiplicado)
    logic signed [WW-1:0]        s_re, s_im, d_re, d_im;
    logic signed [WW-1:0]        dm_re, dm_im;         // diferença (DIF: multiplicada)
    logic signed [DATA_BITS-1:0] sum_re, sum_im, dif_re, dif_im;

    // Produto complexo arredondado: (xr + j·xi)·(wr + j·wi) >> (TW_BITS-1)
    function automatic logic signed [WW-1:0] cmul_re(input logic signed [WW-1:0] xr,
                                                     input logic signed [WW-1:0] xi,
                                                     input logic signed [TW_BITS-1:0] wr,
                                                     input logic signed [TW_BITS-1:0] wi);
        logic signed [PW-1:0] p;
        p = PW'(xr) * PW'(wr) - PW'(xi) * PW'(wi);
        p = (p + RND) >>> (TW_BITS - 1);
        return p[WW-1:0];
    endfunction

    function automatic logic signed [WW-1:0] cmul_im(input logic signed [WW-1:0] xr,
                                                     input logic signed [WW-1:0] xi,
                                                     input logic signed [TW_BITS-1:0] wr,
                                                     input logic signed [TW_BITS-1:0] wi);
        logic signed [PW-1:0] p;
        p = PW'(xr) * PW'(wi) + PW'(xi) * PW'(wr);
        p = (p + RND) >>> (TW_BITS - 1);
        return p[WW-1:0];
    endfunction

    function automatic logic signed [WW-1:0] half(input logic signed [WW-1:0] x);
        return (x + ONE) >>> 1;
    endfunction

    function automatic logic signed [DATA_BITS-1:0] sat(input logic signed [WW-1:0] x);
        if (x > SATMAX)      return SATMAX[DATA_BITS-1:0];
        else if (x < SATMIN) return SATMIN[DATA_BITS-1:0];
        else                 return x[DATA_BITS-1:0];
    endfunction

    always_comb begin
        a_re   = mem_re[j];
        a_im   = mem_im[j];
        w_re   = $signed(tw_rom[k][TW_BITS-1:0]);
        w_im   = $signed(tw_rom[k][2*TW_BITS-1:TW_BITS]);
        bypass = (j == '0);                            // W^0 = 1: passa direto

        // DIT: multiplica o segundo operando antes da borboleta
        if (DIT && !bypass) begin
            b_re = cmul_re(WW'(i_re), WW'(i_im), w_re, w_im);
            b_im = cmul_im(WW'(i_re), WW'(i_im), w_re, w_im);
        end else begin
            b_re = WW'(i_re);
            b_im = WW'(i_im);
        end

        s_re = WW'(a_re) + b_re;
        s_im = WW'(a_im) + b_im;
        d_re = WW'(a_re) - b_re;
        d_im = WW'(a_im) - b_im;

        if (SCALE) begin
            s_re = half(s_re);  s_im = half(s_im);
            d_re = half(d_re);  d_im = half(d_im);
        end

        // DIF: multiplica a diferença depois da borboleta
        if (!DIT && !bypass) begin
            dm_re = cmul_re(d_re, d_im, w_re, w_im);
            dm_im = cmul_im(d_re, d_im, w_re, w_im);
        end else begin
            dm_re = d_re;
            dm_im = d_im;
        end

        sum_re = sat(s_re);   sum_im = sat(s_im);
        dif_re = sat(dm_re);  dif_im = sat(dm_im);
    end

    // --- Linha de atraso ---
    always_ff @(posedge i_clk) begin
        if (i_valid) begin
            if (!phase) begin
                mem_re[j] <= i_re;                     // guarda o primeiro operando
                mem_im[j] <= i_im;
            end else begin
                mem_re[j] <= dif_re;                   // guarda a diferença
                mem_im[j] <= dif_im;
            end
        end
    end

    // --- Contador e saída ---
    always_ff @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            cnt     <= '0;
            primed  <= 1'b0;
            o_valid <= 1'b0;
            o_re    <= '0;
            o_im    <= '0;
        end else begin
            o_valid <= 1'b0;
            if (i_valid) begin
                cnt <= cnt + 1'b1;                     // 2D é potência de 2: volta a zero sozinho
                if (!phase) begin
                    o_valid <= primed;                 // diferença do grupo anterior
                    o_re    <= a_re;
                    o_im    <= a_im;
                end else begin
                    o_valid <= 1'b1;                   // soma do grupo atual
                    o_re    <= sum_re;
                    o_im    <= sum_im;
                    if (cnt == CW'(2 * D - 1)) primed <= 1'b1;
                end
            end
        end
    end

endmodule
