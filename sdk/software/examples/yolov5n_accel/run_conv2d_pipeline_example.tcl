proc pipe_fail {msg} {
    puts "ERROR: $msg"
    return -code error $msg
}

set script_dir [file dirname [file normalize [info script]]]
set repo_root [file normalize [file join $script_dir "../../../.."]]
set work_dir [file normalize [file join $script_dir "obj/conv2d_pipeline_xsim"]]
set vec_dir [file normalize [file join $script_dir "obj/yolov5n_first_conv"]]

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
        pipe_fail "missing $f; run make prepare_first_conv first."
    }
}

file delete -force $work_dir
file mkdir $work_dir
foreach name $required_files {
    file copy -force [file join $vec_dir $name] [file join $work_dir $name]
}
cd $work_dir

set rtl_v [file join $repo_root "rtl/ip/conv2d_int8/conv2d_int8_axi_slave.v"]
set tb_v  [file join $repo_root "sim/conv2d_int8_pipeline_tb.v"]

if {![file exists $rtl_v]} {
    pipe_fail "missing conv2d RTL: $rtl_v"
}
if {![file exists $tb_v]} {
    pipe_fail "missing pipeline testbench: $tb_v"
}

puts "Compiling conv2d_int8 pipeline example..."
puts "  RTL    : $rtl_v"
puts "  TB     : $tb_v"
puts "  vectors: $vec_dir"
set xvlog_rc [catch {exec xvlog -nolog -i $work_dir $rtl_v $tb_v} xvlog_out]
puts $xvlog_out
if {$xvlog_rc != 0} {
    pipe_fail "xvlog failed."
}

set xelab_rc [catch {exec xelab -nolog -debug typical tb_conv2d_int8_pipeline -snapshot tb_conv2d_int8_pipeline_sim} xelab_out]
puts $xelab_out
if {$xelab_rc != 0} {
    pipe_fail "xelab failed."
}

puts "Running conv2d_int8 pipeline simulation..."
set sim_log [file join $work_dir "xsim_run.log"]
set rc [catch {exec xsim -nolog tb_conv2d_int8_pipeline_sim -runall} sim_out]
puts $sim_out
set fd [open $sim_log "w"]
puts $fd $sim_out
close $fd

if {$rc != 0} {
    pipe_fail "xsim returned a non-zero status. See $sim_log"
}
if {[string first {[PIPE_TB] PASS} $sim_out] < 0} {
    pipe_fail "PASS marker was not found. See $sim_log"
}

puts "conv2d_int8 pipeline example passed."
