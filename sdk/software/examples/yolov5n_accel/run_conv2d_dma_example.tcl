proc dma_fail {msg} {
    puts "ERROR: $msg"
    return -code error $msg
}

set script_dir [file dirname [file normalize [info script]]]
set repo_root [file normalize [file join $script_dir "../../../.."]]
set work_dir [file normalize [file join $script_dir "obj/conv2d_dma_xsim"]]
file delete -force $work_dir
file mkdir $work_dir
cd $work_dir

set rtl_v [file join $repo_root "rtl/ip/conv2d_int8/conv2d_int8_axi_slave.v"]
set tb_v  [file join $repo_root "sim/conv2d_int8_dma_tb.v"]
puts "Compiling conv2d_int8 DMA example..."
set xvlog_rc [catch {exec xvlog -nolog $rtl_v $tb_v} xvlog_out]
puts $xvlog_out
if {$xvlog_rc != 0} { dma_fail "xvlog failed." }
set xelab_rc [catch {exec xelab -nolog -debug typical tb_conv2d_int8_dma -snapshot tb_conv2d_int8_dma_sim} xelab_out]
puts $xelab_out
if {$xelab_rc != 0} { dma_fail "xelab failed." }
puts "Running conv2d_int8 DMA simulation..."
set rc [catch {exec xsim -nolog tb_conv2d_int8_dma_sim -runall} sim_out]
puts $sim_out
if {$rc != 0} { dma_fail "xsim returned a non-zero status." }
if {[string first {[DMA_TB] PASS} $sim_out] < 0} { dma_fail "PASS marker was not found." }
puts "conv2d_int8 DMA example passed."