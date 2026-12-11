# Architecture Documentation — I2C Master Controller (`P20_SoC_EL_Code`)

## 1. Overall System Architecture

The `P20_SoC_EL_Code` I2C Master Controller is a modular, fully synthesizable Verilog-2001 SoC peripheral targeting the **Digilent Basys 3 (AMD Xilinx Artix-7 `XC7A35T-1CPG236C`)** FPGA clocked at **100 MHz**.

It separates protocol responsibilities cleanly into four cooperating RTL modules:

1. **`host_reg_if.v`** — APB3-style memory-mapped host register interface (`psel`, `penable`, `pwrite`, `paddr`, `pwdata`, `prdata`, `pready`, `pslverr`). Handles configuration registers, self-clearing start triggers, sticky W1C error/completion flags, and clock divider configuration.
2. **`i2c_master.v`** — Top-level integration wrapper and transaction-level Finite State Machine (FSM). Orchestrates multi-byte writes, multi-byte reads, Repeated START (`Sr`), NACK error abort, and STOP generation.
3. **`i2c_clock_gen.v`** — Synthesizable counter-based quarter-period timing generator supporting independent SCL LOW (`low_half_cycles`) and SCL HIGH (`high_half_cycles`) durations, plus clock-stretch freeze (`hold`).
4. **`i2c_bit_ctrl.v`** — Open-drain bit-level physical layer controller implementing 4-phase I2C bit signaling (`START`, `STOP`, `WRITE`, `READ`), 2-FF input synchronizers (`scl_sync`, `sda_sync`), and slave SCL clock stretching detection (`scl_stretch`).

![I2C Master Controller Block Diagram](block_diagram.png)

---

## 2. Module Interaction & Data Flow

### Control & Status Path
- The SoC host writes target 7-bit address and R/W bit to `SLV_ADDR` (`0x08`), transmit byte to `TX_DATA` (`0x0C`), timing dividers to `CLK_CFG` (`0x14`), and triggers an operation via `CTRL` (`0x00`).
- `host_reg_if` validates `CTRL.EN && CTRL.START_CMD` when the Master FSM is in `ST_IDLE` or `ST_HOLD` and emits a single-cycle `start_pulse`.
- As the transaction executes, `i2c_master` drives `busy`, `step_done_pulse`, `addr_nack_pulse`, `data_nack_pulse`, `rx_data_out`, and `rx_data_valid` back into `host_reg_if`, which updates `STATUS` (`0x04`), `RX_DATA` (`0x10`), and top-level `busy`, `done`, and `error` outputs.

### Bit-Level Handshake (`i2c_master` ↔ `i2c_bit_ctrl` ↔ `i2c_clock_gen`)
- `i2c_master` issues single-cycle `bit_cmd_valid` commands (`CMD_START`, `CMD_STOP`, `CMD_WRITE`, `CMD_READ`) along with `bit_tx_bit`.
- `i2c_bit_ctrl` drives `timer_en`, `timer_load`, `high_phase`, and `hold` to `i2c_clock_gen`.
- `i2c_clock_gen` asserts `quarter_tick` at the end of each quarter-period (`Q0`, `Q1`, `Q2`, `Q3`).
- Upon completing a bit operation, `i2c_bit_ctrl` asserts a single-cycle `cmd_ack` pulse (with `rx_bit` valid on `CMD_READ`) and either returns to `ST_IDLE` (after `CMD_STOP`, releasing `scl_oen=1`, `sda_oen=1`) or `ST_HOLD` (holding `scl_oen=0` between bits/bytes).

### Open-Drain Physical Bus Interface
In `i2c_master.v`, the FPGA never actively drives logic HIGH onto the I2C lines:
```verilog
assign scl    = (scl_oen == 1'b0) ? 1'b0 : 1'bz;
assign sda    = (sda_oen == 1'b0) ? 1'b0 : 1'bz;
assign scl_in = scl;
assign sda_in = sda;
```
External `4.7 kOhm` pull-up resistors pull `scl` and `sda` HIGH when released (`1'bz`).

---

## 3. Transaction-Level FSM (`i2c_master.v`)

