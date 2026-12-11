##==============================================================================
## Constraints : basys3.xdc
## Project     : P20_SoC_EL_Code - I2C Master Controller
## Board       : Digilent Basys 3 (XC7A35T-1CPG236C, Artix-7)
## Source      : Official Digilent Basys 3 Master XDC
##==============================================================================

##------------------------------------------------------------------------------
## 100 MHz Onboard System Clock (Pin W5)
##------------------------------------------------------------------------------
set_property -dict { PACKAGE_PIN W5   IOSTANDARD LVCMOS33 } [get_ports clk]
create_clock -add -name sys_clk_pin -period 10.00 -waveform {0 5} [get_ports clk]

##------------------------------------------------------------------------------
## Synchronous Active-High Reset (Center Push Button btnC - Pin U18)
##------------------------------------------------------------------------------
set_property -dict { PACKAGE_PIN U18  IOSTANDARD LVCMOS33 } [get_ports rst]

##------------------------------------------------------------------------------
## Open-Drain I2C Bus on Pmod Header JA (JA1 = J1, JA2 = L2)
##
## IMPORTANT HARDWARE PULL-UP NOTE:
## I2C is an open-drain bus. i2c_master never actively drives logic HIGH on SCL
## or SDA (outputs toggle strictly between 0 and High-Z). External 4.7 kOhm
## pull-up resistors to VCC3V3 (3.3 V) MUST be installed on SCL (JA1) and
## SDA (JA2) for Standard Mode (100 kHz) and Fast Mode (400 kHz) operation.
## Optional weak internal FPGA pull-ups (~40-50 kOhm) are enabled below as a
## safety fallback against floating inputs when disconnected, but are NOT a
## substitute for external 4.7 kOhm pull-up resistors.
##------------------------------------------------------------------------------
set_property -dict { PACKAGE_PIN J1   IOSTANDARD LVCMOS33 PULLUP TRUE SLEW SLOW DRIVE 8 } [get_ports scl]
set_property -dict { PACKAGE_PIN L2   IOSTANDARD LVCMOS33 PULLUP TRUE SLEW SLOW DRIVE 8 } [get_ports sda]

##------------------------------------------------------------------------------
## Top-Level Status Indicators on User LEDs (LD0 = U16, LD1 = E19, LD2 = U19)
##------------------------------------------------------------------------------
set_property -dict { PACKAGE_PIN U16  IOSTANDARD LVCMOS33 } [get_ports busy]
set_property -dict { PACKAGE_PIN E19  IOSTANDARD LVCMOS33 } [get_ports done]
set_property -dict { PACKAGE_PIN U19  IOSTANDARD LVCMOS33 } [get_ports error]

##------------------------------------------------------------------------------
## SoC Host Interface (APB) Integration Note:
## psel, penable, pwrite, paddr[4:0], pwdata[31:0], prdata[31:0], pready,
## and pslverr are internal SoC bus ports intended to connect to an on-chip
## MicroBlaze / AXI-to-APB bridge inside a top-level SoC wrapper. Physical
## PACKAGE_PINs are intentionally NOT invented for these internal bus signals.
## Assigning LVCMOS33 prevents Vivado from defaulting them to LVCMOS18 (which
## only has 12 pins in Bank 16 and causes Place 30-58 during standalone IP
## implementation).
##------------------------------------------------------------------------------
set_property IOSTANDARD LVCMOS33 [get_ports {psel penable pwrite pready pslverr}]
set_property IOSTANDARD LVCMOS33 [get_ports {paddr[*]}]
set_property IOSTANDARD LVCMOS33 [get_ports {pwdata[*]}]
set_property IOSTANDARD LVCMOS33 [get_ports {prdata[*]}]

##------------------------------------------------------------------------------
## Basys 3 Configuration Options
##------------------------------------------------------------------------------
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property CFGBVS VCCO [current_design]
