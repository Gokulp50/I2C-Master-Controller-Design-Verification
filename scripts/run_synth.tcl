#===============================================================================
# Script  : run_synth.tcl
# Project : P20_SoC_EL_Code - I2C Master Controller
# Target  : Digilent Basys 3 (xc7a35tcpg236-1)
# Tool    : AMD Xilinx Vivado
# Usage   : vivado -mode batch -source scripts/run_synth.tcl
#===============================================================================

set script_dir [file dirname [file normalize [info script]]]
set proj_root  [file normalize [file join $script_dir ..]]
set proj_dir   [file join $proj_root vivado_proj]
set rpt_dir    [file join $proj_root reports]

file mkdir $rpt_dir

# Create/refresh project with RTL + Basys 3 constraints
source [file join $script_dir create_project.tcl]

# Ensure top module is i2c_master (synthesizable RTL only)
set_property top i2c_master [get_filesets sources_1]

puts "INFO: Running Vivado synthesis for Digilent Basys 3 (xc7a35tcpg236-1)..."
reset_run synth_1
launch_runs synth_1 -jobs 4
wait_on_run synth_1

set synth_status [get_property STATUS [get_runs synth_1]]
set synth_prog   [get_property PROGRESS [get_runs synth_1]]
puts "INFO: synth_1 status='$synth_status', progress='$synth_prog'"

if {$synth_prog ne "100%"} {
    close_project
    error "ERROR: Synthesis did not complete ($synth_status)."
}

open_run synth_1 -name synth_1

# Generate synthesis reports under reports/
report_utilization -file [file join $rpt_dir utilization_synth.rpt]
report_utilization -hierarchical -file [file join $rpt_dir utilization_hierarchical_synth.rpt]
report_timing_summary -delay_type min_max -report_unconstrained -check_timing_verbose -max_paths 10 -file [file join $rpt_dir timing_synth.rpt]
report_drc -file [file join $rpt_dir drc_synth.rpt]

# Save synthesized design checkpoint
write_checkpoint -force [file join $rpt_dir i2c_master_synth.dcp]

# Copy Vivado synth runme.log for traceability
set runme_log [file join $proj_dir "P20_I2C_Master.runs" synth_1 runme.log]
if {[file exists $runme_log]} {
    file copy -force $runme_log [file join $rpt_dir synth_runme.log]
}

close_project
puts "INFO: Synthesis completed and reports saved to '$rpt_dir'."
