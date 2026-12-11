`timescale 1ns / 1ps
//==============================================================================
// Module      : i2c_master
// Project     : P20_SoC_EL_Code - I2C Master Controller
// Standard    : Verilog-2001 (Synthesizable)
// Description : Top-level I2C Master Controller integrating the APB-style host
//               register interface, programmable clock generator, bit-level
//               controller, and transaction-level FSM.
//==============================================================================

module i2c_master #(
    parameter integer CLK_FREQ_HZ       = 100000000,
    parameter [15:0]  DEFAULT_LOW_HALF  = 16'd250,
    parameter [15:0]  DEFAULT_HIGH_HALF = 16'd250
)(
    input  wire        clk,
    input  wire        rst,

    // APB-style Host Register Interface
    input  wire        psel,
    input  wire        penable,
    input  wire        pwrite,
    input  wire [4:0]  paddr,
    input  wire [31:0] pwdata,
    output wire [31:0] prdata,
    output wire        pready,
    output wire        pslverr,

    // Top-level Status Signals
    output wire        busy,
    output wire        done,
    output wire        error,

    // Open-drain I2C Bus
    inout  wire        scl,
    inout  wire        sda
);

    // Transaction FSM state encoding
    localparam [3:0]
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

    // Bit-controller command encoding
    localparam [2:0]
        CMD_NOP   = 3'd0,
        CMD_START = 3'd1,
        CMD_STOP  = 3'd2,
        CMD_WRITE = 3'd3,
        CMD_READ  = 3'd4;

    // Host interface interconnects
    wire        ctrl_en;
    wire        start_pulse;
    wire        ctrl_gen_start;
    wire        ctrl_gen_stop;
    wire        ctrl_ack_nack_tx;
    wire        ctrl_addr_only;
    wire        ctrl_stop_only;
    wire [7:0]  slv_addr_reg;
    wire [7:0]  tx_data_reg;
    wire [15:0] low_half_cycles;
    wire [15:0] high_half_cycles;

    // Clock generator <-> Bit controller interconnects
    wire        timer_en;
    wire        timer_load;
    wire        high_phase;
    wire        hold;
    wire        quarter_tick;

    // Bit controller <-> Master FSM interconnects
    reg         bit_cmd_valid;
    reg  [2:0]  bit_cmd;
    reg         bit_tx_bit;
    wire        bit_cmd_ack;
    wire        bit_rx_bit;
    wire        scl_oen;
    wire        sda_oen;
    wire        scl_sync;
    wire        sda_sync;
    wire        scl_stretch;
    wire        bit_bus_busy;

    // Open-drain I2C physical bus assignments (never drive logic HIGH)
    wire scl_in;
    wire sda_in;
    assign scl    = (scl_oen == 1'b0) ? 1'b0 : 1'bz;
    assign sda    = (sda_oen == 1'b0) ? 1'b0 : 1'bz;
    assign scl_in = scl;
    assign sda_in = sda;

    // Transaction FSM registers
    reg [3:0] state;
    reg [2:0] bit_cnt;
    reg [7:0] shreg;
    reg [7:0] lat_addr;
    reg [7:0] lat_tx;
    reg       lat_stop;
    reg       lat_ack_tx;
    reg       lat_addr_only;
    reg       ack_rx_bit;
    reg [7:0] rx_data_out;
    reg       rx_data_valid;
    reg       step_done_pulse;
    reg       addr_nack_pulse;
    reg       data_nack_pulse;

    wire fsm_bus_hold;
    assign fsm_bus_hold = (state == ST_HOLD);
    assign busy         = (state != ST_IDLE);

    //--------------------------------------------------------------------------
    // Transaction-level Master FSM
    //--------------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            state           <= ST_IDLE;
            bit_cmd_valid   <= 1'b0;
            bit_cmd         <= CMD_NOP;
            bit_tx_bit      <= 1'b1;
            bit_cnt         <= 3'd7;
            shreg           <= 8'd0;
            lat_addr        <= 8'd0;
            lat_tx          <= 8'd0;
            lat_stop        <= 1'b0;
            lat_ack_tx      <= 1'b0;
            lat_addr_only   <= 1'b0;
            ack_rx_bit      <= 1'b0;
            rx_data_out     <= 8'd0;
            rx_data_valid   <= 1'b0;
            step_done_pulse <= 1'b0;
            addr_nack_pulse <= 1'b0;
            data_nack_pulse <= 1'b0;
        end else begin
            // Default 1-cycle pulses
            bit_cmd_valid   <= 1'b0;
            rx_data_valid   <= 1'b0;
            step_done_pulse <= 1'b0;
            addr_nack_pulse <= 1'b0;
            data_nack_pulse <= 1'b0;

            case (state)
                ST_IDLE: begin
                    if (ctrl_en && start_pulse) begin
                        lat_addr      <= slv_addr_reg;
                        lat_tx        <= tx_data_reg;
                        lat_stop      <= ctrl_gen_stop;
                        lat_ack_tx    <= ctrl_ack_nack_tx;
                        lat_addr_only <= ctrl_addr_only;

                        if (ctrl_stop_only) begin
                            step_done_pulse <= 1'b1;
                            state           <= ST_IDLE;
                        end else if (ctrl_gen_start) begin
                            bit_cmd_valid <= 1'b1;
                            bit_cmd       <= CMD_START;
                            state         <= ST_START;
                        end else begin
                            // Cannot transfer data from IDLE without START
                            step_done_pulse <= 1'b1;
                            state           <= ST_IDLE;
                        end
                    end
                end

                ST_START: begin
                    if (bit_cmd_ack) begin
                        shreg         <= lat_addr;
                        bit_cnt       <= 3'd7;
                        bit_cmd_valid <= 1'b1;
                        bit_cmd       <= CMD_WRITE;
                        bit_tx_bit    <= lat_addr[7];
                        state         <= ST_ADDR;
                    end
                end

                ST_ADDR: begin
                    if (bit_cmd_ack) begin
                        if (bit_cnt == 3'd0) begin
                            bit_cmd_valid <= 1'b1;
                            bit_cmd       <= CMD_READ;
                            state         <= ST_ADDR_ACK;
                        end else begin
                            bit_cnt       <= bit_cnt - 3'd1;
                            bit_cmd_valid <= 1'b1;
                            bit_cmd       <= CMD_WRITE;
                            bit_tx_bit    <= shreg[bit_cnt - 3'd1];
                        end
                    end
                end

                ST_ADDR_ACK: begin
                    if (bit_cmd_ack) begin
                        ack_rx_bit <= bit_rx_bit;
                        if (bit_rx_bit == 1'b1) begin
                            // Address NACK received
                            addr_nack_pulse <= 1'b1;
                            bit_cmd_valid   <= 1'b1;
                            bit_cmd         <= CMD_STOP;
                            state           <= ST_STOP;
                        end else if (lat_addr_only) begin
                            if (lat_stop) begin
                                bit_cmd_valid <= 1'b1;
                                bit_cmd       <= CMD_STOP;
                                state         <= ST_STOP;
                            end else begin
                                step_done_pulse <= 1'b1;
                                state           <= ST_HOLD;
                            end
                        end else if (lat_addr[0] == 1'b0) begin
                            // Write direction
                            shreg         <= lat_tx;
                            bit_cnt       <= 3'd7;
                            bit_cmd_valid <= 1'b1;
                            bit_cmd       <= CMD_WRITE;
                            bit_tx_bit    <= lat_tx[7];
                            state         <= ST_WRITE;
                        end else begin
                            // Read direction
                            shreg         <= 8'd0;
                            bit_cnt       <= 3'd7;
                            bit_cmd_valid <= 1'b1;
                            bit_cmd       <= CMD_READ;
                            state         <= ST_READ;
                        end
                    end
                end

                ST_WRITE: begin
                    if (bit_cmd_ack) begin
                        if (bit_cnt == 3'd0) begin
                            bit_cmd_valid <= 1'b1;
                            bit_cmd       <= CMD_READ;
                            state         <= ST_WRITE_ACK;
                        end else begin
                            bit_cnt       <= bit_cnt - 3'd1;
                            bit_cmd_valid <= 1'b1;
                            bit_cmd       <= CMD_WRITE;
                            bit_tx_bit    <= shreg[bit_cnt - 3'd1];
                        end
                    end
                end

                ST_WRITE_ACK: begin
                    if (bit_cmd_ack) begin
                        ack_rx_bit <= bit_rx_bit;
                        if (bit_rx_bit == 1'b1) begin
                            // Data NACK received
                            data_nack_pulse <= 1'b1;
                            bit_cmd_valid   <= 1'b1;
                            bit_cmd         <= CMD_STOP;
                            state           <= ST_STOP;
                        end else if (lat_stop) begin
                            bit_cmd_valid <= 1'b1;
                            bit_cmd       <= CMD_STOP;
                            state         <= ST_STOP;
                        end else begin
                            step_done_pulse <= 1'b1;
                            state           <= ST_HOLD;
                        end
                    end
                end

                ST_READ: begin
                    if (bit_cmd_ack) begin
                        shreg[bit_cnt] <= bit_rx_bit;
                        if (bit_cnt == 3'd0) begin
                            rx_data_out   <= {shreg[7:1], bit_rx_bit};
                            rx_data_valid <= 1'b1;
                            bit_cmd_valid <= 1'b1;
                            bit_cmd       <= CMD_WRITE;
                            bit_tx_bit    <= lat_ack_tx;
                            state         <= ST_READ_ACK;
                        end else begin
                            bit_cnt       <= bit_cnt - 3'd1;
                            bit_cmd_valid <= 1'b1;
                            bit_cmd       <= CMD_READ;
                        end
                    end
                end

                ST_READ_ACK: begin
                    if (bit_cmd_ack) begin
                        if (lat_stop) begin
                            bit_cmd_valid <= 1'b1;
                            bit_cmd       <= CMD_STOP;
                            state         <= ST_STOP;
                        end else begin
                            step_done_pulse <= 1'b1;
                            state           <= ST_HOLD;
                        end
                    end
                end

                ST_HOLD: begin
                    // Bus held with SCL=0 awaiting next byte, Repeated START, or STOP
                    if (ctrl_en && start_pulse) begin
                        lat_tx        <= tx_data_reg;
                        lat_stop      <= ctrl_gen_stop;
                        lat_ack_tx    <= ctrl_ack_nack_tx;
                        lat_addr_only <= ctrl_addr_only;

                        if (ctrl_stop_only) begin
                            bit_cmd_valid <= 1'b1;
                            bit_cmd       <= CMD_STOP;
                            state         <= ST_STOP;
                        end else if (ctrl_gen_start) begin
                            // Repeated START updates target address and R/W direction
                            lat_addr      <= slv_addr_reg;
                            bit_cmd_valid <= 1'b1;
                            bit_cmd       <= CMD_START;
                            state         <= ST_START;
                        end else if (lat_addr[0] == 1'b0) begin
                            // Continue multi-byte write
                            shreg         <= tx_data_reg;
                            bit_cnt       <= 3'd7;
                            bit_cmd_valid <= 1'b1;
                            bit_cmd       <= CMD_WRITE;
                            bit_tx_bit    <= tx_data_reg[7];
                            state         <= ST_WRITE;
                        end else begin
                            // Continue multi-byte read
                            shreg         <= 8'd0;
                            bit_cnt       <= 3'd7;
                            bit_cmd_valid <= 1'b1;
                            bit_cmd       <= CMD_READ;
                            state         <= ST_READ;
                        end
                    end
                end

                ST_STOP: begin
                    if (bit_cmd_ack) begin
                        step_done_pulse <= 1'b1;
                        state           <= ST_IDLE;
                    end
                end

                default: begin
                    state <= ST_IDLE;
                end
            endcase
        end
    end

    //--------------------------------------------------------------------------
    // Submodule Instantiations
    //--------------------------------------------------------------------------
    host_reg_if #(
        .DEFAULT_LOW_HALF  (DEFAULT_LOW_HALF),
        .DEFAULT_HIGH_HALF (DEFAULT_HIGH_HALF)
    ) u_host_reg_if (
        .clk              (clk),
        .rst              (rst),
        .psel             (psel),
        .penable          (penable),
        .pwrite           (pwrite),
        .paddr            (paddr),
        .pwdata           (pwdata),
        .prdata           (prdata),
        .pready           (pready),
        .pslverr          (pslverr),
        .ctrl_en          (ctrl_en),
        .start_pulse      (start_pulse),
        .ctrl_gen_start   (ctrl_gen_start),
        .ctrl_gen_stop    (ctrl_gen_stop),
        .ctrl_ack_nack_tx (ctrl_ack_nack_tx),
        .ctrl_addr_only   (ctrl_addr_only),
        .ctrl_stop_only   (ctrl_stop_only),
        .slv_addr_reg     (slv_addr_reg),
        .tx_data_reg      (tx_data_reg),
        .low_half_cycles  (low_half_cycles),
        .high_half_cycles (high_half_cycles),
        .fsm_busy         (busy),
        .fsm_bus_hold     (fsm_bus_hold),
        .fsm_state        (state),
        .step_done_pulse  (step_done_pulse),
        .addr_nack_pulse  (addr_nack_pulse),
        .data_nack_pulse  (data_nack_pulse),
        .ack_rx_bit       (ack_rx_bit),
        .rx_data_in       (rx_data_out),
        .rx_data_valid    (rx_data_valid),
        .status_done      (done),
        .status_error     (error)
    );

    i2c_clock_gen #(
        .CLK_FREQ_HZ       (CLK_FREQ_HZ),
        .DEFAULT_LOW_HALF  (DEFAULT_LOW_HALF),
        .DEFAULT_HIGH_HALF (DEFAULT_HIGH_HALF)
    ) u_i2c_clock_gen (
        .clk              (clk),
        .rst              (rst),
        .timer_en         (timer_en),
        .timer_load       (timer_load),
        .high_phase       (high_phase),
        .hold             (hold),
        .low_half_cycles  (low_half_cycles),
        .high_half_cycles (high_half_cycles),
        .quarter_tick     (quarter_tick)
    );

    i2c_bit_ctrl u_i2c_bit_ctrl (
        .clk          (clk),
        .rst          (rst),
        .cmd_valid    (bit_cmd_valid),
        .cmd          (bit_cmd),
        .tx_bit       (bit_tx_bit),
        .scl_in       (scl_in),
        .sda_in       (sda_in),
        .quarter_tick (quarter_tick),
        .timer_en     (timer_en),
        .timer_load   (timer_load),
        .high_phase   (high_phase),
        .hold         (hold),
        .cmd_ack      (bit_cmd_ack),
        .rx_bit       (bit_rx_bit),
        .scl_oen      (scl_oen),
        .sda_oen      (sda_oen),
        .scl_sync     (scl_sync),
        .sda_sync     (sda_sync),
        .scl_stretch  (scl_stretch),
        .bus_busy     (bit_bus_busy)
    );

endmodule
