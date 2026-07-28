set project_name person_light
set project_path ./person_light_project
set project_part xc7a200tfbg676-1

file delete -force $project_path
create_project -force $project_name $project_path -part $project_part

set_msg_config -id {Synth 8-3331} -limit 10
set_msg_config -id {Synth 8-3848} -limit 10
set_msg_config -id {Synth 8-6014} -limit 10
set_msg_config -id {Synth 8-5788} -limit 10

set rtl_root [file normalize ../rtl]
set src_files [list]
foreach subdir [list \
    ip/APB_UART \
    ip/APB_UART/URT \
    ip/Bus_interconnects \
    ip/confreg \
    ip/int_ctrl \
    ip/matmul \
    ip/open-la500 \
    ip/person_count \
    ip/PLL_2019_2 \
    ip/ram_wrap \
    ip/rst_sync \
    ip/video \
] {
    foreach f [glob -nocomplain -types f -directory [file join $rtl_root $subdir] *.v] {
        if {[file tail $f] ne "clk_pll_sim_netlist.v"} {
            lappend src_files [file normalize $f]
        }
    }
}
lappend src_files [file normalize [file join $rtl_root soc_top.v]]

add_files -norecurse -scan_for_includes $src_files
add_files -norecurse [file normalize ../rtl/ip/PLL_2019_2/clk_pll.xci]
add_files -fileset constrs_1 [file normalize ./constraints/soc.xdc]
set_property top soc_top [current_fileset]
update_compile_order -fileset sources_1

launch_runs impl_1 -to_step write_bitstream
wait_on_run impl_1

set impl_status [get_property STATUS [get_runs impl_1]]
puts "impl_1 status: $impl_status"
set bit_files [glob -nocomplain $project_path/$project_name.runs/impl_1/*.bit]
if {[llength $bit_files] == 0} {
    puts "ERROR: Bitstream file was not generated!"
    exit 1
}
file mkdir ./build
set out_bit [file normalize ./build/person_count_multi_images_light.bit]
file copy -force [lindex $bit_files 0] $out_bit
puts "Generated bitstream: $out_bit"
close_project
exit 0