`timescale 1ns / 1ps
//==============================================================================
// Module      : i2c_assertions
// Project     : P20_SoC_EL_Code - I2C Master Controller
// Standard    : SystemVerilog (IEEE 1800-2017, Vivado XSim compatible)
// Description : Protocol, timing, FSM, and reset SystemVerilog Assertions
//               bound to i2c_master for Vivado XSim verification.
//==============================================================================

module i2c_assertions (
    input  logic        clk,
    input  logic        rst,
    input  logic        scl,
    input  logic        sda,
    input  logic        scl_oen,
    input  logic        sda_oen,
    input  logic        scl_sync,
    input  logic        sda_sync,
    input  logic        scl_stretch,
    input  logic        bit_cmd_ack,
    input  logic        bit_rx_bit,
    input  logic [3:0]  state,
    input  logic [4:0]  bit_state,
    input  logic [7:0]  lat_addr,
    input  logic [7:0]  lat_tx,
    input  logic [7:0]  rx_data_out,
    input  logic        rx_data_valid,
    input  logic        ack_rx_bit,
    input  logic        lat_ack_tx,
    input  logic [15:0] low_half_cycles,
    input  logic [15:0] high_half_cycles,
    input  logic        step_done_pulse,
    input  logic        busy,
    input  logic        done,
    input  logic        error
);

    // Master FSM states
    localparam logic [3:0]
        ST_IDLE      = 4'd0,
        ST_START     = 4'd1,
        ST_ADDR      = 4'd2,
        ST_ADDR_ACK  = 4'd3,
        ST_WRITE     = 4'd4,
        ST_WRITE_ACK = 4'd5,
        ST_READ      = 4'd6,
        ST_READ_ACK  = 4'd7,
        ST_HOLD      = 4'd8,
        ST_STOP      = 4'd9;

    // Bit controller states
    localparam logic [4:0]
        BIT_START_C = 5'd4,
        BIT_READ_C  = 5'd12,
        BIT_STOP_C  = 5'd16;

    //--------------------------------------------------------------------------
    // Helper Edge, Condition, and Byte-Capture Logic
    //--------------------------------------------------------------------------
    logic scl_prev, sda_prev;
    logic scl_val, sda_val;
    logic start_detected, stop_detected;
    logic scl_rise, scl_fall;

    logic [7:0] obs_addr_byte;
    logic [2:0] obs_addr_idx;
    logic       obs_addr_done;

    logic [7:0] obs_tx_byte;
    logic [2:0] obs_tx_idx;
    logic       obs_tx_done;

    logic [7:0] obs_rx_byte;
    logic [2:0] obs_rx_idx;

    integer     scl_low_cnt;
    integer     scl_high_cnt;
    logic       scl_low_meas_valid;
    logic       scl_high_meas_valid;
    logic       stretch_seen_in_low;
    integer     last_scl_low_cnt;
    integer     last_scl_high_cnt;

    integer     sva_fail_count  = 0;
    integer     sva_start_count = 0;
    integer     sva_stop_count  = 0;

    assign scl_val = (scl !== 1'b0);
    assign sda_val = (sda !== 1'b0);

    assign scl_rise = (!scl_prev) && scl_val;
    assign scl_fall = scl_prev && (!scl_val);

    assign start_detected = (scl_prev && scl_val) && (sda_prev && !sda_val);
    assign stop_detected  = (scl_prev && scl_val) && (!sda_prev && sda_val);

    always @(posedge clk) begin
        if (!rst) begin
            if (start_detected) sva_start_count <= sva_start_count + 1;
            if (stop_detected)  sva_stop_count  <= sva_stop_count + 1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_prev            <= 1'b1;
            sda_prev            <= 1'b1;
            obs_addr_byte       <= 8'd0;
            obs_addr_idx        <= 3'd7;
            obs_addr_done       <= 1'b0;
            obs_tx_byte         <= 8'd0;
            obs_tx_idx          <= 3'd7;
            obs_tx_done         <= 1'b0;
            obs_rx_byte         <= 8'd0;
            obs_rx_idx          <= 3'd7;
            scl_low_cnt         <= 0;
            scl_high_cnt        <= 0;
            scl_low_meas_valid  <= 1'b0;
            scl_high_meas_valid <= 1'b0;
            stretch_seen_in_low <= 1'b0;
            last_scl_low_cnt    <= 0;
            last_scl_high_cnt   <= 0;
        end else begin
            scl_prev      <= scl_val;
            sda_prev      <= sda_val;
            obs_addr_done <= 1'b0;
            obs_tx_done   <= 1'b0;

            // Reset bit indices on state entry
            if (state == ST_START) begin
                obs_addr_idx <= 3'd7;
            end else if ((state == ST_ADDR) && scl_rise) begin
                obs_addr_byte[obs_addr_idx] <= sda_val;
                if (obs_addr_idx == 3'd0) begin
                    obs_addr_done <= 1'b1;
                end else begin
                    obs_addr_idx <= obs_addr_idx - 3'd1;
                end
            end

            if (state == ST_ADDR_ACK || state == ST_HOLD) begin
                obs_tx_idx <= 3'd7;
                obs_rx_idx <= 3'd7;
            end else if ((state == ST_WRITE) && scl_rise) begin
                obs_tx_byte[obs_tx_idx] <= sda_val;
                if (obs_tx_idx == 3'd0) begin
                    obs_tx_done <= 1'b1;
                end else begin
                    obs_tx_idx <= obs_tx_idx - 3'd1;
                end
            end else if ((state == ST_READ) && scl_rise) begin
                obs_rx_byte[obs_rx_idx] <= sda_val;
                if (obs_rx_idx != 3'd0) begin
                    obs_rx_idx <= obs_rx_idx - 3'd1;
                end
            end

            // Measure SCL HIGH and LOW durations during active data/addr bit phases
            if (!busy || (state == ST_START) || (state == ST_STOP)) begin
                scl_low_cnt         <= 0;
                scl_high_cnt        <= 0;
                scl_low_meas_valid  <= 1'b0;
                scl_high_meas_valid <= 1'b0;
                stretch_seen_in_low <= 1'b0;
            end else begin
                if (!scl_val) begin
                    scl_low_cnt <= scl_low_cnt + 1;
                    if (scl_stretch) stretch_seen_in_low <= 1'b1;
                    if (scl_fall && (scl_high_cnt > 0)) begin
                        last_scl_high_cnt   <= scl_high_cnt;
                        scl_high_meas_valid <= 1'b1;
                        scl_high_cnt        <= 0;
                    end
                end else begin
                    scl_high_cnt <= scl_high_cnt + 1;
                    if (scl_rise && (scl_low_cnt > 0) && !stretch_seen_in_low && (state != ST_HOLD)) begin
                        last_scl_low_cnt   <= scl_low_cnt;
                        scl_low_meas_valid <= 1'b1;
                        scl_low_cnt        <= 0;
                    end else if (scl_rise) begin
                        scl_low_cnt         <= 0;
                        stretch_seen_in_low <= 1'b0;
                    end
                end
            end
        end
    end

    //--------------------------------------------------------------------------
    // 1. Reset Behavior Assertion
    //--------------------------------------------------------------------------
    property p_reset_behavior;
        @(posedge clk)
        rst ##1 rst |-> (state == ST_IDLE) && !busy && !done && !error && scl_oen && sda_oen;
    endproperty
    ast_reset_behavior: assert property (p_reset_behavior)
        else begin
            sva_fail_count++;
            $error("SVA FAIL [ast_reset_behavior]: Master signals not cleanly reset at %0t", $time);
        end

    //--------------------------------------------------------------------------
    // 2. Open-Drain Bus Compliance (Master never drives logic 1)
    //--------------------------------------------------------------------------
    property p_open_drain_scl;
        @(posedge clk) disable iff (rst)
        (scl_oen == 1'b0) |-> (scl === 1'b0);
    endproperty
    ast_open_drain_scl: assert property (p_open_drain_scl)
        else begin
            sva_fail_count++;
            $error("SVA FAIL [ast_open_drain_scl]: SCL mismatch when scl_oen=0 at %0t", $time);
        end

    property p_open_drain_sda;
        @(posedge clk) disable iff (rst)
        (sda_oen == 1'b0) |-> (sda === 1'b0);
    endproperty
    ast_open_drain_sda: assert property (p_open_drain_sda)
        else begin
            sva_fail_count++;
            $error("SVA FAIL [ast_open_drain_sda]: SDA mismatch when sda_oen=0 at %0t", $time);
        end

    //--------------------------------------------------------------------------
    // 3. START Condition Detection
    //--------------------------------------------------------------------------
    property p_start_condition;
        @(posedge clk) disable iff (rst)
        start_detected |-> (state == ST_START) && (bit_state == BIT_START_C);
    endproperty
    ast_start_condition: assert property (p_start_condition)
        else begin
            sva_fail_count++;
            $error("SVA FAIL [ast_start_condition]: Unexpected START condition outside ST_START at %0t", $time);
        end

    //--------------------------------------------------------------------------
    // 4. STOP Condition Detection
    //--------------------------------------------------------------------------
    property p_stop_condition;
        @(posedge clk) disable iff (rst)
        stop_detected |-> (state == ST_STOP) && (bit_state == BIT_STOP_C);
    endproperty
    ast_stop_condition: assert property (p_stop_condition)
        else begin
            sva_fail_count++;
            $error("SVA FAIL [ast_stop_condition]: Unexpected STOP condition outside ST_STOP at %0t", $time);
        end

    //--------------------------------------------------------------------------
    // 5. SDA Stability While SCL is HIGH (except START and STOP)
    //--------------------------------------------------------------------------
    property p_sda_stable_when_scl_high;
        @(posedge clk) disable iff (rst)
        (scl_prev && scl_val && (bit_state != BIT_START_C) && (bit_state != BIT_STOP_C))
        |-> (sda_val == sda_prev);
    endproperty
    ast_sda_stable_when_scl_high: assert property (p_sda_stable_when_scl_high)
        else begin
            sva_fail_count++;
            $error("SVA FAIL [ast_sda_stable_when_scl_high]: Illegal SDA transition while SCL=1 at %0t", $time);
        end

    //--------------------------------------------------------------------------
    // 6. Address Transmission Correctness
    //--------------------------------------------------------------------------
    property p_address_tx_correct;
        @(posedge clk) disable iff (rst)
        obs_addr_done |-> (obs_addr_byte == lat_addr);
    endproperty
    ast_address_tx_correct: assert property (p_address_tx_correct)
        else begin
            sva_fail_count++;
            $error("SVA FAIL [ast_address_tx_correct]: Bus addr=0x%02x != lat_addr=0x%02x at %0t",
                   obs_addr_byte, lat_addr, $time);
        end

    //--------------------------------------------------------------------------
    // 7. Data Transmission Correctness
    //--------------------------------------------------------------------------
    property p_data_tx_correct;
        @(posedge clk) disable iff (rst)
        obs_tx_done |-> (obs_tx_byte == lat_tx);
    endproperty
    ast_data_tx_correct: assert property (p_data_tx_correct)
        else begin
            sva_fail_count++;
            $error("SVA FAIL [ast_data_tx_correct]: Bus tx=0x%02x != lat_tx=0x%02x at %0t",
                   obs_tx_byte, lat_tx, $time);
        end

    //--------------------------------------------------------------------------
    // 8. Data Sampling Correctness (Read Byte)
    //--------------------------------------------------------------------------
    property p_data_rx_sample_correct;
        @(posedge clk) disable iff (rst)
        rx_data_valid |-> (rx_data_out == obs_rx_byte);
    endproperty
    ast_data_rx_sample_correct: assert property (p_data_rx_sample_correct)
        else begin
            sva_fail_count++;
            $error("SVA FAIL [ast_data_rx_sample_correct]: Sampled rx=0x%02x != bus=0x%02x at %0t",
                   rx_data_out, obs_rx_byte, $time);
        end

    //--------------------------------------------------------------------------
    // 9. ACK / NACK Clock-Cycle Checking
    //--------------------------------------------------------------------------
    property p_ack_nack_bus_release;
        @(posedge clk) disable iff (rst)
        (((state == ST_ADDR_ACK) || (state == ST_WRITE_ACK)) &&
         (bit_state >= 5'd11) && (bit_state <= 5'd13)) |-> (sda_oen == 1'b1);
    endproperty
    ast_ack_nack_bus_release: assert property (p_ack_nack_bus_release)
        else begin
            sva_fail_count++;
            $error("SVA FAIL [ast_ack_nack_bus_release]: Master drove SDA during slave ACK slot at %0t", $time);
        end

    property p_master_read_ack_drive;
        @(posedge clk) disable iff (rst)
        (state == ST_READ_ACK) && (bit_state == 5'd8 /* ST_WRITE_C */) |-> (sda_oen == lat_ack_tx);
    endproperty
    ast_master_read_ack_drive: assert property (p_master_read_ack_drive)
        else begin
            sva_fail_count++;
            $error("SVA FAIL [ast_master_read_ack_drive]: Master ACK/NACK bit mismatch on read at %0t", $time);
        end

    //--------------------------------------------------------------------------
    // 10. SCL Timing Constraints (High and Low Phase Minimums)
    //--------------------------------------------------------------------------
    property p_scl_low_timing;
        @(posedge clk) disable iff (rst)
        (scl_fall && scl_low_meas_valid) |-> (last_scl_low_cnt >= ((low_half_cycles * 2) - 2));
    endproperty
    ast_scl_low_timing: assert property (p_scl_low_timing)
        else begin
            sva_fail_count++;
            $error("SVA FAIL [ast_scl_low_timing]: Measured SCL LOW=%0d < expected=%0d at %0t",
                   last_scl_low_cnt, (low_half_cycles * 2), $time);
        end

    property p_scl_high_timing;
        @(posedge clk) disable iff (rst)
        (scl_rise && scl_high_meas_valid) |-> (last_scl_high_cnt >= ((high_half_cycles * 2) - 2));
    endproperty
    ast_scl_high_timing: assert property (p_scl_high_timing)
        else begin
            sva_fail_count++;
            $error("SVA FAIL [ast_scl_high_timing]: Measured SCL HIGH=%0d < expected=%0d at %0t",
                   last_scl_high_cnt, (high_half_cycles * 2), $time);
        end

    //--------------------------------------------------------------------------
    // 11. Transaction Completion Assertion
    //--------------------------------------------------------------------------
    property p_tx_completion;
        @(posedge clk) disable iff (rst)
        ((state == ST_STOP) && bit_cmd_ack) |=> (state == ST_IDLE) && !busy && step_done_pulse ##1 (done || rst);
    endproperty
    ast_tx_completion: assert property (p_tx_completion)
        else begin
            sva_fail_count++;
            $error("SVA FAIL [ast_tx_completion]: Master did not cleanly finish transaction at %0t", $time);
        end

    final begin
        $display("====================================================================");
        $display("  SVA SUMMARY: START_OBS=%0d  STOP_OBS=%0d  ASSERTION_FAILS=%0d",
                 sva_start_count, sva_stop_count, sva_fail_count);
        $display("====================================================================");
    end

endmodule
