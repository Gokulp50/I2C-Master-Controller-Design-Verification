# P20_SoC_EL_Code — I2C Master Controller

A complete, modular, synthesizable **I2C Master Controller** implemented in **Verilog-2001**, verified with a self-checking testbench, behavioral I2C slave model, and **SystemVerilog Assertions (SVA)** in **AMD Xilinx Vivado XSim (v2025.2)**, and synthesized for the **Digilent Basys 3 (`XC7A35T-1CPG236C`)** Artix-7 FPGA.

---

## 1. Project Overview & Design Objectives

- **Protocol Compliance:** Implements standard 7-bit I2C Master transactions including `START`, `Repeated START (Sr)`, `WRITE`, `READ`, `ACK`/`NACK` handshaking, `STOP`, open-drain bus signaling, and slave `SCL` clock stretching.
- **Dual-Speed Operation:** Programmable counter-based clock generator supporting **100 kHz Standard Mode** and **400 kHz Fast Mode** from the Basys 3 **100 MHz** onboard clock.
- **Clean SoC Integration:** APB3-style 32-bit memory-mapped register interface (`host_reg_if.v`) with zero-wait-state read/write access, sticky `W1C` status/error reporting, and top-level `busy`/`done`/`error` indicators.
- **Full Vivado Automation:** Reproducible Tcl scripts for project creation, XSim behavioral simulation (with `.wdb`/`.wcfg` waveforms and logs), and Basys 3 synthesis (utilization, timing, and DRC reports).

---

## 2. I2C Protocol Overview

The Inter-Integrated Circuit (I2C) bus is a two-wire, multi-drop, open-drain serial bus comprising **SCL** (Serial Clock) and **SDA** (Serial Data):
- **Open-Drain Signaling:** Devices only pull `SCL` or `SDA` to logic `0` (`1'b0`) or release them to high impedance (`1'bz`), relying on external pull-up resistors (`4.7 kOhm` to `3.3 V`) to pull the bus HIGH.
- **START (`S`) & Repeated START (`Sr`):** High-to-low transition on `SDA` while `SCL` is HIGH.
- **STOP (`P`):** Low-to-high transition on `SDA` while `SCL` is HIGH.
- **Data Validity:** `SDA` must remain stable whenever `SCL` is HIGH (except during `START` and `STOP`).
- **9th-Bit Acknowledge:** Each 8-bit frame (7-bit address + R/W bit, or data byte) is followed by a 1-bit `ACK` (`0`) or `NACK` (`1`) slot.

---

## 3. Basys 3 Hardware Specifications & Vivado Version

| Parameter | Specification |
|---|---|
| **Development Tool** | AMD Xilinx Vivado **v2025.2** (64-bit) |
| **Simulator** | AMD Xilinx Vivado XSim **v2025.2** |
| **Target Board** | Digilent Basys 3 |
| **FPGA Device** | `XC7A35T-1CPG236C` (Artix-7) |
| **System Clock** | `100 MHz` (`W5`, `10.00 ns` period, `LVCMOS33`) |
| **Reset Input** | `btnC` (`U18`, active-high synchronous reset, `LVCMOS33`) |
| **I2C Bus Pins** | `SCL` → `J1` (Pmod `JA1`), `SDA` → `L2` (Pmod `JA2`), `LVCMOS33` |
| **Status LEDs** | `busy` → `U16` (`LD0`), `done` → `E19` (`LD1`), `error` → `U19` (`LD2`) |

> **Hardware Pull-Up Requirement:** External **4.7 kOhm** pull-up resistors to `3.3 V` (`VCC3V3`) must be connected to `JA1` (`SCL`) and `JA2` (`SDA`). Weak internal FPGA pull-ups are enabled in `constraints/basys3.xdc` only as a disconnect fallback.

---

## 4. Module Descriptions & Architecture

See [docs/architecture.md](docs/architecture.md) and [docs/register_map.md](docs/register_map.md) for full FSM, timing, and register details.

