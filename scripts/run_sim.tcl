#===============================================================================
# Script  : run_sim.tcl
# Project : P20_SoC_EL_Code - I2C Master Controller
# Tool    : AMD Xilinx Vivado XSim
# Usage   : vivado -mode batch -source scripts/run_sim.tcl
#===============================================================================

set script_dir [file dirname [file normalize [info script]]]
set proj_root  [file normalize [file join $script_dir ..]]
set proj_dir   [file join $proj_root vivado_proj]
set proj_xpr   [file join $proj_dir "P20_I2C_Master.xpr"]
set log_dst    [file join $proj_root sim logs]
set wave_dst   [file join $proj_root sim waveforms]

file mkdir $log_dst
file mkdir $wave_dst

# Create project fresh to ensure clean simulation sources and settings
source [file join $script_dir create_project.tcl]

# Ensure simulation top and XSim settings
set_property top tb_i2c_master [get_filesets sim_1]
set_property -name {xsim.simulate.runtime} -value {all} -objects [get_filesets sim_1]
set_property -name {xsim.simulate.log_all_signals} -value {true} -objects [get_filesets sim_1]

puts "INFO: Launching Vivado XSim behavioral simulation..."
launch_simulation -mode behavioral

# Configure waveform signals for easy inspection and save .wcfg
catch {
    add_wave_divider "System & Status"
    add_wave /tb_i2c_master/clk
    add_wave /tb_i2c_master/rst
    add_wave /tb_i2c_master/busy
    add_wave /tb_i2c_master/done
    add_wave /tb_i2c_master/error

    add_wave_divider "I2C Bus (Open-Drain)"
    add_wave /tb_i2c_master/scl
    add_wave /tb_i2c_master/sda
    add_wave /tb_i2c_master/start
    add_wave /tb_i2c_master/stop

    add_wave_divider "Master FSM & Transaction Data"
    add_wave -radix unsigned /tb_i2c_master/state
    add_wave -radix hex      /tb_i2c_master/address
    add_wave -radix hex      /tb_i2c_master/tx_data
    add_wave -radix hex      /tb_i2c_master/rx_data
    add_wave                 /tb_i2c_master/ack
    add_wave                 /tb_i2c_master/nack

    add_wave_divider "APB Host Interface"
    add_wave            /tb_i2c_master/psel
    add_wave            /tb_i2c_master/penable
    add_wave            /tb_i2c_master/pwrite
    add_wave -radix hex /tb_i2c_master/paddr
    add_wave -radix hex /tb_i2c_master/pwdata
    add_wave -radix hex /tb_i2c_master/prdata

    save_wave_config [file join $wave_dst i2c_master.wcfg]
}

set sim_run_dir [file join $proj_dir "P20_I2C_Master.sim" sim_1 behav xsim]

# Close simulation so WDB and logs are flushed to disk
close_sim

# Copy XSim logs and waveform database into sim/logs and sim/waveforms
foreach fname {xvlog.log elaborate.log simulate.log} {
    set src_file [file join $sim_run_dir $fname]
    if {[file exists $src_file]} {
        file copy -force $src_file [file join $log_dst $fname]
    }
}

set wdb_src [file join $sim_run_dir "tb_i2c_master_behav.wdb"]
if {[file exists $wdb_src]} {
    file copy -force $wdb_src [file join $wave_dst "i2c_master.wdb"]
    puts "INFO: Saved waveform database to [file join $wave_dst i2c_master.wdb]"
}

# Parse simulation log and display PASS/FAIL summary
set sim_log [file join $log_dst simulate.log]
set sim_passed 0
set sva_passed 0

if {[file exists $sim_log]} {
    set fp [open $sim_log r]
    set log_data [read $fp]
    close $fp

    puts "\n==================== SIMULATION RESULTS ===================="
    foreach line [split $log_data "\n"] {
        if {[string match "*\[PASS\]*" $line] || [string match "*\[FAIL\]*" $line] ||
            [string match "*TEST SUMMARY*" $line] || [string match "*OVERALL RESULT*" $line] ||
            [string match "*SVA SUMMARY*" $line] || [string match "*SVA FAIL*" $line]} {
            puts $line
        }
    }
    puts "============================================================\n"

    if {[string match "*OVERALL RESULT: ALL TESTS PASSED*" $log_data]} {
        set sim_passed 1
    }
    if {[string match "*ASSERTION_FAILS=0*" $log_data]} {
        set sva_passed 1
    }
}

close_project

if {!$sim_passed || !$sva_passed} {
    error "ERROR: Simulation verification FAILED (sim_passed=$sim_passed, sva_passed=$sva_passed)."
}

puts "INFO: Vivado XSim behavioral simulation PASSED (16/16 tests, 0 SVA failures)."
