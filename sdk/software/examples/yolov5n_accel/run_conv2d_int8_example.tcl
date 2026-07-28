proc conv_fail {msg} {
    puts "ERROR: $msg"
    return -code error $msg
}

set script_dir [file dirname [file normalize [info script]]]
set repo_root [file normalize [file join $script_dir "../../../.."]]
set work_dir [file normalize [file join $script_dir "obj/conv2d_int8_xsim"]]

file delete -force $work_dir
file mkdir $work_dir
cd $work_dir

set rtl_v [file join $repo_root "rtl/ip/conv2d_int8/conv2d_int8_axi_slave.v"]
set tb_v  [file join $repo_root "sim/conv2d_int8_axi_tb.v"]

if {![file exists $rtl_v]} {
    conv_fail "missing conv2d RTL: $rtl_v"
}
if {![file exists $tb_v]} {
    conv_fail "missing conv2d testbench: $tb_v"
}

puts "Compiling conv2d_int8 AXI example..."
puts "  RTL: $rtl_v"
puts "  TB : $tb_v"
set xvlog_rc [catch {exec xvlog -nolog $rtl_v $tb_v} xvlog_out]
puts $xvlog_out
if {$xvlog_rc != 0} {
    conv_fail "xvlog failed."
}

set xelab_rc [catch {exec xelab -nolog -debug typical tb_conv2d_int8_axi -snapshot tb_conv2d_int8_axi_sim} xelab_out]
puts $xelab_out
if {$xelab_rc != 0} {
    conv_fail "xelab failed."
}

puts "Running conv2d_int8 AXI simulation..."
set sim_log [file join $work_dir "xsim_run.log"]
set rc [catch {exec xsim -nolog tb_conv2d_int8_axi_sim -runall} sim_out]
puts $sim_out
set fd [open $sim_log "w"]
puts $fd $sim_out
close $fd

if {$rc != 0} {
    conv_fail "xsim returned a non-zero status. See $sim_log"
}
if {[string first {[CONV2D_TB] PASS} $sim_out] < 0} {
    conv_fail "PASS marker was not found. See $sim_log"
}

puts "conv2d_int8 AXI example passed."
