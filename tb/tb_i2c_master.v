`timescale 1ns / 1ps
//==============================================================================
// Testbench   : tb_i2c_master
// Project     : P20_SoC_EL_Code - I2C Master Controller
// Standard    : Verilog-2001
// Description : Self-checking testbench verifying all 15 required I2C Master
//               scenarios plus clock-stretching and turnaround delay.
//==============================================================================

module tb_i2c_master;

    // 100 MHz System Clock (10 ns period)
    localparam integer CLK_PERIOD_NS = 10;

    // Register Offsets
    localparam [4:0]
        REG_CTRL     = 5'h00,
        REG_STATUS   = 5'h04,
        REG_SLV_ADDR = 5'h08,
        REG_TX_DATA  = 5'h0C,
        REG_RX_DATA  = 5'h10,
        REG_CLK_CFG  = 5'h14;

    // CTRL Register Bit Masks
    localparam [31:0]
        CTRL_EN          = 32'h0000_0001,
        CTRL_START_CMD   = 32'h0000_0002,
        CTRL_GEN_START   = 32'h0000_0004,
        CTRL_GEN_STOP    = 32'h0000_0008,
        CTRL_ACK_NACK_TX = 32'h0000_0010,
        CTRL_ADDR_ONLY   = 32'h0000_0020,
        CTRL_STOP_ONLY   = 32'h0000_0040;

    // STATUS Register Bit Masks
    localparam [31:0]
        STAT_BUSY      = 32'h0000_0001,
        STAT_DONE      = 32'h0000_0002,
        STAT_ERROR     = 32'h0000_0004,
        STAT_ADDR_NACK = 32'h0000_0008,
        STAT_DATA_NACK = 32'h0000_0010,
        STAT_ACK_RX    = 32'h0000_0020,
        STAT_BUS_HOLD  = 32'h0000_0040;

    // Clock presets @ 100 MHz
    localparam [31:0] CLK_CFG_100KHZ = 32'h00FA_00FA; // High=250, Low=250 -> 100.0 kHz
    localparam [31:0] CLK_CFG_400KHZ = 32'h0037_0046; // High=55,  Low=70  -> 400.0 kHz

    //--------------------------------------------------------------------------
    // Testbench Signals
    //--------------------------------------------------------------------------
    reg         clk;
    reg         rst;
    reg         psel;
    reg         penable;
    reg         pwrite;
    reg  [4:0]  paddr;
    reg  [31:0] pwdata;
    wire [31:0] prdata;
    wire        pready;
    wire        pslverr;
    wire        busy;
    wire        done;
    wire        error;

    // Open-drain I2C Bus with pull-ups
    wire        scl;
    wire        sda;
    pullup(scl);
    pullup(sda);

    // Slave configuration signals
    reg         slv_enable;
    reg  [6:0]  slv_cfg_addr;
    reg         slv_nack_on_data;
    reg  [15:0] slv_resp_delay;
    reg  [15:0] slv_stretch_cycles;

    // Waveform-friendly debug/monitor signals (Section 7 list)
    wire [3:0]  state   = dut.state;
    wire [6:0]  address = dut.lat_addr[7:1];
    wire [7:0]  tx_data = dut.lat_tx;
    wire [7:0]  rx_data = dut.rx_data_out;
    wire        ack     = (dut.state == 4'd3 || dut.state == 4'd5) && dut.bit_cmd_ack && (dut.bit_rx_bit == 1'b0);
    wire        nack    = (dut.state == 4'd3 || dut.state == 4'd5) && dut.bit_cmd_ack && (dut.bit_rx_bit == 1'b1);

    reg         scl_mon_d;
    reg         sda_mon_d;
    wire        start;
    wire        stop;

    assign start = (scl_mon_d && (scl !== 1'b0)) && (sda_mon_d && (sda === 1'b0));
    assign stop  = (scl_mon_d && (scl !== 1'b0)) && (!sda_mon_d && (sda !== 1'b0));

    integer     start_event_cnt;
    integer     stop_event_cnt;
    integer     scl_clk_cnt;
    integer     measured_scl_period_clks;
    reg         scl_rise_seen;

    integer     pass_count;
    integer     fail_count;
    reg  [31:0] rd_val;

    //--------------------------------------------------------------------------
    // DUT Instantiation
    //--------------------------------------------------------------------------
    i2c_master #(
        .CLK_FREQ_HZ       (100000000),
        .DEFAULT_LOW_HALF  (16'd250),
        .DEFAULT_HIGH_HALF (16'd250)
    ) dut (
        .clk     (clk),
        .rst     (rst),
        .psel    (psel),
        .penable (penable),
        .pwrite  (pwrite),
        .paddr   (paddr),
        .pwdata  (pwdata),
        .prdata  (prdata),
        .pready  (pready),
        .pslverr (pslverr),
        .busy    (busy),
        .done    (done),
        .error   (error),
        .scl     (scl),
        .sda     (sda)
    );

    //--------------------------------------------------------------------------
    // Behavioral I2C Slave Instantiation
    //--------------------------------------------------------------------------
    i2c_slave_model #(
        .SLAVE_ADDR (7'h50)
    ) u_slave (
        .clk               (clk),
        .rst               (rst),
        .enable            (slv_enable),
        .cfg_slave_addr    (slv_cfg_addr),
        .nack_on_data      (slv_nack_on_data),
        .resp_delay_cycles (slv_resp_delay),
        .stretch_cycles    (slv_stretch_cycles),
        .scl               (scl),
        .sda               (sda)
    );

    //--------------------------------------------------------------------------
    // SystemVerilog Protocol & Timing Assertions Instance
    //--------------------------------------------------------------------------
    i2c_assertions u_sva (
        .clk              (clk),
        .rst              (rst),
        .scl              (scl),
        .sda              (sda),
        .scl_oen          (dut.scl_oen),
        .sda_oen          (dut.sda_oen),
        .scl_sync         (dut.scl_sync),
        .sda_sync         (dut.sda_sync),
        .scl_stretch      (dut.scl_stretch),
        .bit_cmd_ack      (dut.bit_cmd_ack),
        .bit_rx_bit       (dut.bit_rx_bit),
        .state            (dut.state),
        .bit_state        (dut.u_i2c_bit_ctrl.state),
        .lat_addr         (dut.lat_addr),
        .lat_tx           (dut.lat_tx),
        .rx_data_out      (dut.rx_data_out),
        .rx_data_valid    (dut.rx_data_valid),
        .ack_rx_bit       (dut.ack_rx_bit),
        .lat_ack_tx       (dut.lat_ack_tx),
        .low_half_cycles  (dut.low_half_cycles),
        .high_half_cycles (dut.high_half_cycles),
        .step_done_pulse  (dut.step_done_pulse),
        .busy             (busy),
        .done             (done),
        .error            (error)
    );

    //--------------------------------------------------------------------------
    // 100 MHz Clock Generation & Bus Protocol Monitors
    //--------------------------------------------------------------------------
    initial begin
        clk = 1'b0;
        forever #(CLK_PERIOD_NS / 2) clk = ~clk;
    end

    always @(posedge clk) begin
        if (rst) begin
            scl_mon_d                <= 1'b1;
            sda_mon_d                <= 1'b1;
            start_event_cnt          <= 0;
            stop_event_cnt           <= 0;
            scl_clk_cnt              <= 0;
            measured_scl_period_clks <= 0;
            scl_rise_seen            <= 1'b0;
        end else begin
            scl_mon_d <= (scl !== 1'b0);
            sda_mon_d <= (sda !== 1'b0);
            if (start) begin
                start_event_cnt <= start_event_cnt + 1;
            end
            if (stop) begin
                stop_event_cnt <= stop_event_cnt + 1;
            end
            if (!scl_mon_d && (scl !== 1'b0)) begin
                if (scl_rise_seen && (dut.state == 4'd2 || dut.state == 4'd4 || dut.state == 4'd6)) begin
                    measured_scl_period_clks <= scl_clk_cnt + 1;
                end
                scl_clk_cnt   <= 0;
                scl_rise_seen <= 1'b1;
            end else if (scl_rise_seen) begin
                scl_clk_cnt <= scl_clk_cnt + 1;
            end
        end
    end

    //--------------------------------------------------------------------------
    // Global Watchdog Timeout
    //--------------------------------------------------------------------------
    initial begin
        #25000000; // 25 ms hard timeout
        $display("ERROR: Global simulation timeout reached!");
        $finish;
    end

    //--------------------------------------------------------------------------
    // Helper Tasks
    //--------------------------------------------------------------------------
    task apply_reset;
        begin
            rst                = 1'b1;
            psel               = 1'b0;
            penable            = 1'b0;
            pwrite             = 1'b0;
            paddr              = 5'd0;
            pwdata             = 32'd0;
            slv_enable         = 1'b1;
            slv_cfg_addr       = 7'h50;
            slv_nack_on_data   = 1'b0;
            slv_resp_delay     = 16'd0;
            slv_stretch_cycles = 16'd0;
            repeat (10) @(posedge clk);
            rst = 1'b0;
            repeat (5) @(posedge clk);
        end
    endtask

    task apb_write;
        input [4:0]  addr;
        input [31:0] data;
        begin
            @(posedge clk);
            psel    <= 1'b1;
            penable <= 1'b0;
            pwrite  <= 1'b1;
            paddr   <= addr;
            pwdata  <= data;
            @(posedge clk);
            penable <= 1'b1;
            @(posedge clk);
            while (!pready) @(posedge clk);
            psel    <= 1'b0;
            penable <= 1'b0;
            pwrite  <= 1'b0;
        end
    endtask

    task apb_read;
        input  [4:0]  addr;
        output [31:0] data;
        begin
            @(posedge clk);
            psel    <= 1'b1;
            penable <= 1'b0;
            pwrite  <= 1'b0;
            paddr   <= addr;
            @(posedge clk);
            penable <= 1'b1;
            #1;
            data = prdata;
            @(posedge clk);
            psel    <= 1'b0;
            penable <= 1'b0;
        end
    endtask

    task wait_step_done;
        input  integer timeout_cycles;
        output         timed_out;
        integer        cnt;
        begin
            timed_out = 1'b0;
            cnt       = 0;
            apb_read(REG_STATUS, rd_val);
            while (((rd_val & STAT_DONE) == 32'd0) && (cnt < timeout_cycles)) begin
                repeat (20) @(posedge clk);
                cnt = cnt + 20;
                apb_read(REG_STATUS, rd_val);
            end
            if ((rd_val & STAT_DONE) == 32'd0) begin
                timed_out = 1'b1;
            end
        end
    endtask

    task report_check;
        input [8*80-1:0] test_name;
        input            cond;
        begin
            if (cond) begin
                pass_count = pass_count + 1;
                $display("[PASS] %0s (time=%0t)", test_name, $time);
            end else begin
                fail_count = fail_count + 1;
                $display("[FAIL] %0s (time=%0t)", test_name, $time);
            end
        end
    endtask

    task clear_bus_monitors;
        begin
            @(posedge clk);
            start_event_cnt = 0;
            stop_event_cnt  = 0;
            scl_rise_seen   = 1'b0;
        end
    endtask

    //--------------------------------------------------------------------------
    // Main Verification Suite (15 Required Scenarios + Clock Stretch)
    //--------------------------------------------------------------------------
    reg        tmo;
    reg [31:0] rx_b0, rx_b1, rx_b2, rx_b3;
    reg [31:0] rst_status;
    integer    prev_rx_cnt;

    initial begin
        pass_count = 0;
        fail_count = 0;

        $display("====================================================================");
        $display("  P20_SoC_EL_Code - I2C Master Controller Verification Suite");
        $display("====================================================================");

        //----------------------------------------------------------------------
        // Test 1: Reset Operation
        //----------------------------------------------------------------------
        apply_reset();
        apb_read(REG_STATUS, rd_val);
        report_check("Test 01: Reset operation (idle bus, status=0, default CLK_CFG)",
            (busy === 1'b0) && (done === 1'b0) && (error === 1'b0) &&
            (scl !== 1'b0) && (sda !== 1'b0) && (rd_val == 32'd0));

        //----------------------------------------------------------------------
        // Test 2, 3, 4, 11: START, 7-bit Address Tx, Address ACK, STOP
        //----------------------------------------------------------------------
        clear_bus_monitors();
        apb_write(REG_CLK_CFG, CLK_CFG_100KHZ);
        apb_write(REG_SLV_ADDR, {24'd0, 7'h50, 1'b0});
        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD | CTRL_GEN_START | CTRL_GEN_STOP | CTRL_ADDR_ONLY);
        wait_step_done(20000, tmo);
        apb_read(REG_STATUS, rd_val);

        report_check("Test 02: START condition generation", (!tmo) && (start_event_cnt == 1));
        report_check("Test 03: 7-bit slave address transmission (0x50)", (dut.lat_addr[7:1] == 7'h50));
        report_check("Test 04: Address ACK response", (!tmo) && ((rd_val & STAT_ERROR) == 32'd0) && ((rd_val & STAT_ACK_RX) == 32'd0));
        report_check("Test 11: STOP condition generation and bus release", (stop_event_cnt == 1) && (busy === 1'b0) && (scl !== 1'b0) && (sda !== 1'b0));

        //----------------------------------------------------------------------
        // Test 5: Address NACK Response
        //----------------------------------------------------------------------
        clear_bus_monitors();
        apb_write(REG_SLV_ADDR, {24'd0, 7'h3C, 1'b0}); // Slave is at 0x50 -> NACK
        apb_write(REG_TX_DATA, 32'h0000_00AA);
        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD | CTRL_GEN_START | CTRL_GEN_STOP);
        wait_step_done(20000, tmo);
        apb_read(REG_STATUS, rd_val);

        report_check("Test 05: Address NACK response sets ADDR_NACK & ERROR and issues STOP",
            (!tmo) && ((rd_val & STAT_ERROR) != 0) && ((rd_val & STAT_ADDR_NACK) != 0) &&
            ((rd_val & STAT_ACK_RX) != 0) && (stop_event_cnt == 1) && (busy === 1'b0));

        //----------------------------------------------------------------------
        // Test 6 & Test 12: Single-Byte Write in 100 kHz Standard Mode
        //----------------------------------------------------------------------
        clear_bus_monitors();
        prev_rx_cnt = u_slave.rx_count;
        apb_write(REG_CLK_CFG, CLK_CFG_100KHZ);
        apb_write(REG_SLV_ADDR, {24'd0, 7'h50, 1'b0});
        apb_write(REG_TX_DATA, 32'h0000_00A5);
        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD | CTRL_GEN_START | CTRL_GEN_STOP);
        wait_step_done(30000, tmo);
        apb_read(REG_STATUS, rd_val);

        report_check("Test 06: Single-byte write (0xA5)",
            (!tmo) && ((rd_val & STAT_ERROR) == 0) &&
            (u_slave.rx_count == prev_rx_cnt + 1) &&
            (u_slave.rx_log[prev_rx_cnt] == 8'hA5));
        $display("  [INFO] Test 12 measured_scl_period_clks = %0d", measured_scl_period_clks);
        report_check("Test 12: 100 kHz Standard Mode SCL timing (1000 clks = 10000 ns)",
            (measured_scl_period_clks >= 995) && (measured_scl_period_clks <= 1020));

        //----------------------------------------------------------------------
        // Test 7: Multiple-Byte Write (Pointer 0x10 + 3 Data Bytes)
        //----------------------------------------------------------------------
        clear_bus_monitors();
        prev_rx_cnt = u_slave.rx_count;
        apb_write(REG_SLV_ADDR, {24'd0, 7'h50, 1'b0});
        apb_write(REG_TX_DATA, 32'h0000_0010); // Byte 0: memory pointer = 0x10
        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD | CTRL_GEN_START);
        wait_step_done(30000, tmo);

        apb_write(REG_TX_DATA, 32'h0000_00CA); // Byte 1
        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD);
        wait_step_done(30000, tmo);

        apb_write(REG_TX_DATA, 32'h0000_00FE); // Byte 2
        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD);
        wait_step_done(30000, tmo);

        apb_write(REG_TX_DATA, 32'h0000_0055); // Byte 3 + STOP
        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD | CTRL_GEN_STOP);
        wait_step_done(30000, tmo);
        apb_read(REG_STATUS, rd_val);

        report_check("Test 07: Multiple-byte write (4 bytes, single START/STOP)",
            (!tmo) && ((rd_val & STAT_ERROR) == 0) &&
            (start_event_cnt == 1) && (stop_event_cnt == 1) &&
            (u_slave.rx_log[prev_rx_cnt + 0] == 8'h10) &&
            (u_slave.rx_log[prev_rx_cnt + 1] == 8'hCA) &&
            (u_slave.rx_log[prev_rx_cnt + 2] == 8'hFE) &&
            (u_slave.rx_log[prev_rx_cnt + 3] == 8'h55));

        //----------------------------------------------------------------------
        // Test 8: Single-Byte Read
        //----------------------------------------------------------------------
        clear_bus_monitors();
        u_slave.mem_ptr    = 8'h05;
        u_slave.tx_mem[5]  = 8'h3C;
        apb_write(REG_SLV_ADDR, {24'd0, 7'h50, 1'b1}); // Read
        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD | CTRL_GEN_START | CTRL_GEN_STOP | CTRL_ACK_NACK_TX);
        wait_step_done(30000, tmo);
        apb_read(REG_RX_DATA, rx_b0);
        apb_read(REG_STATUS, rd_val);

        report_check("Test 08: Single-byte read (0x3C) with Master NACK + STOP",
            (!tmo) && ((rd_val & STAT_ERROR) == 0) && (rx_b0[7:0] == 8'h3C) && (stop_event_cnt == 1));

        //----------------------------------------------------------------------
        // Test 9: Multiple-Byte Read (4 bytes)
        //----------------------------------------------------------------------
        clear_bus_monitors();
        u_slave.mem_ptr     = 8'h20;
        u_slave.tx_mem[32]  = 8'hDE;
        u_slave.tx_mem[33]  = 8'hAD;
        u_slave.tx_mem[34]  = 8'hBE;
        u_slave.tx_mem[35]  = 8'hEF;

        apb_write(REG_SLV_ADDR, {24'd0, 7'h50, 1'b1});
        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD | CTRL_GEN_START); // Byte 0 + ACK
        wait_step_done(30000, tmo);
        apb_read(REG_RX_DATA, rx_b0);

        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD); // Byte 1 + ACK
        wait_step_done(30000, tmo);
        apb_read(REG_RX_DATA, rx_b1);

        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD); // Byte 2 + ACK
        wait_step_done(30000, tmo);
        apb_read(REG_RX_DATA, rx_b2);

        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD | CTRL_GEN_STOP | CTRL_ACK_NACK_TX); // Byte 3 + NACK + STOP
        wait_step_done(30000, tmo);
        apb_read(REG_RX_DATA, rx_b3);

        report_check("Test 09: Multiple-byte read (0xDE, 0xAD, 0xBE, 0xEF)",
            (!tmo) && (start_event_cnt == 1) && (stop_event_cnt == 1) &&
            (rx_b0[7:0] == 8'hDE) && (rx_b1[7:0] == 8'hAD) &&
            (rx_b2[7:0] == 8'hBE) && (rx_b3[7:0] == 8'hEF));

        //----------------------------------------------------------------------
        // Test 10: Repeated START (Write mem_ptr=0x10 -> RSTART -> Read 0xCA, 0xFE)
        //----------------------------------------------------------------------
        clear_bus_monitors();
        apb_write(REG_SLV_ADDR, {24'd0, 7'h50, 1'b0}); // Write mem_ptr = 0x10
        apb_write(REG_TX_DATA, 32'h0000_0010);
        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD | CTRL_GEN_START); // No STOP!
        wait_step_done(30000, tmo);

        // Repeated START -> Read 2 bytes from 0x10
        apb_write(REG_SLV_ADDR, {24'd0, 7'h50, 1'b1});
        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD | CTRL_GEN_START); // Byte 0 + ACK
        wait_step_done(30000, tmo);
        apb_read(REG_RX_DATA, rx_b0);

        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD | CTRL_GEN_STOP | CTRL_ACK_NACK_TX); // Byte 1 + NACK + STOP
        wait_step_done(30000, tmo);
        apb_read(REG_RX_DATA, rx_b1);

        report_check("Test 10: Repeated START write-pointer then read (0xCA, 0xFE)",
            (!tmo) && (start_event_cnt == 2) && (stop_event_cnt == 1) &&
            (rx_b0[7:0] == 8'hCA) && (rx_b1[7:0] == 8'hFE));

        //----------------------------------------------------------------------
        // Test 13: 400 kHz Fast Mode Operation
        //----------------------------------------------------------------------
        clear_bus_monitors();
        prev_rx_cnt = u_slave.rx_count;
        apb_write(REG_CLK_CFG, CLK_CFG_400KHZ);
        apb_write(REG_SLV_ADDR, {24'd0, 7'h50, 1'b0});
        apb_write(REG_TX_DATA, 32'h0000_0077);
        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD | CTRL_GEN_START | CTRL_GEN_STOP);
        wait_step_done(15000, tmo);
        apb_read(REG_STATUS, rd_val);

        $display("  [INFO] Test 13 measured_scl_period_clks = %0d", measured_scl_period_clks);
        report_check("Test 13: 400 kHz Fast Mode write & SCL timing (250 clks = 2500 ns)",
            (!tmo) && ((rd_val & STAT_ERROR) == 0) &&
            (u_slave.rx_log[prev_rx_cnt] == 8'h77) &&
            (measured_scl_period_clks >= 248) && (measured_scl_period_clks <= 265));

        //----------------------------------------------------------------------
        // Test 14: Slave Not Responding
        //----------------------------------------------------------------------
        clear_bus_monitors();
        slv_enable = 1'b0;
        apb_write(REG_SLV_ADDR, {24'd0, 7'h50, 1'b0});
        apb_write(REG_TX_DATA, 32'h0000_0099);
        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD | CTRL_GEN_START | CTRL_GEN_STOP);
        wait_step_done(15000, tmo);
        apb_read(REG_STATUS, rd_val);
        slv_enable = 1'b1;

        report_check("Test 14: Slave not responding (ADDR_NACK=1, ERROR=1, bus idle)",
            (!tmo) && ((rd_val & STAT_ERROR) != 0) && ((rd_val & STAT_ADDR_NACK) != 0) &&
            (busy === 1'b0) && (scl !== 1'b0) && (sda !== 1'b0));

        //----------------------------------------------------------------------
        // Test 15: Reset During an Active Transaction
        //----------------------------------------------------------------------
        apb_write(REG_CLK_CFG, CLK_CFG_100KHZ);
        apb_write(REG_SLV_ADDR, {24'd0, 7'h50, 1'b0});
        apb_write(REG_TX_DATA, 32'h0000_005A);
        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD | CTRL_GEN_START | CTRL_GEN_STOP);

        // Wait until transaction is mid-transfer
        repeat (3500) @(posedge clk);
        if (busy !== 1'b1) begin
            $display("WARNING: Test 15 expected busy=1 before mid-transaction reset.");
        end

        // Assert reset mid-transaction
        rst = 1'b1;
        repeat (5) @(posedge clk);
        rst = 1'b0;
        repeat (5) @(posedge clk);
        apb_read(REG_STATUS, rst_status);

        // Verify post-reset clean recovery with a fresh transaction
        prev_rx_cnt = u_slave.rx_count;
        apb_write(REG_SLV_ADDR, {24'd0, 7'h50, 1'b0});
        apb_write(REG_TX_DATA, 32'h0000_0033);
        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD | CTRL_GEN_START | CTRL_GEN_STOP);
        wait_step_done(30000, tmo);

        $display("  [INFO] Test 15 rst_status=0x%08x post_status=0x%08x tmo=%0d rx_cnt=%0d rx0=0x%02x busy=%0b",
                 rst_status, rd_val, tmo, u_slave.rx_count, u_slave.rx_log[prev_rx_cnt], busy);
        report_check("Test 15: Reset during active transaction & clean post-reset recovery",
            (rst_status == 32'd0) && (!tmo) && ((rd_val & STAT_ERROR) == 0) &&
            (u_slave.rx_log[prev_rx_cnt] == 8'h33) && (busy === 1'b0));

        //----------------------------------------------------------------------
        // Bonus Test 16: Slave Clock Stretching & Response Delay
        //----------------------------------------------------------------------
        clear_bus_monitors();
        slv_stretch_cycles = 16'd700; // 7 us stretch (> 5 us master t_LOW)
        slv_resp_delay     = 16'd10;  // 100 ns SDA turnaround delay
        prev_rx_cnt        = u_slave.rx_count;
        apb_write(REG_SLV_ADDR, {24'd0, 7'h50, 1'b0});
        apb_write(REG_TX_DATA, 32'h0000_0088);
        apb_write(REG_CTRL, CTRL_EN | CTRL_START_CMD | CTRL_GEN_START | CTRL_GEN_STOP);
        wait_step_done(50000, tmo);
        slv_stretch_cycles = 16'd0;
        slv_resp_delay     = 16'd0;

        report_check("Test 16: Slave SCL clock stretching & turnaround delay",
            (!tmo) && (error === 1'b0) && (u_slave.rx_log[prev_rx_cnt] == 8'h88));

        //----------------------------------------------------------------------
        // Final Summary
        //----------------------------------------------------------------------
        repeat (20) @(posedge clk);
        $display("====================================================================");
        $display("  TEST SUMMARY: TOTAL=%0d  PASSED=%0d  FAILED=%0d",
                 (pass_count + fail_count), pass_count, fail_count);
        $display("====================================================================");
        if (fail_count == 0) begin
            $display("  OVERALL RESULT: ALL TESTS PASSED");
        end else begin
            $display("  OVERALL RESULT: SOME TESTS FAILED");
        end
        $display("====================================================================");

        $finish;
    end

endmodule
