`timescale 1ns / 1ps
//==============================================================================
// Module      : i2c_slave_model
// Project     : P20_SoC_EL_Code - I2C Master Controller
// Standard    : Verilog-2001 (Behavioral Verification Model)
// Description : Behavioral 7-bit I2C slave model supporting configurable slave
//               address, enable/disable (no-response simulation), ACK/NACK
//               control, multi-byte writes/reads, internal register/memory
//               array with auto-incrementing pointer (for Repeated START),
//               configurable turnaround delay, and optional SCL clock stretching.
//==============================================================================

module i2c_slave_model #(
    parameter [6:0] SLAVE_ADDR = 7'h50
)(
    input  wire        clk,
    input  wire        rst,
    input  wire        enable,           // 1 = respond to matching address, 0 = silent (NACK all)
    input  wire [6:0]  cfg_slave_addr,
    input  wire        nack_on_data,     // 1 = NACK received data bytes
    input  wire [15:0] resp_delay_cycles,// Delay (in clk cycles) while SCL LOW before driving ACK/data
    input  wire [15:0] stretch_cycles,   // Cycles to hold SCL LOW on ACK/data phase (0 = disabled)
    inout  wire        scl,
    inout  wire        sda
);

    // Slave FSM states
    localparam [3:0]
        SLV_IDLE          = 4'd0,
        SLV_ADDR          = 4'd1,
        SLV_ADDR_ACK_PREP = 4'd2,
        SLV_ADDR_ACK_HOLD = 4'd3,
        SLV_RX_DATA       = 4'd4,
        SLV_RX_ACK_PREP   = 4'd5,
        SLV_RX_ACK_HOLD   = 4'd6,
        SLV_TX_PREP       = 4'd7,
        SLV_TX_DATA       = 4'd8,
        SLV_TX_ACK        = 4'd9;

    reg [3:0]  state;
    reg [2:0]  bit_cnt;
    reg [7:0]  shift_reg;
    reg [7:0]  tx_shift;
    reg        rw_bit;
    reg        master_ack;
    reg        seen_scl_high;

    // Open-drain bus drivers (never drive logic HIGH)
    reg        scl_drive_low;
    reg        sda_drive_low;

    assign scl = scl_drive_low ? 1'b0 : 1'bz;
    assign sda = sda_drive_low ? 1'b0 : 1'bz;

    // Internal storage and testbench-observable buffers
    reg [7:0]  tx_mem   [0:255];
    reg [7:0]  rx_log   [0:255];
    reg [7:0]  mem_ptr;
    integer    rx_count;
    integer    wr_byte_idx;
    reg        ack_sent_flag;
    reg        nack_sent_flag;

    // Delay & clock stretch counters
    reg [15:0] delay_cnt;
    reg [15:0] stretch_cnt;
    reg        pending_sda_low;

    // Bus edge & condition detectors
    reg  scl_d;
    reg  sda_d;
    wire scl_cur;
    wire sda_cur;
    wire scl_rising;
    wire scl_falling;
    wire start_cond;
    wire stop_cond;

    assign scl_cur     = (scl !== 1'b0);
    assign sda_cur     = (sda !== 1'b0);
    assign scl_rising  = (!scl_d) && (scl_cur);
    assign scl_falling = (scl_d)  && (!scl_cur);
    assign start_cond  = (scl_d && scl_cur) && (sda_d && !sda_cur);
    assign stop_cond   = (scl_d && scl_cur) && (!sda_d && sda_cur);

    integer idx;
    initial begin
        for (idx = 0; idx < 256; idx = idx + 1) begin
            tx_mem[idx] = idx[7:0];
            rx_log[idx] = 8'h00;
        end
    end

    always @(posedge clk) begin
        if (rst) begin
            state           <= SLV_IDLE;
            bit_cnt         <= 3'd7;
            shift_reg       <= 8'd0;
            tx_shift        <= 8'd0;
            rw_bit          <= 1'b0;
            master_ack      <= 1'b1;
            seen_scl_high   <= 1'b0;
            scl_drive_low   <= 1'b0;
            sda_drive_low   <= 1'b0;
            mem_ptr         <= 8'd0;
            rx_count        <= 0;
            wr_byte_idx     <= 0;
            ack_sent_flag   <= 1'b0;
            nack_sent_flag  <= 1'b0;
            delay_cnt       <= 16'd0;
            stretch_cnt     <= 16'd0;
            pending_sda_low <= 1'b0;
            scl_d           <= 1'b1;
            sda_d           <= 1'b1;
        end else begin
            scl_d <= scl_cur;
            sda_d <= sda_cur;

            // Handle optional SCL clock stretching timer
            if (stretch_cnt > 16'd0) begin
                stretch_cnt <= stretch_cnt - 16'd1;
                if (stretch_cnt == 16'd1) begin
                    scl_drive_low <= 1'b0;
                end
            end

            // Handle optional SDA response delay while SCL is LOW
            if (delay_cnt > 16'd0) begin
                delay_cnt <= delay_cnt - 16'd1;
                if (delay_cnt == 16'd1) begin
                    sda_drive_low <= pending_sda_low;
                end
            end

            // START / Repeated START overrides any active state
            if (start_cond) begin
                state           <= SLV_ADDR;
                bit_cnt         <= 3'd7;
                shift_reg       <= 8'd0;
                sda_drive_low   <= 1'b0;
                scl_drive_low   <= 1'b0;
                delay_cnt       <= 16'd0;
                stretch_cnt     <= 16'd0;
                pending_sda_low <= 1'b0;
                wr_byte_idx     <= 0;
                seen_scl_high   <= 1'b0;
            end else if (stop_cond) begin
                state           <= SLV_IDLE;
                sda_drive_low   <= 1'b0;
                scl_drive_low   <= 1'b0;
                delay_cnt       <= 16'd0;
                stretch_cnt     <= 16'd0;
                pending_sda_low <= 1'b0;
                seen_scl_high   <= 1'b0;
            end else begin
                case (state)
                    SLV_IDLE: begin
                        sda_drive_low <= 1'b0;
                        scl_drive_low <= 1'b0;
                    end

                    SLV_ADDR: begin
                        if (scl_rising) begin
                            shift_reg[bit_cnt] <= sda_cur;
                            if (bit_cnt == 3'd0) begin
                                state <= SLV_ADDR_ACK_PREP;
                            end else begin
                                bit_cnt <= bit_cnt - 3'd1;
                            end
                        end
                    end

                    SLV_ADDR_ACK_PREP: begin
                        if (scl_falling) begin
                            rw_bit <= shift_reg[0];
                            if (enable && (shift_reg[7:1] == cfg_slave_addr)) begin
                                ack_sent_flag <= 1'b1;
                                seen_scl_high <= 1'b0;
                                if (stretch_cycles > 16'd0) begin
                                    scl_drive_low <= 1'b1;
                                    stretch_cnt   <= stretch_cycles;
                                end
                                if (resp_delay_cycles > 16'd0) begin
                                    pending_sda_low <= 1'b1;
                                    delay_cnt       <= resp_delay_cycles;
                                end else begin
                                    sda_drive_low <= 1'b1; // Drive ACK (LOW)
                                end
                                state <= SLV_ADDR_ACK_HOLD;
                            end else begin
                                // Address mismatch or disabled -> NACK (release SDA)
                                nack_sent_flag <= 1'b1;
                                sda_drive_low  <= 1'b0;
                                state          <= SLV_IDLE;
                            end
                        end
                    end

                    SLV_ADDR_ACK_HOLD: begin
                        if (scl_rising) begin
                            seen_scl_high <= 1'b1;
                        end else if (scl_falling && seen_scl_high) begin
                            seen_scl_high <= 1'b0;
                            if (rw_bit == 1'b0) begin
                                // Master Write next
                                sda_drive_low <= 1'b0;
                                bit_cnt       <= 3'd7;
                                shift_reg     <= 8'd0;
                                state         <= SLV_RX_DATA;
                            end else begin
                                // Master Read next: load first byte from tx_mem[mem_ptr]
                                tx_shift      <= tx_mem[mem_ptr];
                                mem_ptr       <= mem_ptr + 8'd1;
                                bit_cnt       <= 3'd7;
                                if (stretch_cycles > 16'd0) begin
                                    scl_drive_low <= 1'b1;
                                    stretch_cnt   <= stretch_cycles;
                                end
                                if (resp_delay_cycles > 16'd0) begin
                                    sda_drive_low   <= 1'b0;
                                    pending_sda_low <= ~tx_mem[mem_ptr][7];
                                    delay_cnt       <= resp_delay_cycles;
                                end else begin
                                    sda_drive_low <= ~tx_mem[mem_ptr][7];
                                end
                                state <= SLV_TX_DATA;
                            end
                        end
                    end

                    SLV_RX_DATA: begin
                        if (scl_rising) begin
                            shift_reg[bit_cnt] <= sda_cur;
                            if (bit_cnt == 3'd0) begin
                                state <= SLV_RX_ACK_PREP;
                            end else begin
                                bit_cnt <= bit_cnt - 3'd1;
                            end
                        end
                    end

                    SLV_RX_ACK_PREP: begin
                        if (scl_falling) begin
                            rx_log[rx_count] <= shift_reg;
                            rx_count         <= rx_count + 1;
                            if (wr_byte_idx == 0) begin
                                mem_ptr <= shift_reg;
                            end else begin
                                tx_mem[mem_ptr] <= shift_reg;
                                mem_ptr         <= mem_ptr + 8'd1;
                            end
                            wr_byte_idx <= wr_byte_idx + 1;

                            if (!nack_on_data) begin
                                ack_sent_flag <= 1'b1;
                                seen_scl_high <= 1'b0;
                                if (stretch_cycles > 16'd0) begin
                                    scl_drive_low <= 1'b1;
                                    stretch_cnt   <= stretch_cycles;
                                end
                                if (resp_delay_cycles > 16'd0) begin
                                    pending_sda_low <= 1'b1;
                                    delay_cnt       <= resp_delay_cycles;
                                end else begin
                                    sda_drive_low <= 1'b1; // Drive ACK (LOW)
                                end
                                state <= SLV_RX_ACK_HOLD;
                            end else begin
                                nack_sent_flag <= 1'b1;
                                sda_drive_low  <= 1'b0;
                                state          <= SLV_IDLE;
                            end
                        end
                    end

                    SLV_RX_ACK_HOLD: begin
                        if (scl_rising) begin
                            seen_scl_high <= 1'b1;
                        end else if (scl_falling && seen_scl_high) begin
                            seen_scl_high <= 1'b0;
                            sda_drive_low <= 1'b0;
                            bit_cnt       <= 3'd7;
                            shift_reg     <= 8'd0;
                            state         <= SLV_RX_DATA;
                        end
                    end

                    SLV_TX_DATA: begin
                        if (scl_rising) begin
                            seen_scl_high <= 1'b1;
                        end else if (scl_falling && seen_scl_high) begin
                            seen_scl_high <= 1'b0;
                            if (bit_cnt == 3'd0) begin
                                sda_drive_low <= 1'b0; // Release SDA for master ACK/NACK
                                state         <= SLV_TX_ACK;
                            end else begin
                                bit_cnt       <= bit_cnt - 3'd1;
                                sda_drive_low <= ~tx_shift[bit_cnt - 3'd1];
                            end
                        end
                    end

                    SLV_TX_ACK: begin
                        if (scl_rising) begin
                            master_ack    <= sda_cur;
                            seen_scl_high <= 1'b1;
                        end else if (scl_falling && seen_scl_high) begin
                            seen_scl_high <= 1'b0;
                            if (master_ack == 1'b0) begin
                                // Master ACK -> send next byte
                                tx_shift <= tx_mem[mem_ptr];
                                mem_ptr  <= mem_ptr + 8'd1;
                                bit_cnt  <= 3'd7;
                                if (resp_delay_cycles > 16'd0) begin
                                    sda_drive_low   <= 1'b0;
                                    pending_sda_low <= ~tx_mem[mem_ptr][7];
                                    delay_cnt       <= resp_delay_cycles;
                                end else begin
                                    sda_drive_low <= ~tx_mem[mem_ptr][7];
                                end
                                state <= SLV_TX_DATA;
                            end else begin
                                // Master NACK -> release SDA and wait for STOP/Repeated START
                                sda_drive_low <= 1'b0;
                                state         <= SLV_IDLE;
                            end
                        end
                    end

                    default: begin
                        state         <= SLV_IDLE;
                        sda_drive_low <= 1'b0;
                        scl_drive_low <= 1'b0;
                    end
                endcase
            end
        end
    end

endmodule
