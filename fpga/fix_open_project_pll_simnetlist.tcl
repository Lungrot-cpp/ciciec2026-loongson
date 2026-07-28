# Run this in Vivado Tcl Console if the project is already open.
remove_files -quiet [get_files -quiet *clk_pll_sim_netlist.v]
remove_files -quiet [get_files -quiet *clk_pll_sim_netlist.vhdl]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1
