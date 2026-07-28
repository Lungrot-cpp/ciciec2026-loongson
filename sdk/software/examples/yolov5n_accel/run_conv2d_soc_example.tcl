proc conv_soc_fail {msg} {
    puts "ERROR: $msg"
    return -code error $msg
}

proc collect_verilog {dir} {
    set out [list]
    foreach item [glob -nocomplain -directory $dir *] {
        if {[file isdirectory $item]} {
            set out [concat $out [collect_verilog $item]]
        } elseif {[file extension $item] eq ".v"} {
            set name [file tail $item]
            if {$name ne "clk_pll_sim_netlist.v"} {
                lappend out [file normalize $item]
            }
        }
    }
    return $out
}

set script_dir [file dirname [file normalize [info script]]]
set repo_root [file normalize [file join $script_dir "../../../.."]]
set work_dir [file normalize [file join $script_dir "obj/conv2d_soc_xsim"]]
set timeout_cycles 80000000
if {[info exists argv] && [llength $argv] > 0} {
    set timeout_cycles [lindex $argv 0]
}
if {[info exists ::env(CONV_SOC_TIMEOUT_CYCLES)]} {
    set timeout_cycles $::env(CONV_SOC_TIMEOUT_CYCLES)
}
set local_mif [file normalize [file join $script_dir "obj/axi_ram.mif"]]
set sdk_mif [file normalize [file join $repo_root "sdk/axi_ram.mif"]]

if {![file exists $local_mif]} {
    conv_soc_fail "missing $local_mif; run make conv2d_soc_image first."
}
file copy -force $local_mif $sdk_mif
puts "Copied software image: $local_mif -> $sdk_mif"

if {[file exists $work_dir]} {
    set delete_rc [catch {file delete -force $work_dir} delete_msg]
    if {$delete_rc != 0} {
        set fallback_dir [file normalize [file join $script_dir "obj/conv2d_soc_xsim_[clock seconds]"]]
        puts "WARNING: could not delete old work dir: $work_dir"
        puts "WARNING: $delete_msg"
        puts "WARNING: using fallback work dir: $fallback_dir"
        set work_dir $fallback_dir
    }
}
file mkdir $work_dir
cd $work_dir

set rtl_files [collect_verilog [file join $repo_root "rtl"]]
set sim_files [list \
    [file normalize [file join $repo_root "sim/sram.v"]] \
    [file normalize [file join $repo_root "sim/conv2d_soc_tb.v"]] \
]

set filelist [file join $work_dir "conv2d_soc_xvlog.f"]
set fl [open $filelist "w"]
foreach f $rtl_files {
    puts $fl $f
}
foreach f $sim_files {
    puts $fl $f
}
close $fl

puts "Compiling conv2d SoC simulation..."
puts "  RTL files: [llength $rtl_files]"
puts "  TB files : [llength $sim_files]"
puts "  filelist : $filelist"
set xvlog_rc [catch {exec xvlog -nolog -i [file join $repo_root "rtl"] -f $filelist} xvlog_out]
puts $xvlog_out
if {$xvlog_rc != 0} {
    conv_soc_fail "xvlog failed."
}

set xelab_rc [catch {exec xelab -nolog -timescale 1ns/1ps -debug typical tb_conv2d_soc -snapshot tb_conv2d_soc_sim} xelab_out]
puts $xelab_out
if {$xelab_rc != 0} {
    conv_soc_fail "xelab failed."
}

puts "Running conv2d SoC simulation..."
puts "  timeout cycles: $timeout_cycles"
set sim_log [file join $work_dir "xsim_run.log"]
set rc [catch {exec xsim -nolog tb_conv2d_soc_sim -testplusarg TIMEOUT_CYCLES=$timeout_cycles -runall} sim_out]
puts $sim_out
set fd [open $sim_log "w"]
puts $fd $sim_out
close $fd

if {$rc != 0} {
    conv_soc_fail "xsim returned a non-zero status. See $sim_log"
}
if {[string first {CONV_PASS} $sim_out] < 0} {
    conv_soc_fail "CONV_PASS was not found in SoC UART output. See $sim_log"
}
if {[string first {[CONV_SOC_TB] PASS} $sim_out] < 0} {
    conv_soc_fail "testbench PASS marker was not found. See $sim_log"
}

puts "conv2d SoC example passed."
