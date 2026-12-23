set root [file normalize [file join [file dirname [info script]] ..]]
set bits [lindex $argv 0]
if {$bits ni {64 128}} {error "expected 64 or 128"}
set top fp${bits}_mac_kernel
set out $root/build/hw$bits
create_project -force pkg_$bits $out/project -part xcu55c-fsvh2892-2L-e
source $root/fpga/files.tcl
set_property include_dirs [list $root/rtl $root/rtl/ibex/inc] [current_fileset]
set inc_files [glob $root/rtl/*.svh $root/rtl/ibex/inc/*]
add_files -norecurse $inc_files
foreach hf $inc_files {
 set_property file_type {Verilog Header} [get_files $hf]
 set_property is_global_include false [get_files $hf]
}
foreach f $rtl_files {
 add_files -norecurse $root/rtl/$f
}
add_files -norecurse $out/$top.v
set_property top $top [current_fileset]
update_compile_order -fileset sources_1
if {[file exists $out/ip]} {file delete -force $out/ip}
ipx::package_project -root_dir $out/ip -vendor baseline.org -library rtl -taxonomy /KernelIP -import_files -set_current true
set core [ipx::current_core]
set_property name $top $core
set_property display_name "Native FP$bits MAC array (Ibex-controlled)" $core
set_property version 1.0 $core
set_property sdx_kernel true $core
set_property sdx_kernel_type rtl $core
foreach bus {m_axi_gmem m_axi_gmem_b m_axi_out s_axi_control} {
 ipx::associate_bus_interfaces -busif $bus -clock ap_clk $core
}
set rstif [ipx::get_bus_interfaces ap_rst_n -of_objects $core]
set_property value ACTIVE_LOW [ipx::add_bus_parameter POLARITY $rstif]
set mem [ipx::get_memory_maps s_axi_control -of_objects $core]
if {![llength $mem]} {set mem [ipx::add_memory_map s_axi_control $core]}
set block [ipx::get_address_blocks reg0 -of_objects $mem]
if {![llength $block]} {set block [ipx::add_address_block reg0 $mem]}
set_property range 4096 $block
set_property width 32 $block
set_property slave_memory_map_ref s_axi_control [ipx::get_bus_interfaces s_axi_control -of_objects $core]
set fh [open $out/registers.txt r]
foreach {name offset size bus} [read $fh] {
 set reg [ipx::add_register $name $block]
 set_property address_offset $offset $reg
 set_property size $size $reg
 if {$bus ne "-"} {
   set_property value $bus [ipx::add_register_parameter ASSOCIATED_BUSIF $reg]
 }
}
close $fh
set_property supported_families {virtexuplusHBM Production} $core
ipx::create_xgui_files $core
ipx::update_checksums $core
ipx::save_core $core
ipx::check_integrity -kernel $core
package_xo -force -xo_path $out/$top.xo -kernel_name $top -ip_directory $out/ip -kernel_xml $out/kernel.xml
close_project
