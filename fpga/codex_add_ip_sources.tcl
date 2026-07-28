open_project D:/ciciec2026_loongson_regional/fpga/project/Loongson_Soc.xpr
set files [list \
  D:/ciciec2026_loongson_regional/rtl/ip/int_ctrl/int_ctrl.v \
]
add_files -norecurse $files
set_property top soc_top [current_fileset]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1
save_project
close_project
