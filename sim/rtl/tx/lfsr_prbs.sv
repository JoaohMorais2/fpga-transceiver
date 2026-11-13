`timescale 1ns / 1ps

module lfsr_prbs #(
    parameter int PRBS_ORDER    = 7, 
    parameter int PARALLEL_BITS = 32, 
    parameter logic [PRBS_ORDER-1:0] SEED = (1 << (PRBS_ORDER - 1))
)(
    input  logic                     clk,
    input  logic                     rst_n,    
    input  logic                     i_enable,     // Novo: Controle de fluxo do SoC
    output logic                     o_valid,
    output logic [PRBS_ORDER-1:0]    state_out,
    output logic [PARALLEL_BITS-1:0] o_prbs_data, 
    output logic                     o_finish      // Novo: Avisa a CPU que o ciclo terminou
);

    logic [PRBS_ORDER-1:0]    lfsr_ff;
    logic [PRBS_ORDER-1:0]    temp_state; 
    logic [PARALLEL_BITS-1:0] prbs_nx;    
    
    // Contador para gerenciar o termino do per�odo (2^N - 1)
    logic [63:0] bit_counter;
    logic [63:0] prbs_period;
    
    // Para PRBS > 64, o ciclo na pr�tica humana nunca termina, evitamos overflow na compila��o
    assign prbs_period = (PRBS_ORDER < 64) ? ((64'b1 << PRBS_ORDER) - 1) : 64'hFFFFFFFFFFFFFFFF;

// Lógica Sequencial 
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            lfsr_ff     <= SEED;
            o_valid     <= 1'b0;
            o_prbs_data <= '0;
            o_finish    <= 1'b0;
            bit_counter <= '0;
        end else begin
            if (i_enable) begin
                o_valid     <= 1'b1;
                o_prbs_data <= prbs_nx;
                
                // Controle da flag de Finish e Reset da Semente para o próximo ciclo
                if (bit_counter + PARALLEL_BITS >= prbs_period) begin
                    lfsr_ff     <= SEED; // <-- CORREÇÃO: Restaura a SEED ao fechar o ciclo!
                    o_finish    <= 1'b1;
                    bit_counter <= '0;   // Reseta o ciclo estatístico
                end else begin
                    lfsr_ff     <= temp_state;
                    o_finish    <= 1'b0;
                    bit_counter <= bit_counter + PARALLEL_BITS;
                end
            end else begin
                o_valid  <= 1'b0;
                o_finish <= 1'b0;
            end
        end
    end

    // L�gica Combinacional "Unrolled" (�rvore XNOR Paralela)
    always_comb begin 
        temp_state = lfsr_ff;
        prbs_nx    = '0;
        
        
        for (int i = 0; i < PARALLEL_BITS; i++) begin
            logic fb;
            case (PRBS_ORDER)
                    3: fb = ~(temp_state[0] ^ temp_state[1]);
                    4: fb = ~(temp_state[0] ^ temp_state[1]);
                    5: fb = ~(temp_state[0] ^ temp_state[2]);
                    6: fb = ~(temp_state[0] ^ temp_state[1]);
                    7: fb = ~(temp_state[0] ^ temp_state[1]);
                    8: fb = ~(temp_state[0] ^ temp_state[2] ^ temp_state[3] ^ temp_state[4]);
                    9: fb = ~(temp_state[0] ^ temp_state[4]);
                    10: fb = ~(temp_state[0] ^ temp_state[3]);
                    11: fb = ~(temp_state[0] ^ temp_state[2]);
                    12: fb = ~(temp_state[0] ^ temp_state[6] ^ temp_state[8] ^ temp_state[11]);
                    13: fb = ~(temp_state[0] ^ temp_state[9] ^ temp_state[10] ^ temp_state[12]);
                    14: fb = ~(temp_state[0] ^ temp_state[9] ^ temp_state[11] ^ temp_state[13]);
                    15: fb = ~(temp_state[0] ^ temp_state[1]);
                    16: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[3] ^ temp_state[12]);
                    17: fb = ~(temp_state[0] ^ temp_state[3]);
                    18: fb = ~(temp_state[0] ^ temp_state[7]);
                    19: fb = ~(temp_state[0] ^ temp_state[13] ^ temp_state[17] ^ temp_state[18]);
                    20: fb = ~(temp_state[0] ^ temp_state[3]);
                    21: fb = ~(temp_state[0] ^ temp_state[2]);
                    22: fb = ~(temp_state[0] ^ temp_state[1]);
                    23: fb = ~(temp_state[0] ^ temp_state[5]);
                    24: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[2] ^ temp_state[7]);
                    25: fb = ~(temp_state[0] ^ temp_state[3]);
                    26: fb = ~(temp_state[0] ^ temp_state[20] ^ temp_state[24] ^ temp_state[25]);
                    27: fb = ~(temp_state[0] ^ temp_state[22] ^ temp_state[25] ^ temp_state[26]);
                    28: fb = ~(temp_state[0] ^ temp_state[3]);
                    29: fb = ~(temp_state[0] ^ temp_state[2]);
                    30: fb = ~(temp_state[0] ^ temp_state[24] ^ temp_state[26] ^ temp_state[29]);
                    31: fb = ~(temp_state[0] ^ temp_state[3]);
                    32: fb = ~(temp_state[0] ^ temp_state[10] ^ temp_state[30] ^ temp_state[31]);
                    33: fb = ~(temp_state[0] ^ temp_state[13]);
                    34: fb = ~(temp_state[0] ^ temp_state[7] ^ temp_state[32] ^ temp_state[33]);
                    35: fb = ~(temp_state[0] ^ temp_state[2]);
                    36: fb = ~(temp_state[0] ^ temp_state[11]);
                    37: fb = ~(temp_state[0] ^ temp_state[32] ^ temp_state[33] ^ temp_state[34] ^ temp_state[35] ^ temp_state[36]);
                    38: fb = ~(temp_state[0] ^ temp_state[32] ^ temp_state[33] ^ temp_state[37]);
                    39: fb = ~(temp_state[0] ^ temp_state[4]);
                    40: fb = ~(temp_state[0] ^ temp_state[2] ^ temp_state[19] ^ temp_state[21]);
                    41: fb = ~(temp_state[0] ^ temp_state[3]);
                    42: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[22] ^ temp_state[23]);
                    43: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[5] ^ temp_state[6]);
                    44: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[26] ^ temp_state[27]);
                    45: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[3] ^ temp_state[4]);
                    46: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[20] ^ temp_state[21]);
                    47: fb = ~(temp_state[0] ^ temp_state[5]);
                    48: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[27] ^ temp_state[28]);
                    49: fb = ~(temp_state[0] ^ temp_state[9]);
                    50: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[26] ^ temp_state[27]);
                    51: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[15] ^ temp_state[16]);
                    52: fb = ~(temp_state[0] ^ temp_state[3]);
                    53: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[15] ^ temp_state[16]);
                    54: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[36] ^ temp_state[37]);
                    55: fb = ~(temp_state[0] ^ temp_state[24]);
                    56: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[21] ^ temp_state[22]);
                    57: fb = ~(temp_state[0] ^ temp_state[7]);
                    58: fb = ~(temp_state[0] ^ temp_state[19]);
                    59: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[21] ^ temp_state[22]);
                    60: fb = ~(temp_state[0] ^ temp_state[1]);
                    61: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[15] ^ temp_state[16]);
                    62: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[56] ^ temp_state[57]);
                    63: fb = ~(temp_state[0] ^ temp_state[1]);
                    64: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[3] ^ temp_state[4]);
                    65: fb = ~(temp_state[0] ^ temp_state[18]);
                    66: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[9] ^ temp_state[10]);
                    67: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[9] ^ temp_state[10]);
                    68: fb = ~(temp_state[0] ^ temp_state[9]);
                    69: fb = ~(temp_state[0] ^ temp_state[2] ^ temp_state[27] ^ temp_state[29]);
                    70: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[15] ^ temp_state[16]);
                    71: fb = ~(temp_state[0] ^ temp_state[6]);
                    72: fb = ~(temp_state[0] ^ temp_state[6] ^ temp_state[47] ^ temp_state[53]);
                    73: fb = ~(temp_state[0] ^ temp_state[25]);
                    74: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[15] ^ temp_state[16]);
                    75: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[10] ^ temp_state[11]);
                    76: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[35] ^ temp_state[36]);
                    77: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[30] ^ temp_state[31]);
                    78: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[19] ^ temp_state[20]);
                    79: fb = ~(temp_state[0] ^ temp_state[9]);
                    80: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[37] ^ temp_state[38]);
                    81: fb = ~(temp_state[0] ^ temp_state[4]);
                    82: fb = ~(temp_state[0] ^ temp_state[3] ^ temp_state[35] ^ temp_state[38]);
                    83: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[45] ^ temp_state[46]);
                    84: fb = ~(temp_state[0] ^ temp_state[13]);
                    85: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[27] ^ temp_state[28]);
                    86: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[12] ^ temp_state[13]);
                    87: fb = ~(temp_state[0] ^ temp_state[13]);
                    88: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[71] ^ temp_state[72]);
                    89: fb = ~(temp_state[0] ^ temp_state[38]);
                    90: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[18] ^ temp_state[19]);
                    91: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[83] ^ temp_state[84]);
                    92: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[12] ^ temp_state[13]);
                    93: fb = ~(temp_state[0] ^ temp_state[2]);
                    94: fb = ~(temp_state[0] ^ temp_state[21]);
                    95: fb = ~(temp_state[0] ^ temp_state[11]);
                    96: fb = ~(temp_state[0] ^ temp_state[2] ^ temp_state[47] ^ temp_state[49]);
                    97: fb = ~(temp_state[0] ^ temp_state[6]);
                    98: fb = ~(temp_state[0] ^ temp_state[11]);
                    99: fb = ~(temp_state[0] ^ temp_state[2] ^ temp_state[45] ^ temp_state[47]);
                    100: fb = ~(temp_state[0] ^ temp_state[37]);
                    101: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[6] ^ temp_state[7]);
                    102: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[66] ^ temp_state[67]);
                    103: fb = ~(temp_state[0] ^ temp_state[9]);
                    104: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[10] ^ temp_state[11]);
                    105: fb = ~(temp_state[0] ^ temp_state[16]);
                    106: fb = ~(temp_state[0] ^ temp_state[15]);
                    107: fb = ~(temp_state[0] ^ temp_state[2] ^ temp_state[63] ^ temp_state[65]);
                    108: fb = ~(temp_state[0] ^ temp_state[31]);
                    109: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[6] ^ temp_state[7]);
                    110: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[12] ^ temp_state[13]);
                    111: fb = ~(temp_state[0] ^ temp_state[10]);
                    112: fb = ~(temp_state[0] ^ temp_state[2] ^ temp_state[43] ^ temp_state[45]);
                    113: fb = ~(temp_state[0] ^ temp_state[9]);
                    114: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[81] ^ temp_state[82]);
                    115: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[14] ^ temp_state[15]);
                    116: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[70] ^ temp_state[71]);
                    117: fb = ~(temp_state[0] ^ temp_state[2] ^ temp_state[18] ^ temp_state[20]);
                    118: fb = ~(temp_state[0] ^ temp_state[33]);
                    119: fb = ~(temp_state[0] ^ temp_state[8]);
                    120: fb = ~(temp_state[0] ^ temp_state[7] ^ temp_state[111] ^ temp_state[118]);
                    121: fb = ~(temp_state[0] ^ temp_state[18]);
                    122: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[59] ^ temp_state[60]);
                    123: fb = ~(temp_state[0] ^ temp_state[2]);
                    124: fb = ~(temp_state[0] ^ temp_state[37]);
                    125: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[107] ^ temp_state[108]);
                    126: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[36] ^ temp_state[37]);
                    127: fb = ~(temp_state[0] ^ temp_state[1]);
                    128: fb = ~(temp_state[0] ^ temp_state[2] ^ temp_state[27] ^ temp_state[29]);
                    129: fb = ~(temp_state[0] ^ temp_state[5]);
                    130: fb = ~(temp_state[0] ^ temp_state[3]);
                    131: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[47] ^ temp_state[48]);
                    132: fb = ~(temp_state[0] ^ temp_state[29]);
                    133: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[51] ^ temp_state[52]);
                    134: fb = ~(temp_state[0] ^ temp_state[57]);
                    135: fb = ~(temp_state[0] ^ temp_state[11]);
                    136: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[125] ^ temp_state[126]);
                    137: fb = ~(temp_state[0] ^ temp_state[21]);
                    138: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[7] ^ temp_state[8]);
                    139: fb = ~(temp_state[0] ^ temp_state[3] ^ temp_state[5] ^ temp_state[8]);
                    140: fb = ~(temp_state[0] ^ temp_state[29]);
                    141: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[31] ^ temp_state[32]);
                    142: fb = ~(temp_state[0] ^ temp_state[21]);
                    143: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[20] ^ temp_state[21]);
                    144: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[69] ^ temp_state[70]);
                    145: fb = ~(temp_state[0] ^ temp_state[52]);
                    146: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[59] ^ temp_state[60]);
                    147: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[37] ^ temp_state[38]);
                    148: fb = ~(temp_state[0] ^ temp_state[27]);
                    149: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[109] ^ temp_state[110]);
                    150: fb = ~(temp_state[0] ^ temp_state[53]);
                    151: fb = ~(temp_state[0] ^ temp_state[3]);
                    152: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[65] ^ temp_state[66]);
                    153: fb = ~(temp_state[0] ^ temp_state[1]);
                    154: fb = ~(temp_state[0] ^ temp_state[2] ^ temp_state[127] ^ temp_state[129]);
                    155: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[31] ^ temp_state[32]);
                    156: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[115] ^ temp_state[116]);
                    157: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[26] ^ temp_state[27]);
                    158: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[26] ^ temp_state[27]);
                    159: fb = ~(temp_state[0] ^ temp_state[31]);
                    160: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[18] ^ temp_state[19]);
                    161: fb = ~(temp_state[0] ^ temp_state[18]);
                    162: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[87] ^ temp_state[88]);
                    163: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[59] ^ temp_state[60]);
                    164: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[13] ^ temp_state[14]);
                    165: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[30] ^ temp_state[31]);
                    166: fb = ~(temp_state[0] ^ temp_state[1] ^ temp_state[38] ^ temp_state[39]);
                    167: fb = ~(temp_state[0] ^ temp_state[6]);
                    168: fb = ~(temp_state[0] ^ temp_state[2] ^ temp_state[15] ^ temp_state[17]);
                    default: fb = ~(temp_state[0] ^ temp_state[1]); // Fallback PRBS-7
            endcase
            
            prbs_nx[i] = fb;
            temp_state = {fb, temp_state[PRBS_ORDER-1:1]};
        end
    end

    assign state_out = lfsr_ff;

endmodule