| Module | File | Role |
|---|---|---|
| **`i2c_master`** | [rtl/i2c_master.v](rtl/i2c_master.v) | Top-level controller integrating submodules, 10-state transaction FSM (`ST_IDLE`..`ST_STOP`), and open-drain `IOBUF` bus assignments. |
| **`i2c_clock_gen`** | [rtl/i2c_clock_gen.v](rtl/i2c_clock_gen.v) | Synthesizable counter generating quarter-period ticks (`Q0`–`Q3`) with independent `LOW_HALF` and `HIGH_HALF` dividers and stretch hold. |
| **`i2c_bit_ctrl`** | [rtl/i2c_bit_ctrl.v](rtl/i2c_bit_ctrl.v) | Bit-level FSM executing `START`, `Repeated START`, `STOP`, `WRITE`, and `READ`, 2-FF input synchronizers, and `scl_stretch` detection. |
| **`host_reg_if`** | [rtl/host_reg_if.v](rtl/host_reg_if.v) | APB3-style register bank (`CTRL`, `STATUS`, `SLV_ADDR`, `TX_DATA`, `RX_DATA`, `CLK_CFG`). |
| **`i2c_slave_model`** | [tb/i2c_slave_model.v](tb/i2c_slave_model.v) | Behavioral I2C slave with configurable address, enable/disable, 256-byte memory, auto-increment pointer, turnaround delay, and SCL stretching. |
| **`i2c_assertions`** | [tb/assertions.sv](tb/assertions.sv) | SystemVerilog Assertions checking reset, open-drain rules, START/STOP, SDA stability, address/data integrity, ACK/NACK, SCL timing, and completion. |
| **`tb_i2c_master`** | [tb/tb_i2c_master.v](tb/tb_i2c_master.v) | Self-checking Verilog testbench running 16 automated verification scenarios with automatic PASS/FAIL summary. |

---

## 5. Project Directory Structure

```text
P20_SoC_EL_Code/
├── rtl/
│   ├── i2c_master.v
│   ├── i2c_clock_gen.v
│   ├── i2c_bit_ctrl.v
│   └── host_reg_if.v
├── tb/
│   ├── tb_i2c_master.v
│   ├── i2c_slave_model.v
│   └── assertions.sv
├── constraints/
│   └── basys3.xdc
├── scripts/
│   ├── create_project.tcl
│   ├── run_sim.tcl
│   ├── run_synth.tcl
│   └── run_all.tcl
├── sim/
│   ├── logs/
│   │   ├── xvlog.log
│   │   ├── elaborate.log
│   │   ├── simulate.log
│   │   └── vivado_batch.log
│   └── waveforms/
│       ├── i2c_master.wdb
│       └── i2c_master.wcfg
├── reports/
│   ├── utilization_synth.rpt
│   ├── utilization_hierarchical_synth.rpt
│   ├── timing_synth.rpt
│   ├── drc_synth.rpt
│   ├── synth_runme.log
│   └── i2c_master_synth.dcp
├── docs/
│   ├── architecture.md
│   ├── register_map.md
│   └── block_diagram.png
└── README.md
```

---

## 6. How to Run (Vivado 2025.2)

Run from inside `P20_SoC_EL_Code/`:

### Run Simulation Only (XSim)
```bash
vivado -mode batch -source scripts/run_sim.tcl
```

### Run Synthesis Only (Basys 3 `xc7a35tcpg236-1`)
```bash
vivado -mode batch -source scripts/run_synth.tcl
```

### Run Full Flow (Simulation + Synthesis Sequentially)
```bash
vivado -mode batch -source scripts/run_all.tcl
```

### Open Saved Waveforms in Vivado GUI
```bash
vivado -source scripts/create_project.tcl
```
Or open `sim/waveforms/i2c_master.wdb` and load `sim/waveforms/i2c_master.wcfg` in Vivado Simulation Waveform Viewer (`clk`, `rst`, `scl`, `sda`, `state`, `start`, `stop`, `address`, `tx_data`, `rx_data`, `ack`, `nack`, `busy`, `done`, `error`, plus APB bus signals).

---

## 7. Verification Test Cases & Actual Simulation Results

Executed in **AMD Xilinx Vivado XSim v2025.2** (`sim/logs/simulate.log`):

