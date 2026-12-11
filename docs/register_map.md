# Register Map — I2C Master Controller (`host_reg_if.v`)

All registers are 32-bit wide, byte-addressed at 4-byte aligned offsets, and accessed over an APB3-style interface (`psel`, `penable`, `pwrite`, `paddr[4:0]`, `pwdata[31:0]`, `prdata[31:0]`, `pready=1`, `pslverr=0`).

## 1. Register Summary

| Offset | Register | Access | Reset Value | Description |
|---|---|---|---|---|
| `0x00` | `CTRL` | R/W | `32'h0000_0000` | Master control & transaction trigger |
| `0x04` | `STATUS` | RO / W1C | `32'h0000_0000` | Transaction status, NACK errors, and FSM state |
| `0x08` | `SLV_ADDR` | R/W | `32'h0000_0000` | 7-bit I2C slave address and R/W bit |
| `0x0C` | `TX_DATA` | R/W | `32'h0000_0000` | Transmit data byte |
| `0x10` | `RX_DATA` | RO | `32'h0000_0000` | Receive data byte |
| `0x14` | `CLK_CFG` | R/W | `32'h00FA_00FA` | Programmable SCL high/low half-period dividers |

---

## 2. Detailed Bit Definitions

### `0x00` — `CTRL` (Control Register, Reset: `0x0000_0000`)

| Bits | Name | Access | Reset | Description |
|---|---|---|---|---|
| `31:7` | `RESERVED` | RO | `0` | Reads as `0`; writes ignored. |
| `6` | `STOP_ONLY` | R/W | `0` | `1`: Issue STOP condition from `ST_HOLD` without transferring data. |
| `5` | `ADDR_ONLY` | R/W | `0` | `1`: Transmit START + Slave Address + R/W only (skip data byte phase). |
| `4` | `ACK_NACK_TX` | R/W | `0` | Master ACK/NACK bit sent after a `READ` byte (`0` = send ACK to continue, `1` = send NACK on last byte). |
| `3` | `GEN_STOP` | R/W | `0` | `1`: Generate STOP after the current byte completes; `0`: hold `SCL` LOW in `ST_HOLD` for multi-byte or Repeated START. |
| `2` | `GEN_START` | R/W | `0` | `1`: Generate START (from `ST_IDLE`) or Repeated START (from `ST_HOLD`) + address phase; `0`: continue active transfer in `ST_HOLD`. |
| `1` | `START_CMD` | R/W (SC) | `0` | Self-clearing trigger (`1` starts/resumes transaction when `EN=1` and FSM is in `ST_IDLE` or `ST_HOLD`). Always reads `0`. |
| `0` | `EN` | R/W | `0` | Controller enable (`1` = enabled, `0` = disabled). |

---

### `0x04` — `STATUS` (Status Register, Reset: `0x0000_0000`)

| Bits | Name | Access | Reset | Description |
|---|---|---|---|---|
| `31:12` | `RESERVED` | RO | `0` | Reads as `0`. |
| `11:8` | `FSM_STATE` | RO | `4'd0` | Current `i2c_master` FSM state (`0`=IDLE .. `9`=STOP). |
| `7` | `RESERVED` | RO | `0` | Reads as `0`. |
| `6` | `BUS_HOLD` | RO | `0` | `1` when FSM is paused in `ST_HOLD` (holding `SCL` LOW between bytes or before Repeated START). |
| `5` | `ACK_RX` | RO | `0` | Most recently sampled slave ACK/NACK bit (`0` = ACK received, `1` = NACK received). |
| `4` | `DATA_NACK` | RO/W1C | `0` | Sticky `1` if slave NACKed a write data byte. Cleared by writing `1` to bit `4` or on new `START_CMD`. |
| `3` | `ADDR_NACK` | RO/W1C | `0` | Sticky `1` if slave NACKed the address byte (or did not respond). Cleared by writing `1` to bit `3` or on new `START_CMD`. |
| `2` | `ERROR` | RO/W1C | `0` | Sticky `1` if `ADDR_NACK` or `DATA_NACK` occurred (drives `error` output). Cleared by writing `1` to bit `2` or on new `START_CMD`. |
| `1` | `DONE` | RO/W1C | `0` | Sticky `1` when current step (`ST_HOLD` entry or `ST_STOP` completion) finishes (drives `done` output). Cleared by writing `1` to bit `1` or on new `START_CMD`. |
| `0` | `BUSY` | RO | `0` | `1` whenever FSM is not in `ST_IDLE` (drives `busy` output). |

