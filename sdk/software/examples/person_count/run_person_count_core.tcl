proc person_fail {msg} {
    puts "ERROR: $msg"
    return -code error $msg
}

set script_dir [file dirname [file normalize [info script]]]
set repo_root [file normalize [file join $script_dir "../../../.."]]
set work_dir [file normalize [file join $script_dir "obj/person_count_xsim"]]
set local_det_mem [file normalize [file join $script_dir "obj/detections.mem"]]
set det_mem_arg ""
set expected_count ""
set conf_thres ""

if {[info exists ::PERSON_DET_MEM]} {
    set local_det_mem [file normalize $::PERSON_DET_MEM]
}
if {[info exists ::PERSON_EXPECTED_COUNT]} {
    set expected_count $::PERSON_EXPECTED_COUNT
}
if {[info exists ::PERSON_CONF_THRES]} {
    set conf_thres $::PERSON_CONF_THRES
}

file delete -force $work_dir
file mkdir $work_dir
cd $work_dir

if {[file exists $local_det_mem]} {
    file copy -force $local_det_mem [file join $work_dir "detections.mem"]
    set det_mem_arg "./detections.mem"
    if {$expected_count eq ""} {
        set expected_count 4
    }
    if {$conf_thres eq ""} {
        set conf_thres 250
    }
    puts "Using detection mem: $local_det_mem"
} else {
    puts "No detection mem found at $local_det_mem; using built-in test vectors."
}

set core_v [file normalize [file join $repo_root "rtl/ip/person_count/person_count_core.v"]]
set tb_v   [file normalize [file join $repo_root "sim/person_count_core_tb.v"]]

if {![file exists $core_v]} {
    person_fail "missing person_count core RTL: $core_v"
}
if {![file exists $tb_v]} {
    person_fail "missing person_count testbench: $tb_v"
}

puts "Compiling person_count core example..."
puts "  RTL: $core_v"
puts "  TB : $tb_v"
set xvlog_rc [catch {exec xvlog -nolog $core_v $tb_v} xvlog_out]
puts $xvlog_out
if {$xvlog_rc != 0} {
    person_fail "xvlog failed."
}

set xelab_rc [catch {exec xelab -nolog -debug typical tb_person_count_core -snapshot tb_person_count_core_sim} xelab_out]
puts $xelab_out
if {$xelab_rc != 0} {
    person_fail "xelab failed."
}

puts "Running person_count core simulation..."
set sim_log [file join $work_dir "xsim_run.log"]
set xsim_cmd [list xsim -nolog tb_person_count_core_sim]
if {$det_mem_arg ne ""} {
    lappend xsim_cmd -testplusarg "PERSON_DET_MEM=$det_mem_arg"
    lappend xsim_cmd -testplusarg "PERSON_EXPECTED_COUNT=$expected_count"
    lappend xsim_cmd -testplusarg "PERSON_CONF_THRES=$conf_thres"
}
lappend xsim_cmd -runall
set rc [catch {exec {*}$xsim_cmd} sim_out]
puts $sim_out
set fd [open $sim_log "w"]
puts $fd $sim_out
close $fd

if {$rc != 0} {
    person_fail "xsim returned a non-zero status. See $sim_log"
}
if {[string first {[PERSON_TB] PASS} $sim_out] < 0} {
    person_fail "PASS marker was not found. See $sim_log"
}
if {[string first {[PERSON_TB] RESULT:} $sim_out] < 0} {
    person_fail "RESULT marker was not found. See $sim_log"
}

puts "Person count core example passed."