| # | Test Scenario | Observed Result |
|---|---|---|
| 01 | Reset operation (`busy=0`, `done=0`, `error=0`, `STATUS=0x00000000`, bus idle) | **PASS** |
| 02 | START condition generation | **PASS** |
| 03 | 7-bit slave address transmission (`0x50`) | **PASS** |
| 04 | Address ACK response (`ADDR_NACK=0`, `ERROR=0`) | **PASS** |
| 05 | Address NACK response (`0x3C` → `ADDR_NACK=1`, `ERROR=1`, auto-`STOP`) | **PASS** |
| 06 | Single-byte write (`0xA5`) | **PASS** |
| 07 | Multiple-byte write (4 bytes `[0x10, 0xCA, 0xFE, 0x55]` in single START/STOP) | **PASS** |
| 08 | Single-byte read (`0x3C` with Master NACK + `STOP`) | **PASS** |
| 09 | Multiple-byte read (4 bytes `[0xDE, 0xAD, 0xBE, 0xEF]` with ACK then NACK) | **PASS** |
| 10 | Repeated START (`Sr`: write pointer `0x10`, `Sr`, read `0xCA, 0xFE`) | **PASS** |
| 11 | STOP condition generation and bus release | **PASS** |
| 12 | 100 kHz Standard Mode operation (`1005` clk cycles/period = `10.05 us`) | **PASS** |
| 13 | 400 kHz Fast Mode operation (`255` clk cycles/period = `2.55 us`, write `0x77`) | **PASS** |
| 14 | Slave not responding (`slv_enable=0` → `ADDR_NACK=1`, `ERROR=1`, bus released) | **PASS** |
| 15 | Reset during active transaction (`rst` mid-transfer → idle + clean recovery write `0x33`) | **PASS** |
| 16 | Slave SCL clock stretching (`700` cycles = `7.0 us`) & turnaround delay (`10` cycles) | **PASS** |

- **Total Tests:** `16` | **Passed:** `16` | **Failed:** `0`
- **SVA Summary (`assertions.sv`):** `START_OBS=13`, `STOP_OBS=11`, **`ASSERTION_FAILS=0`**

---

## 8. Vivado Synthesis Results (Basys 3 — `xc7a35tcpg236-1`)

Observed from `reports/utilization_synth.rpt` and `reports/timing_synth.rpt`:

- **Slice LUTs:** `219 / 20,800` (`1.05%`)
- **Slice Registers (FFs):** `150 / 41,600` (`0.36%`), **Latches:** `0`
- **Block RAM / DSPs:** `0`
- **Bonded IOBs:** `81 / 106` (`76.42%`), with `2` inferred `IOBUF` primitives (`scl`, `sda`)
- **Timing @ 100 MHz (`10.00 ns`):**
  - **WNS:** `+1.620 ns` (`TNS = 0.000 ns`, `0` failing endpoints)
  - **WHS:** `+0.154 ns` (`THS = 0.000 ns`, `0` failing endpoints)
  - **WPWS:** `+4.500 ns` (`TPWS = 0.000 ns`, `0` failing endpoints)
  - **All user-specified timing constraints are met.**

---

## 9. FPGA Implementation Notes & Known Limitations

1. **SoC Host Bus Integration:** `i2c_master` exposes an internal APB3 host bus (`psel`, `penable`, `pwrite`, `paddr[4:0]`, `pwdata[31:0]`, `prdata[31:0]`, `pready`, `pslverr`). In `constraints/basys3.xdc`, `clk`, `rst`, `scl`, `sda`, `busy`, `done`, and `error` are mapped to verified Basys 3 pins, while the 74 APB signals remain unconstrained for internal SoC integration (documented in `reports/drc_synth.rpt` as `NSTD-1`/`UCIO-1` for standalone IP synthesis). For standalone board-level bitstream generation without an SoC CPU, wrap `i2c_master` with a switch/button/VIO/UART host controller.
2. **2-FF Synchronizer Period Offset:** The 2-flip-flop synchronizer on `scl_in` adds ~2–5 system clock cycles (`20–50 ns`) per SCL rising-edge release (`1005` cycles vs `1000` nominal at 100 kHz; `255` cycles vs `250` nominal at 400 kHz), resulting in `99.5 kHz` and `392.2 kHz`—safely within the NXP I2C maximum frequency limits (`<= 100 kHz` and `<= 400 kHz`).
3. **Single-Master Scope:** Multi-master bus arbitration and 10-bit slave addressing are not implemented in this version.