| State | Encoding | Description |
|---|---|---|
| `ST_IDLE` | `4'd0` | Bus idle (`scl_oen=1`, `sda_oen=1`, `busy=0`). Awaits `ctrl_en && start_pulse`. |
| `ST_START` | `4'd1` | Issues `CMD_START` (initial START or Repeated START) to `i2c_bit_ctrl`. |
| `ST_ADDR` | `4'd2` | Shifts out 7-bit slave address + R/W bit (`lat_addr[7:0]`), MSB first. |
| `ST_ADDR_ACK` | `4'd3` | Releases SDA (`CMD_READ`) and samples slave ACK (`0`) / NACK (`1`). NACK sets `ADDR_NACK`/`ERROR` and transitions to `ST_STOP`. |
| `ST_WRITE` | `4'd4` | Shifts out 8 data bits (`lat_tx[7:0]`), MSB first. |
| `ST_WRITE_ACK` | `4'd5` | Samples slave ACK/NACK after write byte. NACK sets `DATA_NACK`/`ERROR` and goes to `ST_STOP`; ACK goes to `ST_STOP` if `GEN_STOP=1`, else `ST_HOLD`. |
| `ST_READ` | `4'd6` | Releases SDA and shifts in 8 data bits from slave (`rx_data_out[7:0]`), MSB first. |
| `ST_READ_ACK` | `4'd7` | Master drives ACK (`0`) to continue reading or NACK (`1`) on final byte (`lat_ack_tx`), then goes to `ST_STOP` or `ST_HOLD`. |
| `ST_HOLD` | `4'd8` | Holds `SCL` LOW (`busy=1`, `bus_hold=1`, `done=1`), allowing seamless multi-byte transfers (`GEN_START=0`), Repeated START (`GEN_START=1`), or STOP (`STOP_ONLY=1`). |
| `ST_STOP` | `4'd9` | Issues `CMD_STOP`, waits for `t_BUF`, asserts `step_done_pulse`, and returns to `ST_IDLE`. |

---

## 4. Clock Generation & Stretching Mechanism

Each I2C bit period is divided into 4 quarter-phases controlled by `i2c_clock_gen.v`:
- **`Q0` & `Q1` (SCL LOW phase):** Duration = `2 * low_half_cycles * T_clk`. Data transitions occur at the start of `Q0` while `SCL` is safely LOW, ensuring full `t_SU;DAT` before `SCL` rises.
- **`Q2` & `Q3` (SCL HIGH phase):** Duration = `2 * high_half_cycles * T_clk`. On `CMD_READ`, `sda_sync` is sampled at the `Q2 -> Q3` boundary (midpoint of SCL HIGH).

### Standard Mode (100 kHz) & Fast Mode (400 kHz) @ 100 MHz (`T_clk = 10 ns`)
| Mode | `CLK_CFG` (`0x14`) | `HIGH_HALF` | `LOW_HALF` | `t_HIGH` | `t_LOW` | Nominal `f_SCL` |
|---|---|---|---|---|---|---|
| **Standard (100 kHz)** | `32'h00FA_00FA` | `250` | `250` | `5.00 us` | `5.00 us` | `100.0 kHz` (measured `1005` clks with 2-FF sync = `99.5 kHz`) |
| **Fast (400 kHz)** | `32'h0037_0046` | `55` | `70` | `1.10 us` | `1.40 us` | `400.0 kHz` (measured `255` clks with 2-FF sync = `392.2 kHz`) |

Note that independent `HIGH_HALF` and `LOW_HALF` fields allow asymmetric 400 kHz Fast Mode duty cycles (`t_LOW >= 1.3 us` and `t_HIGH >= 0.6 us` per the NXP I2C specification).

### Clock Stretching
When `i2c_bit_ctrl` releases `scl_oen = 1` in `ST_START_B`, `ST_WRITE_C`, `ST_READ_C`, or `ST_STOP_B`, if the slave holds `SCL` LOW (`scl_sync == 0`), `scl_stretch` asserts `hold = 1`, pausing `i2c_clock_gen` until the slave releases `SCL`.
