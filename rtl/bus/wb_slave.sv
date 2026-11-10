// ----------------------------------------------------------------------
// Copyright (c) 2024 VIRTUS-UFCG. All rights reserved
// VIRTUS-UFCG Confidential Proprietary
// ----------------------------------------------------------------------
module wb_slave #(
    // Parâmetros originais mantidos
    parameter ADDR_WIDTH   = 16,
    parameter DATA_WIDTH   = 32,
    parameter GRANULE      = 8,
    parameter REGISTER_NUM = 19,
    parameter SEL_WIDTH    = DATA_WIDTH / GRANULE
)(
    // --- Interface Wishbone ---
    input  logic                   rst_i,
    input  logic                   i_clk,
    input  logic [ADDR_WIDTH-1:0]  adr_i,
    input  logic [DATA_WIDTH-1:0]  dat_i,
    output logic [DATA_WIDTH-1:0]  dat_o,
    input  logic [SEL_WIDTH-1:0]   sel_i,
    input  logic                   we_i,
    input  logic                   stb_i,
    output logic                   ack_o,
    output logic                   err_o,
    input  logic                   cyc_i,

    // --- Interface Externa para Memória/Registradores (com handshake) ---
    output logic                   o_mem_valid,
    output logic                   o_mem_we,
    output logic [ADDR_WIDTH-1:0]  o_mem_addr,
    output logic [DATA_WIDTH-1:0]  o_mem_data_w,
    input  logic [DATA_WIDTH-1:0]  i_mem_data_r,
    input  logic                   i_mem_ready
);

    typedef enum logic [2:0] {
        STATE_IDLE,
        STATE_READ_REQ,
        STATE_READ_WAIT,
        STATE_WRITE_REQ,
        STATE_WRITE_WAIT,
        STATE_ACK
    } state_t;

    state_t state;

    // Registradores internos
    logic [ADDR_WIDTH-1:0] r_adr;
    logic [DATA_WIDTH-1:0] r_dat_i;
    logic                  r_we_i;
    logic                  r_error_flag; // Flag para indicar que um erro ocorreu

    always_ff @(posedge i_clk, negedge rst_i) begin
        if (!rst_i) begin
            // Reset de todos os estados e saídas
            state <= STATE_IDLE;
            ack_o <= 1'b0;
            err_o <= 1'b0;
            dat_o <= '0;

            o_mem_valid  <= 1'b0;
            o_mem_we     <= 1'b0;
            o_mem_addr   <= '0;
            o_mem_data_w <= '0;

            r_adr        <= '0;
            r_dat_i      <= '0;
            r_we_i       <= 1'b0;
            r_error_flag <= 1'b0;
        end
        else begin
            // Valores padrão em cada ciclo
            ack_o <= 1'b0;
            err_o <= 1'b0;
            o_mem_valid <= 1'b0;

            case (state)
                STATE_IDLE: begin
                    if (cyc_i && stb_i) begin
                        // *** LÓGICA DE ERRO REINTEGRADA ***
                        // Verifica se o endereço está fora do limite OU se é uma escrita parcial
                        if ((adr_i > REGISTER_NUM) || (we_i && sel_i != {SEL_WIDTH{1'b1}})) begin
                            r_error_flag <= 1'b1; // Arma a flag de erro
                            state <= STATE_ACK;   // Pula diretamente para o acknowledge com erro
                        end
                        else begin
                            // Se não houver erro, procede normalmente
                            r_error_flag <= 1'b0;
                            
                            // Captura os dados da transação
                            r_adr   <= adr_i;
                            r_dat_i <= dat_i;
                            r_we_i  <= we_i;

                            if (we_i) begin
                                state <= STATE_WRITE_REQ;
                            end else begin
                                state <= STATE_READ_REQ;
                            end
                        end
                    end
                end

                STATE_READ_REQ: begin
                    o_mem_valid <= 1'b1;
                    o_mem_we    <= 1'b0;
                    o_mem_addr  <= r_adr;
                    state       <= STATE_READ_WAIT;
                end

                STATE_READ_WAIT: begin
                    if (i_mem_ready) begin
                        dat_o <= i_mem_data_r;
                        state <= STATE_ACK;
                    end
                end

                STATE_WRITE_REQ: begin
                    o_mem_valid  <= 1'b1;
                    o_mem_we     <= 1'b1;
                    o_mem_addr   <= r_adr;
                    o_mem_data_w <= r_dat_i;
                    state        <= STATE_WRITE_WAIT;
                end

                STATE_WRITE_WAIT: begin
                    if (i_mem_ready) begin
                        state <= STATE_ACK;
                    end
                end

                STATE_ACK: begin
                    ack_o <= 1'b1;          // Sempre asserte 'ack_o' para terminar o ciclo
                    err_o <= r_error_flag;  // Asserte 'err_o' se a flag de erro foi armada
                    state <= STATE_IDLE;
                end

                default: begin
                    state <= STATE_IDLE;
                end
            endcase
        end
    end

endmodule