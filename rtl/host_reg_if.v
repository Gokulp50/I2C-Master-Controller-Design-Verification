`timescale 1ns / 1ps
//==============================================================================
// Module      : host_reg_if
// Project     : P20_SoC_EL_Code - I2C Master Controller
// Standard    : Verilog-2001 (Synthesizable)
// Description : APB-style memory-mapped host register interface for the I2C
//               Master Controller. Provides CTRL, STATUS, SLV_ADDR, TX_DATA,
//               RX_DATA, and CLK_CFG registers with clean handshake to FSM.
//==============================================================================

module host_reg_if #(
    parameter [15:0] DEFAULT_LOW_HALF  = 16'd250, // 100 kHz default @ 100 MHz
    parameter [15:0] DEFAULT_HIGH_HALF = 16'd250
)(
    input  wire        clk,
    input  wire        rst,

    // APB-style Host Interface
    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [4:0]  paddr,
    input  wire [31:0] pwdata,
    output reg  [31:0] prdata,
    output wire        pready,
    output wire        pslverr,

    // Control Outputs to I2C Master FSM
    output wire        ctrl_en,
    output reg         start_pulse,
    output wire        ctrl_gen_start,
    output wire        ctrl_gen_stop,
    output wire        ctrl_ack_nack_tx,
    output wire        ctrl_addr_only,
    output wire        ctrl_stop_only,
    output reg  [7:0]  slv_addr_reg,
    output reg  [7:0]  tx_data_reg,
    output reg  [15:0] low_half_cycles,
    output reg  [15:0] high_half_cycles,

    // Status Inputs from I2C Master FSM
    input  wire        fsm_busy,
    input  wire        fsm_bus_hold,
    input  wire [3:0]  fsm_state,
    input  wire        step_done_pulse,
    input  wire        addr_nack_pulse,
    input  wire        data_nack_pulse,
    input  wire        ack_rx_bit,
    input  wire [7:0]  rx_data_in,
    input  wire        rx_data_valid,

    // Top-level Latched Status Outputs
    output reg         status_done,
    output reg         status_error
);

    // Register byte addresses (word-aligned)
    localparam [4:0]
        ADDR_CTRL     = 5'h00,
        ADDR_STATUS   = 5'h04,
        ADDR_SLV_ADDR = 5'h08,
        ADDR_TX_DATA  = 5'h0C,
        ADDR_RX_DATA  = 5'h10,
        ADDR_CLK_CFG  = 5'h14;

    // Register storage
    reg [6:0] ctrl_reg;      // [0]=EN, [1]=START_CMD (self-clearing), [2]=GEN_START,
                             // [3]=GEN_STOP, [4]=ACK_NACK_TX, [5]=ADDR_ONLY, [6]=STOP_ONLY
    reg [7:0] rx_data_reg;
    reg       status_addr_nack;
    reg       status_data_nack;

    wire apb_write;

    assign apb_write = psel && penable && pwrite;
    assign pready    = 1'b1;
    assign pslverr   = 1'b0;

    assign ctrl_en          = ctrl_reg[0];
    assign ctrl_gen_start   = ctrl_reg[2];
    assign ctrl_gen_stop    = ctrl_reg[3];
    assign ctrl_ack_nack_tx = ctrl_reg[4];
    assign ctrl_addr_only   = ctrl_reg[5];
    assign ctrl_stop_only   = ctrl_reg[6];

    // Synchronous register writes & status latching
    always @(posedge clk) begin
        if (rst) begin
            ctrl_reg         <= 7'd0;
            start_pulse      <= 1'b0;
            slv_addr_reg     <= 8'd0;
            tx_data_reg      <= 8'd0;
            rx_data_reg      <= 8'd0;
            low_half_cycles  <= DEFAULT_LOW_HALF;
            high_half_cycles <= DEFAULT_HIGH_HALF;
            status_done      <= 1'b0;
            status_error     <= 1'b0;
            status_addr_nack <= 1'b0;
            status_data_nack <= 1'b0;
        end else begin
            // Self-clearing command triggers
            start_pulse <= 1'b0;
            ctrl_reg[1] <= 1'b0;

            // Capture received byte when valid
            if (rx_data_valid) begin
                rx_data_reg <= rx_data_in;
            end

            // Latch FSM completion and error events
            if (step_done_pulse) begin
                status_done <= 1'b1;
            end
            if (addr_nack_pulse) begin
                status_addr_nack <= 1'b1;
                status_error     <= 1'b1;
            end
            if (data_nack_pulse) begin
                status_data_nack <= 1'b1;
                status_error     <= 1'b1;
            end

            // APB Register Write
            if (apb_write) begin
                case (paddr)
                    ADDR_CTRL: begin
                        ctrl_reg[0]   <= pwdata[0];
                        ctrl_reg[6:2] <= pwdata[6:2];
                        // Trigger command only if controller is enabled and FSM is IDLE or HOLD
                        if (pwdata[1] && pwdata[0] && (!fsm_busy || fsm_bus_hold)) begin
                            start_pulse      <= 1'b1;
                            status_done      <= 1'b0;
                            status_error     <= 1'b0;
                            status_addr_nack <= 1'b0;
                            status_data_nack <= 1'b0;
                        end
                    end

                    ADDR_STATUS: begin
                        // Write-1-to-Clear (W1C) for sticky status bits
                        if (pwdata[1]) status_done      <= 1'b0;
                        if (pwdata[2]) status_error     <= 1'b0;
                        if (pwdata[3]) status_addr_nack <= 1'b0;
                        if (pwdata[4]) status_data_nack <= 1'b0;
                    end

                    ADDR_SLV_ADDR: begin
                        slv_addr_reg <= pwdata[7:0];
                    end

                    ADDR_TX_DATA: begin
                        tx_data_reg <= pwdata[7:0];
                    end

                    ADDR_CLK_CFG: begin
                        low_half_cycles  <= pwdata[15:0];
                        high_half_cycles <= pwdata[31:16];
                    end

                    default: begin
                        // Read-only or unmapped addresses ignore writes
                    end
                endcase
            end
        end
    end

    // Combinational APB Read Multiplexer
    always @(*) begin
        prdata = 32'd0;
        if (psel && !pwrite) begin
            case (paddr)
                ADDR_CTRL: begin
                    prdata = {25'd0, ctrl_reg};
                end
                ADDR_STATUS: begin
                    prdata = {
                        20'd0,
                        fsm_state,
                        1'b0,
                        fsm_bus_hold,
                        ack_rx_bit,
                        status_data_nack,
                        status_addr_nack,
                        status_error,
                        status_done,
                        fsm_busy
                    };
                end
                ADDR_SLV_ADDR: begin
                    prdata = {24'd0, slv_addr_reg};
                end
                ADDR_TX_DATA: begin
                    prdata = {24'd0, tx_data_reg};
                end
                ADDR_RX_DATA: begin
                    prdata = {24'd0, rx_data_reg};
                end
                ADDR_CLK_CFG: begin
                    prdata = {high_half_cycles, low_half_cycles};
                end
                default: begin
                    prdata = 32'd0;
                end
            endcase
        end
    end

endmodule
