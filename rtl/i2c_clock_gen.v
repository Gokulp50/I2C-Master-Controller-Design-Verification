`timescale 1ns / 1ps
//==============================================================================
// Module      : i2c_clock_gen
// Project     : P20_SoC_EL_Code - I2C Master Controller
// Standard    : Verilog-2001 (Synthesizable)
// Description : Programmable counter-based quarter-period timing generator for
//               I2C SCL generation. Supports independent SCL LOW and HIGH
//               half-period counts (e.g., 100 kHz Standard Mode and 400 kHz
//               Fast Mode from a 100 MHz system clock) and clock-stretch hold.
//==============================================================================

module i2c_clock_gen #(
    parameter integer CLK_FREQ_HZ       = 100000000,
    parameter [15:0]  DEFAULT_LOW_HALF  = 16'd250, // 250 * 2 = 500 cycles (5.0 us @ 100 MHz)
    parameter [15:0]  DEFAULT_HIGH_HALF = 16'd250  // 250 * 2 = 500 cycles (5.0 us @ 100 MHz)
)(
    input  wire        clk,
    input  wire        rst,
    input  wire        timer_en,
    input  wire        timer_load,
    input  wire        high_phase,
    input  wire        hold,
    input  wire [15:0] low_half_cycles,
    input  wire [15:0] high_half_cycles,
    output wire        quarter_tick
);

    reg  [15:0] cnt;
    wire [15:0] eff_low_half;
    wire [15:0] eff_high_half;
    wire [15:0] target_cycles;

    // Clamp minimum half-period count to 2 cycles to prevent counter underflow.
    assign eff_low_half  = (low_half_cycles  < 16'd2) ? 16'd2 : low_half_cycles;
    assign eff_high_half = (high_half_cycles < 16'd2) ? 16'd2 : high_half_cycles;
    assign target_cycles = high_phase ? eff_high_half : eff_low_half;

    // Combinational tick fires on the last cycle of the current quarter-period.
    assign quarter_tick = timer_en && !hold && (cnt >= (target_cycles - 16'd1));

    always @(posedge clk) begin
        if (rst) begin
            cnt <= 16'd0;
        end else if (timer_load || !timer_en) begin
            cnt <= 16'd0;
        end else if (!hold) begin
            if (cnt >= (target_cycles - 16'd1)) begin
                cnt <= 16'd0;
            end else begin
                cnt <= cnt + 16'd1;
            end
        end
    end

endmodule
