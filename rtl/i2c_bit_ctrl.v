`timescale 1ns / 1ps
//==============================================================================
// Module      : i2c_bit_ctrl
// Project     : P20_SoC_EL_Code - I2C Master Controller
// Standard    : Verilog-2001 (Synthesizable)
// Description : I2C bit-level controller implementing START, Repeated START,
//               STOP, single-bit WRITE, single-bit READ, open-drain output
//               enable generation, 2-FF bus synchronization, and SCL clock
//               stretching support.
//==============================================================================

module i2c_bit_ctrl (
    input  wire       clk,
    input  wire       rst,
    input  wire       cmd_valid,
    input  wire [2:0] cmd,
    input  wire       tx_bit,
    input  wire       scl_in,
    input  wire       sda_in,
    input  wire       quarter_tick,
    output reg        timer_en,
    output reg        timer_load,
    output reg        high_phase,
    output wire       hold,
    output reg        cmd_ack,
    output reg        rx_bit,
    output reg        scl_oen,     // 1'b0 = drive LOW, 1'b1 = High-Z (released)
    output reg        sda_oen,     // 1'b0 = drive LOW, 1'b1 = High-Z (released)
    output wire       scl_sync,
    output wire       sda_sync,
    output wire       scl_stretch,
    output reg        bus_busy
);

    // Command encoding
    localparam [2:0]
        CMD_NOP   = 3'd0,
        CMD_START = 3'd1,
        CMD_STOP  = 3'd2,
        CMD_WRITE = 3'd3,
        CMD_READ  = 3'd4;

    // Bit-level FSM states
    localparam [4:0]
        ST_IDLE    = 5'd0,
        ST_HOLD    = 5'd1,
        ST_START_A = 5'd2,
        ST_START_B = 5'd3,
        ST_START_C = 5'd4,
        ST_START_D = 5'd5,
        ST_WRITE_A = 5'd6,
        ST_WRITE_B = 5'd7,
        ST_WRITE_C = 5'd8,
        ST_WRITE_D = 5'd9,
        ST_READ_A  = 5'd10,
        ST_READ_B  = 5'd11,
        ST_READ_C  = 5'd12,
        ST_READ_D  = 5'd13,
        ST_STOP_A  = 5'd14,
        ST_STOP_B  = 5'd15,
        ST_STOP_C  = 5'd16,
        ST_STOP_D  = 5'd17;

    reg [4:0] state;
    reg       tx_bit_reg;

    // 2-FF input synchronizers for external open-drain I2C lines
    reg [1:0] scl_sync_ff;
    reg [1:0] sda_sync_ff;

    always @(posedge clk) begin
        if (rst) begin
            scl_sync_ff <= 2'b11;
            sda_sync_ff <= 2'b11;
        end else begin
            scl_sync_ff <= {scl_sync_ff[0], scl_in};
            sda_sync_ff <= {sda_sync_ff[0], sda_in};
        end
    end

    assign scl_sync = scl_sync_ff[1];
    assign sda_sync = sda_sync_ff[1];

    // Clock stretching occurs when master releases SCL (scl_oen=1) while slave holds SCL LOW.
    assign scl_stretch = (scl_oen == 1'b1) && (scl_sync == 1'b0);

    // Freeze quarter-period timer while waiting for slave to release SCL.
    assign hold = scl_stretch && (
        (state == ST_START_B) ||
        (state == ST_WRITE_C) ||
        (state == ST_READ_C)  ||
        (state == ST_STOP_B)
    );

    // Combinational timer control from current state
    always @(*) begin
        timer_en   = 1'b0;
        high_phase = 1'b0;
        case (state)
            ST_START_A: begin timer_en = 1'b1; high_phase = 1'b0; end
            ST_START_B: begin timer_en = 1'b1; high_phase = 1'b1; end
            ST_START_C: begin timer_en = 1'b1; high_phase = 1'b1; end
            ST_WRITE_A: begin timer_en = 1'b1; high_phase = 1'b0; end
            ST_WRITE_B: begin timer_en = 1'b1; high_phase = 1'b0; end
            ST_WRITE_C: begin timer_en = 1'b1; high_phase = 1'b1; end
            ST_WRITE_D: begin timer_en = 1'b1; high_phase = 1'b1; end
            ST_READ_A:  begin timer_en = 1'b1; high_phase = 1'b0; end
            ST_READ_B:  begin timer_en = 1'b1; high_phase = 1'b0; end
            ST_READ_C:  begin timer_en = 1'b1; high_phase = 1'b1; end
            ST_READ_D:  begin timer_en = 1'b1; high_phase = 1'b1; end
            ST_STOP_A:  begin timer_en = 1'b1; high_phase = 1'b0; end
            ST_STOP_B:  begin timer_en = 1'b1; high_phase = 1'b1; end
            ST_STOP_C:  begin timer_en = 1'b1; high_phase = 1'b1; end
            ST_STOP_D:  begin timer_en = 1'b1; high_phase = 1'b0; end
            default:    begin timer_en = 1'b0; high_phase = 1'b0; end
        endcase
    end

    always @(posedge clk) begin
        if (rst) begin
            state      <= ST_IDLE;
            scl_oen    <= 1'b1;
            sda_oen    <= 1'b1;
            cmd_ack    <= 1'b0;
            rx_bit     <= 1'b1;
            tx_bit_reg <= 1'b1;
            timer_load <= 1'b0;
            bus_busy   <= 1'b0;
        end else begin
            cmd_ack    <= 1'b0;
            timer_load <= 1'b0;

            case (state)
                // Bus released (SCL=1, SDA=1)
                ST_IDLE: begin
                    scl_oen  <= 1'b1;
                    sda_oen  <= 1'b1;
                    bus_busy <= 1'b0;
                    if (cmd_valid) begin
                        tx_bit_reg <= tx_bit;
                        timer_load <= 1'b1;
                        case (cmd)
                            CMD_START: state <= ST_START_A;
                            CMD_STOP:  state <= ST_STOP_A;
                            CMD_WRITE: state <= ST_WRITE_A;
                            CMD_READ:  state <= ST_READ_A;
                            default:   state <= ST_IDLE;
                        endcase
                    end
                end

                // Between bit commands inside an active transaction: hold SCL LOW
                ST_HOLD: begin
                    scl_oen  <= 1'b0;
                    bus_busy <= 1'b1;
                    if (cmd_valid) begin
                        tx_bit_reg <= tx_bit;
                        timer_load <= 1'b1;
                        case (cmd)
                            CMD_START: state <= ST_START_A;
                            CMD_STOP:  state <= ST_STOP_A;
                            CMD_WRITE: state <= ST_WRITE_A;
                            CMD_READ:  state <= ST_READ_A;
                            default:   state <= ST_HOLD;
                        endcase
                    end
                end

                //--------------------------------------------------------------
                // START / Repeated START sequence
                //--------------------------------------------------------------
                ST_START_A: begin
                    // Release SDA while SCL is still LOW (for Repeated START) or HIGH (idle)
                    sda_oen <= 1'b1;
                    if (quarter_tick) begin
                        state <= ST_START_B;
                    end
                end

                ST_START_B: begin
                    // Release SCL and wait for clock stretching + t_SU;STA
                    scl_oen <= 1'b1;
                    sda_oen <= 1'b1;
                    if (quarter_tick) begin
                        state <= ST_START_C;
                    end
                end

                ST_START_C: begin
                    // Drive SDA LOW while SCL is HIGH -> START condition
                    scl_oen  <= 1'b1;
                    sda_oen  <= 1'b0;
                    bus_busy <= 1'b1;
                    if (quarter_tick) begin
                        state <= ST_START_D;
                    end
                end

                ST_START_D: begin
                    // Pull SCL LOW and verify bus reflects SCL=0 before next bit
                    scl_oen <= 1'b0;
                    sda_oen <= 1'b0;
                    if (!scl_sync) begin
                        cmd_ack <= 1'b1;
                        state   <= ST_HOLD;
                    end
                end

                //--------------------------------------------------------------
                // WRITE single bit sequence (Q0 -> Q1 -> Q2 -> Q3)
                //--------------------------------------------------------------
                ST_WRITE_A: begin
                    scl_oen <= 1'b0;
                    sda_oen <= tx_bit_reg;
                    if (quarter_tick) begin
                        state <= ST_WRITE_B;
                    end
                end

                ST_WRITE_B: begin
                    scl_oen <= 1'b0;
                    sda_oen <= tx_bit_reg;
                    if (quarter_tick) begin
                        state <= ST_WRITE_C;
                    end
                end

                ST_WRITE_C: begin
                    scl_oen <= 1'b1;
                    sda_oen <= tx_bit_reg;
                    if (quarter_tick) begin
                        state <= ST_WRITE_D;
                    end
                end

                ST_WRITE_D: begin
                    scl_oen <= 1'b1;
                    sda_oen <= tx_bit_reg;
                    if (quarter_tick) begin
                        scl_oen <= 1'b0;
                        cmd_ack <= 1'b1;
                        state   <= ST_HOLD;
                    end
                end

                //--------------------------------------------------------------
                // READ single bit sequence (Q0 -> Q1 -> Q2 [sample] -> Q3)
                //--------------------------------------------------------------
                ST_READ_A: begin
                    scl_oen <= 1'b0;
                    sda_oen <= 1'b1;
                    if (quarter_tick) begin
                        state <= ST_READ_B;
                    end
                end

                ST_READ_B: begin
                    scl_oen <= 1'b0;
                    sda_oen <= 1'b1;
                    if (quarter_tick) begin
                        state <= ST_READ_C;
                    end
                end

                ST_READ_C: begin
                    scl_oen <= 1'b1;
                    sda_oen <= 1'b1;
                    if (quarter_tick) begin
                        rx_bit <= sda_sync; // Sample in midpoint of SCL HIGH
                        state  <= ST_READ_D;
                    end
                end

                ST_READ_D: begin
                    scl_oen <= 1'b1;
                    sda_oen <= 1'b1;
                    if (quarter_tick) begin
                        scl_oen <= 1'b0;
                        cmd_ack <= 1'b1;
                        state   <= ST_HOLD;
                    end
                end

                //--------------------------------------------------------------
                // STOP sequence
                //--------------------------------------------------------------
                ST_STOP_A: begin
                    // Drive SDA LOW while SCL is LOW
                    scl_oen <= 1'b0;
                    sda_oen <= 1'b0;
                    if (quarter_tick) begin
                        state <= ST_STOP_B;
                    end
                end

                ST_STOP_B: begin
                    // Release SCL HIGH and hold SDA LOW for t_SU;STO
                    scl_oen <= 1'b1;
                    sda_oen <= 1'b0;
                    if (quarter_tick) begin
                        state <= ST_STOP_C;
                    end
                end

                ST_STOP_C: begin
                    // Release SDA HIGH while SCL is HIGH -> STOP condition
                    scl_oen <= 1'b1;
                    sda_oen <= 1'b1;
                    if (quarter_tick) begin
                        state <= ST_STOP_D;
                    end
                end

                ST_STOP_D: begin
                    // Wait bus-free time t_BUF before acknowledging STOP
                    scl_oen <= 1'b1;
                    sda_oen <= 1'b1;
                    if (quarter_tick) begin
                        bus_busy <= 1'b0;
                        cmd_ack  <= 1'b1;
                        state    <= ST_IDLE;
                    end
                end

                default: begin
                    state   <= ST_IDLE;
                    scl_oen <= 1'b1;
                    sda_oen <= 1'b1;
                end
            endcase
        end
    end

endmodule
