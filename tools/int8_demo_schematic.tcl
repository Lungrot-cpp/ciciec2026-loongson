proc collect_verilog {dir} {
    set out [list]
    foreach item [glob -nocomplain -directory $dir *] {
        if {[file isdirectory $item]} {
            set out [concat $out [collect_verilog $item]]
        } elseif {[file extension $item] eq ".v"} {
            set name [file tail $item]
            if {$name eq "clk_pll_sim_netlist.v"} {
                continue
            }
            if {$name eq "conv2d_int8_axi_slave.v"} {
                continue
            }
            lappend out [file normalize $item]
        }
    }
    return $out
}

set script_dir [file dirname [file normalize [info script]]]
set repo_root [file normalize [file join $script_dir ".."]]
set proj_dir  [file normalize [file join $repo_root "obj/int8_demo_soc_view"]]

catch {close_project}
create_project int8_demo_soc_view $proj_dir -part xc7a200tfbg676-2 -force

set rtl_files [collect_verilog [file join $repo_root "rtl"]]
add_files $rtl_files
set include_dirs [list \
    [file normalize [file join $repo_root "rtl"]] \
    [file normalize [file join $repo_root "rtl/ip/APB_UART/URT"]] \
    [file normalize [file join $repo_root "rtl/ip/open-la500"]] \
]
set_property include_dirs $include_dirs [current_fileset]
set_property top soc_top [current_fileset]
update_compile_order -fileset sources_1

puts "INT8 demo schematic project:"
puts "  root  : $repo_root"
puts "  files : [llength $rtl_files]"
puts "  top   : soc_top"
puts "  note  : real conv2d_int8_axi_slave.v is excluded; demo wrapper is used."

synth_design -rtl -name rtl_1 -top soc_top -part xc7a200tfbg676-2 -flatten_hierarchy none

set demo_cells [get_cells -hierarchical *u_conv2d_int8_demo_wrapper*]
puts "INT8 demo cells:"
puts $demo_cells
show_schematic $demo_cells
