#===============================================================================
# Script  : create_project.tcl
# Project : P20_SoC_EL_Code - I2C Master Controller
# Target  : Digilent Basys 3 (xc7a35tcpg236-1)
# Tool    : AMD Xilinx Vivado
#===============================================================================

set script_dir [file dirname [file normalize [info script]]]
set proj_root  [file normalize [file join $script_dir ..]]
set proj_dir   [file join $proj_root vivado_proj]
set proj_name  "P20_I2C_Master"

puts "INFO: Creating Vivado project '$proj_name' in '$proj_dir'"
create_project -force $proj_name $proj_dir -part xc7a35tcpg236-1

# Project properties
set_property target_language Verilog [current_project]
set_property simulator_language Mixed [current_project]

# Add synthesizable RTL sources
set rtl_files [list \
    [file join $proj_root rtl i2c_clock_gen.v] \
    [file join $proj_root rtl i2c_bit_ctrl.v] \
    [file join $proj_root rtl host_reg_if.v] \
    [file join $proj_root rtl i2c_master.v] \
]
add_files -fileset sources_1 -norecurse $rtl_files
set_property top i2c_master [get_filesets sources_1]

# Add Basys 3 constraints
add_files -fileset constrs_1 -norecurse [file join $proj_root constraints basys3.xdc]

# Add verification files (testbench, slave model, SystemVerilog assertions) to sim_1
set sim_files [list \
    [file join $proj_root tb i2c_slave_model.v] \
    [file join $proj_root tb assertions.sv] \
    [file join $proj_root tb tb_i2c_master.v] \
]
add_files -fileset sim_1 -norecurse $sim_files
set_property file_type SystemVerilog [get_files [file join $proj_root tb assertions.sv]]
set_property top tb_i2c_master [get_filesets sim_1]
set_property top_lib xil_defaultlib [get_filesets sim_1]

# Configure XSim defaults
set_property -name {xsim.simulate.runtime} -value {all} -objects [get_filesets sim_1]
set_property -name {xsim.simulate.log_all_signals} -value {true} -objects [get_filesets sim_1]

update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

puts "INFO: Vivado project '$proj_name' created and configured successfully."
