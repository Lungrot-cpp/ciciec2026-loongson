proc y5_fail {msg} {
    puts "ERROR: $msg"
    return -code error $msg
}

set script_dir [file dirname [file normalize [info script]]]
set repo_root [file normalize [file join $script_dir "../../../.."]]
set work_dir [file normalize [file join $script_dir "obj/yolov5n_first_conv_xsim"]]
set vec_dir [file normalize [file join $script_dir "obj/yolov5n_first_conv"]]

if {[info exists argv] && [llength $argv] > 0} {
    set vec_dir [file normalize [lindex $argv 0]]
}

set required_files [list \
    "input_words.mem" \
    "weight_words.mem" \
    "bias_words.mem" \
    "expected_words.mem" \
    "yolov5n_first_conv_cfg.vh" \
]

foreach name $required_files {
    set f [file join $vec_dir $name]
    if {![file exists $f]} {
        y5_fail "missing $f; run prepare_yolov5n_first_conv.py first."
    }
}

file delete -force $work_dir
file mkdir $work_dir
foreach name $required_files {
    file copy -force [file join $vec_dir $name] [file join $work_dir $name]
}
cd $work_dir

set rtl_v [file join $repo_root "rtl/ip/conv2d_int8/conv2d_int8_axi_slave.v"]
set tb_v  [file join $repo_root "sim/conv2d_int8_yolov5n_tb.v"]

if {![file exists $rtl_v]} {
    y5_fail "missing conv2d RTL: $rtl_v"
}
if {![file exists $tb_v]} {
    y5_fail "missing YOLOv5n first-conv testbench: $tb_v"
}

puts "Compiling YOLOv5n first-conv conv2d_int8 example..."
puts "  RTL    : $rtl_v"
puts "  TB     : $tb_v"
puts "  vectors: $vec_dir"
set xvlog_rc [catch {exec xvlog -nolog -i $work_dir $rtl_v $tb_v} xvlog_out]
puts $xvlog_out
if {$xvlog_rc != 0} {
    y5_fail "xvlog failed."
}

set xelab_rc [catch {exec xelab -nolog -debug typical tb_conv2d_int8_yolov5n -snapshot tb_conv2d_int8_yolov5n_sim} xelab_out]
puts $xelab_out
if {$xelab_rc != 0} {
    y5_fail "xelab failed."
}

puts "Running YOLOv5n first-conv simulation..."
set sim_log [file join $work_dir "xsim_run.log"]
set rc [catch {exec xsim -nolog tb_conv2d_int8_yolov5n_sim -runall} sim_out]
puts $sim_out
set fd [open $sim_log "w"]
puts $fd $sim_out
close $fd

if {$rc != 0} {
    y5_fail "xsim returned a non-zero status. See $sim_log"
}
if {[string first {[Y5_FIRST_CONV_TB] PASS} $sim_out] < 0} {
    y5_fail "PASS marker was not found. See $sim_log"
}

puts "YOLOv5n first-conv conv2d_int8 example passed."
