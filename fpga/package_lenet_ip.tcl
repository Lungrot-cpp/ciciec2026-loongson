# Package the fixed-parameter LeNet AXI wrapper as a local Vivado IP.
set script_dir [file dirname [file normalize [info script]]]
set repo_root  [file normalize [file join $script_dir ".."]]
set ip_dir     [file normalize [file join $script_dir "build/lenet_ip_package"]]

file delete -force $ip_dir
file mkdir $ip_dir

create_project -in_memory -part xc7a200tfbg676-1 lenet_ip_package
add_files -norecurse [list \
    [file join $repo_root "rtl/ip/lenet/lenet_fixed_core.v"] \
    [file join $repo_root "rtl/ip/lenet/lenet_axi_slave.v"] \
]
set_property top lenet_axi_slave [current_fileset]

ipx::package_project -root_dir $ip_dir -vendor user.org -library user -taxonomy /UserIP -force
set core [ipx::current_core]
set_property name lenet_fixed_axi $core
set_property display_name "Fixed LeNet AXI Accelerator" $core
set_property description "Fixed-shape LeNet accelerator with AXI register/configuration interface" $core
set_property vendor_display_name "User" $core
set_property version 1.0 $core
ipx::save_core $core

puts "Packaged LeNet IP: $ip_dir"
close_project
