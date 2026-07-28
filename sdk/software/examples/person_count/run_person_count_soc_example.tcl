proc person_fail {msg} {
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
set work_dir [file normalize [file join $script_dir "obj/person_count_soc_xsim"]]
set local_mif [file normalize [file join $script_dir "obj/axi_ram.mif"]]
set sdk_mif [file normalize [file join $repo_root "sdk/axi_ram.mif"]]

if {![file exists $local_mif]} {
    person_fail "missing $local_mif; run `make` in sdk/software/examples/person_count first."
}
file copy -force $local_mif $sdk_mif
puts "Copied software image: $local_mif -> $sdk_mif"

file delete -force $work_dir
file mkdir $work_dir
cd $work_dir

set rtl_files [collect_verilog [file join $repo_root "rtl"]]
set sim_files [list \
    [file normalize [file join $repo_root "sim/sram.v"]] \
    [file normalize [file join $repo_root "sim/person_count_soc_tb.v"]] \
]

set filelist [file join $work_dir "person_count_soc_xvlog.f"]
set fl [open $filelist "w"]
foreach f $rtl_files {
    puts $fl $f
}
foreach f $sim_files {
    puts $fl $f
}
close $fl

puts "Compiling Person Count SoC simulation..."
puts "  RTL files: [llength $rtl_files]"
puts "  TB files : [llength $sim_files]"
puts "  filelist : $filelist"
set xvlog_rc [catch {exec xvlog -nolog -i [file join $repo_root "rtl"] -f $filelist} xvlog_out]
puts $xvlog_out
if {$xvlog_rc != 0} {
    person_fail "xvlog failed."
}

set xelab_rc [catch {exec xelab -nolog -timescale 1ns/1ps -debug typical tb_person_count_soc -snapshot tb_person_count_soc_sim} xelab_out]
puts $xelab_out
if {$xelab_rc != 0} {
    person_fail "xelab failed."
}

puts "Running Person Count SoC simulation..."
set sim_log [file join $work_dir "xsim_run.log"]
set rc [catch {exec xsim -nolog tb_person_count_soc_sim -testplusarg TIMEOUT_CYCLES=80000000 -runall} sim_out]
puts $sim_out
set fd [open $sim_log "w"]
puts $fd $sim_out
close $fd

if {$rc != 0} {
    person_fail "xsim returned a non-zero status. See $sim_log"
}
if {[string first {PERSON_PASS} $sim_out] < 0} {
    person_fail "PERSON_PASS was not found in SoC UART output. See $sim_log"
}
if {[string first {[PERSON_SOC_TB] PASS} $sim_out] < 0} {
    person_fail "testbench PASS marker was not found. See $sim_log"
}

puts "Person Count SoC example passed."
