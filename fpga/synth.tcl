set root [file normalize [file join [file dirname [info script]] ..]]
lassign $argv fmt top
if {$fmt ni {64 128} || $top ni {fp_fma fp_mac_array fp_mac_kernel}} {error "expected 64|128 and top"}
set_param general.maxThreads 8
source $root/fpga/files.tcl
set_property include_dirs [list $root/rtl $root/rtl/ibex/inc] [current_fileset]
foreach f $rtl_files {read_verilog -sv $root/rtl/$f}
set pin [expr {$top eq "fp_mac_kernel" ? "ap_clk" : "clk"}]
set f [open clock.xdc w]
puts $f "create_clock -period 5.000 -name core \[get_ports $pin\]"
close $f
read_xdc clock.xdc
synth_design -top $top -part xcu55c-fsvh2892-2L-e -mode out_of_context -generic F=$fmt
report_utilization -hierarchical -hierarchical_depth 2 -file util.rpt
report_utilization -file total.rpt
set dsps [llength [get_cells -hier -filter {REF_NAME == DSP48E2}]]
set expected [expr {$fmt==64?16:49}]
if {$top ne "fp_fma"} {set expected [expr {$expected*($fmt==64 ? 136:45)}]}
puts "DSP48E2 count = $dsps, expected $expected"
if {$dsps != $expected} {error "Unexpected DSP count"}
report_timing_summary -file timing.rpt
puts "PASS synth $top binary$fmt"
