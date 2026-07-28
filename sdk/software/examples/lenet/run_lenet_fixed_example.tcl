proc lenet_fail {msg} {
    puts "ERROR: $msg"
    return -code error $msg
}

proc with_clean_python_env {script_body} {
    set had_pythonhome [info exists ::env(PYTHONHOME)]
    set had_pythonpath [info exists ::env(PYTHONPATH)]
    if {$had_pythonhome} { set old_pythonhome $::env(PYTHONHOME) }
    if {$had_pythonpath} { set old_pythonpath $::env(PYTHONPATH) }
    catch {unset ::env(PYTHONHOME)}
    catch {unset ::env(PYTHONPATH)}
    set rc [catch {uplevel 1 $script_body} result]
    if {$had_pythonhome} { set ::env(PYTHONHOME) $old_pythonhome }
    if {$had_pythonpath} { set ::env(PYTHONPATH) $old_pythonpath }
    if {$rc != 0} {
        return -code error $result
    }
    return $result
}

proc find_working_python {} {
    set candidates [list [list py -3] [list python] [list python3]]
    foreach cmd $candidates {
        set exe [auto_execok [lindex $cmd 0]]
        if {[llength $exe] == 0} {
            continue
        }
        set full_cmd [concat $exe [lrange $cmd 1 end]]
        set rc [catch {with_clean_python_env {exec {*}$full_cmd -c "import sys, encodings; print(sys.version.split()[0])"}} out]
        if {$rc == 0} {
            puts "Using Python: $full_cmd ($out)"
            return $full_cmd
        }
        puts "Skipping non-working Python candidate: $full_cmd"
        puts "  $out"
    }
    return [list]
}

proc lenet_mem_ready {dir} {
    set files [list image.mem conv1_w.mem conv1_b.mem conv2_w.mem conv2_b.mem fc_w.mem fc_b.mem target.mem]
    foreach f $files {
        if {![file exists [file join $dir $f]]} {
            return 0
        }
    }
    return 1
}

proc copy_lenet_mem {src_dir dst_dir} {
    set files [list image.mem conv1_w.mem conv1_b.mem conv2_w.mem conv2_b.mem fc_w.mem fc_b.mem target.mem manifest.txt]
    file delete -force $dst_dir
    file mkdir $dst_dir
    foreach f $files {
        set src [file join $src_dir $f]
        if {[file exists $src]} {
            file copy -force $src [file join $dst_dir $f]
        }
    }
}

proc parse_lenet_args {argv_list} {
    array set opts {
        image_index 0
        image_file ""
        image_target ""
        invert_image 0
        no_autocrop 0
        ink_threshold ""
    }

    set i 0
    while {$i < [llength $argv_list]} {
        set arg [lindex $argv_list $i]
        if {$arg eq "--image-file"} {
            incr i
            if {$i >= [llength $argv_list]} { lenet_fail "--image-file requires a path" }
            set opts(image_file) [lindex $argv_list $i]
        } elseif {$arg eq "--target"} {
            incr i
            if {$i >= [llength $argv_list]} { lenet_fail "--target requires a digit or -1" }
            set opts(image_target) [lindex $argv_list $i]
        } elseif {$arg eq "--invert"} {
            set opts(invert_image) 1
        } elseif {$arg eq "--no-autocrop"} {
            set opts(no_autocrop) 1
        } elseif {$arg eq "--ink-threshold"} {
            incr i
            if {$i >= [llength $argv_list]} { lenet_fail "--ink-threshold requires a value" }
            set opts(ink_threshold) [lindex $argv_list $i]
        } else {
            set opts(image_index) $arg
        }
        incr i
    }

    if {[info exists ::LENET_IMAGE_FILE]} { set opts(image_file) $::LENET_IMAGE_FILE }
    if {[info exists ::LENET_IMAGE_TARGET]} { set opts(image_target) $::LENET_IMAGE_TARGET }
    if {[info exists ::LENET_IMAGE_INVERT]} { set opts(invert_image) $::LENET_IMAGE_INVERT }
    if {[info exists ::LENET_IMAGE_NO_AUTOCROP]} { set opts(no_autocrop) $::LENET_IMAGE_NO_AUTOCROP }
    if {[info exists ::LENET_IMAGE_INK_THRESHOLD]} { set opts(ink_threshold) $::LENET_IMAGE_INK_THRESHOLD }

    return [array get opts]
}

set script_dir [file dirname [file normalize [info script]]]
set repo_root [file normalize [file join $script_dir "../../../.."]]
set work_dir [file normalize [file join $script_dir "obj/lenet_fixed_xsim"]]
set argv_list [list]
if {[info exists argv]} { set argv_list $argv }
array set opts [parse_lenet_args $argv_list]
set image_index $opts(image_index)
set image_file $opts(image_file)
set image_target $opts(image_target)
set invert_image $opts(invert_image)
set no_autocrop $opts(no_autocrop)
set ink_threshold $opts(ink_threshold)

file delete -force $work_dir
file mkdir $work_dir
cd $work_dir

