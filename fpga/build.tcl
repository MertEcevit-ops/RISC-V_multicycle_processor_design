# run from build/ by "make bitstream"
read_verilog -sv [concat ../rtl/core/cpu_pkg.sv [lsearch -all -inline -not [glob ../rtl/core/*.sv] *cpu_pkg.sv] [glob ../rtl/soc/*.sv] ../fpga/zybo_z7_20.sv]
read_xdc ../fpga/zybo_z7_20.xdc
synth_design -top zybo_z7_20 -part xc7z020clg400-1 -include_dirs [pwd]
opt_design
place_design
phys_opt_design
route_design
report_timing_summary -file timing.rpt
report_utilization -hierarchical -file utilization.rpt
report_drc -file drc.rpt
set slack [get_property SLACK [get_timing_paths -setup]]
set hold  [get_property SLACK [get_timing_paths -hold]]
puts "RESULT setup slack $slack ns, hold slack $hold ns"
if {$slack < 0 || $hold < 0} { error "timing not met" }
write_bitstream -force zybo_z7_20.bit
