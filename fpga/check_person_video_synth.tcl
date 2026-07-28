open_project ./person_video_project/person_video.xpr
reset_run synth_1
launch_runs synth_1
wait_on_run synth_1
puts "synth_1 status: [get_property STATUS [get_runs synth_1]]"
close_project
exit 0
