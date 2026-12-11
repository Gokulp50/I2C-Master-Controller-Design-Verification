#===============================================================================
# Script  : run_all.tcl
# Project : P20_SoC_EL_Code - I2C Master Controller
# Usage   : vivado -mode batch -source scripts/run_all.tcl
#===============================================================================

set script_dir [file dirname [file normalize [info script]]]

puts "========================================================================="
puts " STEP 1/2: Running Vivado XSim Behavioral Simulation"
puts "========================================================================="
if {[catch {source [file join $script_dir run_sim.tcl]} sim_err]} {
    puts "ERROR: Simulation failed: $sim_err"
    error "Aborting run_all.tcl due to simulation failure."
}

puts "========================================================================="
puts " STEP 2/2: Running Vivado Synthesis for Basys 3 (xc7a35tcpg236-1)"
puts "========================================================================="
if {[catch {source [file join $script_dir run_synth.tcl]} synth_err]} {
    puts "ERROR: Synthesis failed: $synth_err"
    error "Aborting run_all.tcl due to synthesis failure."
}

puts "========================================================================="
puts " COMPLETE: Simulation and Synthesis both succeeded!"
puts "========================================================================="