---

### `0x08` — `SLV_ADDR` (Slave Address Register, Reset: `0x0000_0000`)

| Bits | Name | Access | Reset | Description |
|---|---|---|---|---|
| `31:8` | `RESERVED` | RO | `0` | Reads as `0`. |
| `7:1` | `ADDR` | R/W | `7'h00` | 7-bit I2C target slave address (transmitted MSB first). |
| `0` | `RW` | R/W | `1'b0` | Transfer direction (`0` = Write, `1` = Read). |

---

### `0x0C` — `TX_DATA` (Transmit Data Register, Reset: `0x0000_0000`)

| Bits | Name | Access | Reset | Description |
|---|---|---|---|---|
| `31:8` | `RESERVED` | RO | `0` | Reads as `0`. |
| `7:0` | `DATA` | R/W | `8'h00` | 8-bit data byte to transmit during a Write phase. |

---

### `0x10` — `RX_DATA` (Receive Data Register, Reset: `0x0000_0000`)

| Bits | Name | Access | Reset | Description |
|---|---|---|---|---|
| `31:8` | `RESERVED` | RO | `0` | Reads as `0`. |
| `7:0` | `DATA` | RO | `8'h00` | Last 8-bit data byte received during a Read phase. |

---

### `0x14` — `CLK_CFG` (Clock Configuration Register, Reset: `0x00FA_00FA`)

| Bits | Name | Access | Reset | Description |
|---|---|---|---|---|
| `31:16` | `HIGH_HALF` | R/W | `16'd250` | System clock cycles per half-HIGH quarter-phase (`t_HIGH = 2 * HIGH_HALF * T_clk`). Clamped to `>= 2`. |
| `15:0` | `LOW_HALF` | R/W | `16'd250` | System clock cycles per half-LOW quarter-phase (`t_LOW = 2 * LOW_HALF * T_clk`). Clamped to `>= 2`. |

#### Preset Values for `100 MHz` (`T_clk = 10 ns`)
- **100 kHz Standard Mode:** `CLK_CFG = 32'h00FA_00FA` (`HIGH_HALF = 250`, `LOW_HALF = 250`)
- **400 kHz Fast Mode:** `CLK_CFG = 32'h0037_0046` (`HIGH_HALF = 55`, `LOW_HALF = 70`)

---

## 3. Host Interface Handshake & Programming Sequence

1. **APB Protocol:** Single-cycle zero-wait-state APB slave (`pready = 1`, `pslverr = 0`). Writes commit on `psel && penable && pwrite` at `posedge clk`; reads return combinational `prdata` during `psel && !pwrite`.
2. **Single-Byte Write:** Write `SLV_ADDR = {addr, 1'b0}`, `TX_DATA = byte`, then `CTRL = EN | START_CMD | GEN_START | GEN_STOP`. Poll `STATUS.DONE` (`1`).
3. **Multi-Byte Write:** Set `GEN_STOP = 0` on bytes `0..N-2`, poll `STATUS.DONE` (`BUS_HOLD = 1`), load next `TX_DATA`, write `CTRL = EN | START_CMD` (`GEN_START = 0`), and set `GEN_STOP = 1` on final byte `N-1`.
4. **Repeated START (Write Pointer then Read):** Perform Write without `GEN_STOP` (`BUS_HOLD = 1`), then update `SLV_ADDR = {addr, 1'b1}` and write `CTRL = EN | START_CMD | GEN_START | GEN_STOP | ACK_NACK_TX`.
