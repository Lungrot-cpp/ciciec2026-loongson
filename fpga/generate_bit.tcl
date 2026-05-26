# open project
open_project project/Loongson_Soc.xpr

# generate Bitstream
launch_runs impl_1 -to_step write_bitstream
wait_on_run impl_1

close_project
exit 0