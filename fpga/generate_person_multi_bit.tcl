open_project project/Loongson_Soc.xpr

foreach src [list \
    "../rtl/ip/video/video_fb_axi.v" \
    "../rtl/ip/person_count/person_count_core.v" \
    "../rtl/ip/person_count/person_count_axi_slave.v" \
] {
    set src_file [file normalize $src]
    if {[llength [get_files -quiet $src_file]] == 0} {
        add_files -norecurse $src_file
    }
}

foreach removed_src [list \
    "../rtl/ip/conv2d_int8/conv2d_int8_axi_slave.v" \
    "../rtl/ip/matmul/matmul_axi_slave.v" \
] {
    set removed_file [file normalize $removed_src]
    set removed_matches [get_files -quiet $removed_file]
    if {[llength $removed_matches] != 0} {
        remove_files $removed_matches
    }
}

set_property top soc_top [current_fileset]
update_compile_order -fileset sources_1
set_property STEPS.SYNTH_DESIGN.TCL.PRE [file normalize "synth_pre_suppress_msgs.tcl"] [get_runs synth_1]
reset_run synth_1
reset_run impl_1
launch_runs impl_1 -to_step write_bitstream
wait_on_run impl_1

set impl_run [get_runs impl_1]
set impl_progress [get_property PROGRESS $impl_run]
set impl_status [get_property STATUS $impl_run]
puts "impl_1 progress: $impl_progress"
puts "impl_1 status: $impl_status"

set bit_files [glob -nocomplain project/Loongson_Soc.runs/impl_1/*.bit]
if {[llength $bit_files] == 0} {
    puts "ERROR: Bitstream file was not generated!"
    exit 1
}

puts "Generated bitstream files:"
foreach bit_file $bit_files {
    puts "  $bit_file"
}

close_project
exit 0