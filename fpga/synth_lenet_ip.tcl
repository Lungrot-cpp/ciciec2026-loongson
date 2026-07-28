# Out-of-context synthesis for the fixed-parameter LeNet AXI IP.
set script_dir [file dirname [file normalize [info script]]]
set repo_root  [file normalize [file join $script_dir ".."]]
set build_dir  [file normalize [file join $script_dir "build/lenet_ip_ooc"]]
set part_name  xc7a200tfbg676-1

file delete -force $build_dir
file mkdir $build_dir

create_project -in_memory -part $part_name lenet_ip_ooc
set_property target_language Verilog [current_project]

add_files -norecurse [list \
    [file join $repo_root "rtl/ip/lenet/lenet_fixed_core.v"] \
    [file join $repo_root "rtl/ip/lenet/lenet_axi_slave.v"] \
]

read_xdc [file join $script_dir "constraints/lenet_ip.xdc"]
synth_design -top lenet_axi_slave -part $part_name -mode out_of_context
create_clock -period 10.000 -name aclk [get_ports aclk]

report_utilization -file [file join $build_dir "lenet_ip_utilization.rpt"]
report_timing_summary -file [file join $build_dir "lenet_ip_timing_summary.rpt"]
write_checkpoint -force [file join $build_dir "lenet_axi_slave_ooc.dcp"]

puts "LeNet IP OOC synthesis complete."
puts "Reports: $build_dir"
close_project

