# open project
open_project project/Loongson_Soc.xpr

# generate Bitstream
launch_runs impl_1 -to_step write_bitstream
wait_on_run impl_1

if {[get_property PROGRESS [get_runs impl_1]] != "100%"} {
    puts "ERROR: Bitstream generation failed!"
    exit 1
}

close_project
exit 0
