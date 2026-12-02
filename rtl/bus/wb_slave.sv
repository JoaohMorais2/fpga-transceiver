`timescale 1ns / 1ps
// ----------------------------------------------------------------------
// Copyright (c) 2024 VIRTUS-UFCG. All rights reserved
// VIRTUS-UFCG Confidential Proprietary
// ----------------------------------------------------------------------
module wb_slave #(
    parameter ADDR_WIDTH   = 32,
    parameter DATA_WIDTH   = 32,
    parameter GRANULE      = 8,
    parameter REGISTER_NUM = 3,
    parameter SEL_WIDTH    = DATA_WIDTH / GRANULE,
    // 0: barramento entrega endereço de PALAVRA (padrão do LiteX: wishbone.Interface
    //    com addressing="word"; a CPU acessa 0x80000004 e chega adr_i = 0x20000001).
    // 1: barramento entrega endereço de BYTE (LiteX com addressing="byte").
    parameter WB_BYTE_ADDR = 0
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

    // 1. Isola o offset local removendo o endereço base (0x80000000 ou 0x20000000)
    wire [ADDR_WIDTH-1:0] raw_offset = adr_i & 32'h000000FF;

    // 2. Conversão para índice de registrador, definida pelo parâmetro WB_BYTE_ADDR.
    // A antiga "proteção híbrida" (converter quando offset >= 4 e alinhado) só funcionava
    // com até 4 registradores: em modo palavra, os índices 4, 8, 12... seriam confundidos
    // com endereços de byte e mapeados para 1, 2, 3.
    wire [ADDR_WIDTH-1:0] local_adr = (WB_BYTE_ADDR != 0) ? (raw_offset >> 2) : raw_offset;

    // Registradores internos
    logic [ADDR_WIDTH-1:0] r_adr;
    logic [DATA_WIDTH-1:0] r_dat_i;
    logic                  r_we_i;
    logic                  r_error_flag;

    always_ff @(posedge i_clk or negedge rst_i) begin
        if (!rst_i) begin
            state        <= STATE_IDLE;
            ack_o        <= 1'b0;
            err_o        <= 1'b0;
            dat_o        <= '0;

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
            ack_o       <= 1'b0;
            err_o       <= 1'b0;
            o_mem_valid <= 1'b0;

            case (state)
                STATE_IDLE: begin
                    if (cyc_i && stb_i && !ack_o && !err_o) begin
                        // Verifica limite usando local_adr (índices válidos: 0, 1, 2 -> menores que REGISTER_NUM=3)
                        if ((local_adr >= REGISTER_NUM) || (we_i && sel_i != {SEL_WIDTH{1'b1}})) begin
                            r_error_flag <= 1'b1;
                            state        <= STATE_ACK;
                        end
                        else begin
                            r_error_flag <= 1'b0;
                            r_adr        <= local_adr;
                            r_dat_i      <= dat_i;
                            r_we_i       <= we_i;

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
                    // EXCLUSIVIDADE MÚTUA: Nunca levantar ack_o e err_o juntos!
                    ack_o <= ~r_error_flag;
                    err_o <=  r_error_flag;
                    state <= STATE_IDLE;
                end

                default: begin
                    state <= STATE_IDLE;
                end
            endcase
        end
    end

endmodule