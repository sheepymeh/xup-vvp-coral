source [file join [file dirname [info script]] .. project_context.tcl]
# Core run is left to synth_1, it needs the memory to itself
set runs [get_runs -filter "IS_SYNTHESIS && NAME != synth_1 && NAME != $XUP_CORE_SYNTH_RUN"]
launch_runs $runs -jobs $XUP_IP_SYNTHESIS_JOBS
wait_on_runs $runs
foreach run $runs {
    if {[get_property PROGRESS $run] ne "100%"} {
        error "IP synthesis run $run failed: [get_property STATUS $run]"
    }
}
