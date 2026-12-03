`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// IP: Modulador Digital Paralelizável (M-PAM / M-QAM Quadrado)
// Mapeamento Gray via LUT gerada em tempo de compilação
// Processa N_SYM símbolos por ciclo de clock sem gearbox interno
// ----------------------------------------------------------------------

module modulator #(
    parameter string MOD_TYPE  = "qam", // "pam" ou "qam"
    parameter int    M         = 16,    // Ordem da modulação (PAM: 2,4,8... | QAM: 4,16,64,256...)
    parameter int    N_SYM     = 8,     // Grau de paralelismo (símbolos por ciclo de clock)
    parameter int    SYM_WIDTH = 16,    // Largura dos símbolos I/Q (signed)
    parameter int    FRAC_BITS = 0,     // Bits fracionários (0 = inteiros exatos: -3, -1, +1, +3...)
    parameter int    NORM_ENERGY = 0    // 1: escala a constelação para energia média unitária
                                        //    (níveis * 2^FRAC_BITS / sqrt(Es)); sugestão FRAC_BITS = SYM_WIDTH-2
)(
    input  logic                                    i_clk,
    input  logic                                    i_rst_n,
    input  logic                                    i_valid,
    input  logic [(N_SYM * $clog2(M)) - 1 : 0]      i_bits,
    output logic                                    o_valid,
    output logic signed [SYM_WIDTH-1:0]             o_sym_i [0:N_SYM-1],
    output logic signed [SYM_WIDTH-1:0]             o_sym_q [0:N_SYM-1]
);

    // --- Parâmetros Derivados ---
    localparam bit IS_QAM       = (MOD_TYPE == "qam" || MOD_TYPE == "QAM");
    localparam bit IS_PAM       = (MOD_TYPE == "pam" || MOD_TYPE == "PAM");
    localparam int BITS_PER_SYM = $clog2(M);
    localparam int K_1D         = IS_QAM ? (BITS_PER_SYM / 2) : BITS_PER_SYM;
    localparam int L_1D         = (1 << K_1D); // Níveis por eixo (M no PAM, sqrt(M) no QAM)
    // Energia média dos níveis inteiros, como fração ES_NUM/3:
    //   QAM quadrada: Es = 2(M-1)/3   |   PAM: Es = (M^2-1)/3
    localparam longint ES_NUM   = IS_QAM ? (2 * (M - 1)) : (M * M - 1);

    // --- Verificação de Parâmetros em Simulação ---
    // synthesis translate_off
    initial begin
        if (!IS_PAM && !IS_QAM)
            $fatal(1, "[MODULATOR] MOD_TYPE invalido ('%s'). Use \"pam\" ou \"qam\".", MOD_TYPE);
        if (M < 2 || ((M & (M - 1)) != 0))
            $fatal(1, "[MODULATOR] Ordem M=%0d deve ser potencia de 2 (M >= 2).", M);
        if (IS_QAM && (M < 4 || (BITS_PER_SYM % 2) != 0))
            $fatal(1, "[MODULATOR] QAM quadrado exige M = 4, 16, 64, 256... (recebido M=%0d).", M);
        if (N_SYM < 1)
            $fatal(1, "[MODULATOR] N_SYM=%0d deve ser maior ou igual a 1.", N_SYM);
        if (NORM_ENERGY && (FRAC_BITS < 1 || FRAC_BITS > 20))
            $fatal(1, "[MODULATOR] NORM_ENERGY exige 1 <= FRAC_BITS <= 20 (recebido %0d). Sugestao: SYM_WIDTH-2.", FRAC_BITS);
        for (int g = 0; g < L_1D; g++) begin
            longint v;
            v = calc_lut_val_wide(g);
            if (v > (2**(SYM_WIDTH-1) - 1) || v < -(2**(SYM_WIDTH-1)))
                $fatal(1, "[MODULATOR] Nivel %0d nao cabe em SYM_WIDTH=%0d bits (aumente SYM_WIDTH ou reduza FRAC_BITS).", v, SYM_WIDTH);
        end
    end
    // synthesis translate_on

    // --- Funções de Elaboração para Preenchimento da LUT ---
    // Converte entrada em código Gray para índice binário natural (0 .. L_1D-1)
    function automatic int gray_to_bin(input int gray, input int width);
        int bin;
        bin = 0;
        bin[width-1] = gray[width-1];
        for (int i = width - 2; i >= 0; i--) begin
            bin[i] = bin[i+1] ^ gray[i];
        end
        return bin;
    endfunction

    // Raiz quadrada inteira arredondada: round(sqrt(n / d)), só inteiros (sintetizável
    // em elaboração no Vivado/Verilator, sem uso de real/$sqrt)
    function automatic longint isqrt_round(input longint n, input longint d);
        longint lo, hi, mid;
        lo = 0;
        hi = 1;
        while (hi * hi * d <= n) hi = hi * 2;
        // maior r com r^2 * d <= n
        while (hi - lo > 1) begin
            mid = (lo + hi) / 2;
            if (mid * mid * d <= n) lo = mid;
            else                    hi = mid;
        end
        // arredonda: sqrt(n/d) >= r + 0.5  <=>  (2r+1)^2 * d <= 4n
        if ((2 * lo + 1) * (2 * lo + 1) * d <= 4 * n) lo = lo + 1;
        return lo;
    endfunction

    // Amplitude 1D simétrica 2*b - (L_1D - 1), em ponto fixo (valor largo, sem truncar)
    //   NORM_ENERGY = 0: amp * 2^FRAC_BITS
    //   NORM_ENERGY = 1: round(amp * 2^FRAC_BITS / sqrt(Es)) = round(sqrt(3 * amp^2 * 4^FRAC_BITS / ES_NUM))
    function automatic longint calc_lut_val_wide(input int gray_idx);
        int     bin_idx;
        longint amp, mag;
        bin_idx = gray_to_bin(gray_idx, K_1D);
        amp     = (2 * bin_idx) - (L_1D - 1);
        if (NORM_ENERGY == 0)
            return amp * (64'sd1 <<< FRAC_BITS);
        mag = isqrt_round(3 * amp * amp * (64'sd1 <<< (2 * FRAC_BITS)), ES_NUM);
        return (amp < 0) ? -mag : mag;
    endfunction

    function automatic logic signed [SYM_WIDTH-1:0] calc_lut_val(input int gray_idx);
        longint v;
        v = calc_lut_val_wide(gray_idx);
        return v[SYM_WIDTH-1:0];
    endfunction

    // --- Construção da LUT Compartilhada (Sintetizada como ROM/LUT combinacional) ---
    logic signed [SYM_WIDTH-1:0] lut_1d [0:L_1D-1];

    genvar g;
    generate
        for (g = 0; g < L_1D; g++) begin : gen_lut_entries
            localparam logic signed [SYM_WIDTH-1:0] LUT_ENTRY = calc_lut_val(g);
            assign lut_1d[g] = LUT_ENTRY;
        end
    endgenerate

    // --- Mapeamento Combinacional Paralelo (N_SYM canais) ---
    logic signed [SYM_WIDTH-1:0] w_sym_i [0:N_SYM-1];
    logic signed [SYM_WIDTH-1:0] w_sym_q [0:N_SYM-1];

    genvar s;
    generate
        for (s = 0; s < N_SYM; s++) begin : gen_parallel_channels
            wire [BITS_PER_SYM-1:0] sym_bits = i_bits[s*BITS_PER_SYM +: BITS_PER_SYM];

            if (IS_QAM) begin : gen_qam_map
                // Metade superior -> Eixo I | Metade inferior -> Eixo Q
                assign w_sym_i[s] = lut_1d[sym_bits[BITS_PER_SYM-1 : K_1D]];
                assign w_sym_q[s] = lut_1d[sym_bits[K_1D-1 : 0]];
            end else begin : gen_pam_map
                // Todos os bits -> Eixo I | Eixo Q fixo em 0
                assign w_sym_i[s] = lut_1d[sym_bits];
                assign w_sym_q[s] = '0;
            end
        end
    endgenerate

    // --- Estágio de Registro de Saída Paralela (1 ciclo de latência) ---
    always_ff @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            o_valid <= 1'b0;
            for (int i = 0; i < N_SYM; i++) begin
                o_sym_i[i] <= '0;
                o_sym_q[i] <= '0;
            end
        end else begin
            if (i_valid) begin
                o_valid <= 1'b1;
                for (int i = 0; i < N_SYM; i++) begin
                    o_sym_i[i] <= w_sym_i[i];
                    o_sym_q[i] <= w_sym_q[i];
                end
            end else begin
                o_valid <= 1'b0;
            end
        end
    end

endmodule