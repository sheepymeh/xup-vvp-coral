# Sourced by Vivado_init.tcl, as each synthesis run starts its own process
source [file join [file dirname [info script]] .. project_context.tcl]
set_param general.maxThreads $XUP_SYNTHESIS_JOBS
set_param synth.maxThreads $XUP_SYNTHESIS_JOBS