set core_v [file join $repo_root "rtl/ip/lenet/lenet_fixed_core.v"]
set tb_v   [file join $repo_root "sim/lenet_fixed_core_tb.v"]
set gen_py [file join $script_dir "generate_lenet_mem.py"]
set mem_dir [file normalize [file join $work_dir "lenet_real_mem"]]
set fallback_mem_dir [file normalize [file join $script_dir "obj/lenet_fixed_mem"]]
set mem_dir_arg "./lenet_real_mem"

if {![file exists $core_v]} {
    lenet_fail "missing LeNet core RTL: $core_v"
}
if {![file exists $tb_v]} {
    lenet_fail "missing LeNet core testbench: $tb_v"
}
if {![file exists $gen_py]} {
    lenet_fail "missing LeNet mem generator: $gen_py"
}

if {$image_file ne ""} {
    set image_file [file normalize $image_file]
    if {![file exists $image_file]} {
        lenet_fail "image file does not exist: $image_file"
    }
}

set python_cmd [find_working_python]
set generated_mem 0
set external_image [expr {$image_file ne ""}]

if {[llength $python_cmd] != 0} {
    puts "Generating real LeNet mem files..."
    puts "  output     : $mem_dir"
    set gen_cmd [concat $python_cmd [list $gen_py --lenet-dir $script_dir --out-dir $mem_dir]]
    if {$external_image} {
        puts "  image_file : $image_file"
        lappend gen_cmd --image-file $image_file
        if {$image_target ne ""} {
            puts "  target     : $image_target"
            lappend gen_cmd --target $image_target
        } else {
            puts "  target     : unknown (-1)"
        }
        if {$invert_image != 0} {
            puts "  invert     : enabled"
            lappend gen_cmd --invert
        }
        if {$no_autocrop != 0} {
            puts "  autocrop   : disabled"
            lappend gen_cmd --no-autocrop
        }
        if {$ink_threshold ne ""} {
            puts "  threshold  : $ink_threshold"
            lappend gen_cmd --ink-threshold $ink_threshold
        }
    } else {
        puts "  image_index: $image_index"
        lappend gen_cmd --image-index $image_index
    }

    set gen_rc [catch {with_clean_python_env {exec {*}$gen_cmd 2>@1}} gen_out]
    puts $gen_out
    if {$gen_rc == 0} {
        set generated_mem 1
    } elseif {$external_image} {
        lenet_fail "failed to generate mem files from external image."
    } else {
        puts "WARNING: failed to generate LeNet mem files with Python."
    }
} elseif {$external_image} {
    lenet_fail "external image input requires a working Python executable."
} else {
    puts "WARNING: no working Python executable was found."
}

if {!$generated_mem} {
    if {$image_index != 0} {
        lenet_fail "IMAGE_INDEX=$image_index requires Python to regenerate mem files."
    }
    if {![lenet_mem_ready $fallback_mem_dir]} {
        lenet_fail "no generated mem files found at $fallback_mem_dir; install Python or generate mem files first."
    }
    puts "Using existing LeNet mem files: $fallback_mem_dir"
    copy_lenet_mem $fallback_mem_dir $mem_dir
}

if {![lenet_mem_ready $mem_dir]} {
    lenet_fail "LeNet mem files are incomplete in $mem_dir"
}
puts "  xsim mem path: $mem_dir_arg"

puts "Compiling fixed LeNet core real-data example only..."
puts "  RTL: $core_v"
puts "  TB : $tb_v"
set xvlog_rc [catch {exec xvlog -nolog $core_v $tb_v} xvlog_out]
puts $xvlog_out
if {$xvlog_rc != 0} {
    lenet_fail "xvlog failed."
}
set xelab_rc [catch {exec xelab -nolog -debug typical tb_lenet_fixed_core -snapshot tb_lenet_fixed_core_sim} xelab_out]
puts $xelab_out
if {$xelab_rc != 0} {
    lenet_fail "xelab failed."
}

puts "Running fixed LeNet core simulation with real weights/image..."
set sim_log [file join $work_dir "xsim_run.log"]
set rc [catch {exec xsim -nolog tb_lenet_fixed_core_sim -testplusarg USE_REAL_LENET=1 -testplusarg DUMP_IMAGE=1 -testplusarg LENET_MEM_DIR=$mem_dir_arg -runall} sim_out]
puts $sim_out

set fd [open $sim_log "w"]
puts $fd $sim_out
close $fd

if {$rc != 0} {
    lenet_fail "xsim returned a non-zero status. See $sim_log"
}
if {[string first {[MATMUL_TB]} $sim_out] >= 0} {
    lenet_fail "wrong testbench executed: MATMUL_TB output was detected."
}
if {[string first {[LENET_TB] PASS} $sim_out] < 0} {
    lenet_fail "PASS marker was not found in LeNet simulation output. See $sim_log"
}
if {[string first {[LENET_TB] RESULT:} $sim_out] < 0} {
    lenet_fail "RESULT marker was not found in LeNet simulation output. See $sim_log"
}

puts "Fixed LeNet real-data example passed."





