# FuseSoC/Edalize entry point
source [file join [file dirname [info script]] project_context.tcl]

if {$XUP_FABRIC_HZ % 1000000 != 0} {
    error "Clock generator requires a whole-MHz fabric frequency"
}
if {$XUP_REFERENCE_HZ != 100000000} {
    error "Upstream UltraScale+ clock generator requires a 100 MHz reference"
}

# Add project sources
set_property target_language Verilog [current_project]
set_property simulator_language Mixed [current_project]
set_property source_mgmt_mode All [current_project]
set_property include_dirs [list [file join $root_dir generated]] [current_fileset]
# Register generated SystemVerilog header for block-design parsing
add_files -norecurse [file join $root_dir generated memory_map.svh]

if {$XUP_EXT_MEM eq "dram"} {
    # OOC module pins appear after linking
    set dimm_timing [get_files -quiet *dimm_timing.xdc]
    if {[llength $dimm_timing] != 1} {
        error "Expected 1 DIMM timing constraint"
    }
    set_property USED_IN_SYNTHESIS false $dimm_timing
    set_property USED_IN_IMPLEMENTATION true $dimm_timing
}

set pending_gate [open [file join $report_dir build_gates.txt] w]
puts $pending_gate "result=NOT_RUN"
close $pending_gate

# IP runs created afterwards look up and fill the cache
if {$XUP_IP_CACHE ne ""} {
    file mkdir $XUP_IP_CACHE
    config_ip_cache -use_cache_location $XUP_IP_CACHE
}

# Add core design/synthesis hook
source [file join $root_dir tcl setup create_core_design.tcl]
set_property top xup_core_top [current_fileset]
update_compile_order -fileset sources_1
if {$XUP_VME_ENABLED} {
    # Flattening the VME core runs out of memory at 62 GB
    set_property STEPS.SYNTH_DESIGN.ARGS.FLATTEN_HIERARCHY none [get_runs $XUP_CORE_SYNTH_RUN]
}
set_property STEPS.SYNTH_DESIGN.TCL.POST [file join $root_dir tcl synthesis synthesis.tcl] [get_runs {synth_1}]
if {$XUP_BUILD_PROFILE eq "debug"} {
    set_property STRATEGY Flow_RuntimeOptimized [get_runs {synth_1}]
}

# Write build-configuration reports
report_ip_status -file [file join $report_dir ip_status.rpt]
write_bd_tcl -force [file join $report_dir ${xup_bd_name}_generated.tcl]
set configuration [open [file join $report_dir build_configuration.txt] w]
puts $configuration "core=$XUP_CORE_TYPE\ncore_module=$XUP_CORE_MODULE\npcie=$XUP_PCIE\next_mem=$XUP_EXT_MEM\nexternal_bytes=$XUP_EXTERNAL_SIZE\njobs=$XUP_SYNTHESIS_JOBS\npart=$XUP_FPGA_PART\nvivado=[version -short]\nreference_hz=$XUP_REFERENCE_HZ\nfabric_hz=$XUP_FABRIC_HZ\nproject_file=[current_project].xpr"
foreach ip [get_ips] {
    puts $configuration "ip=[get_property NAME $ip] vlnv=[get_property IPDEF $ip]"
}
foreach bank $XUP_EXTMEM_BANKS {
    puts $configuration "extmem_bank=$bank"
}
puts $configuration "profile=$XUP_BUILD_PROFILE\nsynthesis_strategy=[get_property STRATEGY [get_runs {synth_1}]]"
if {$XUP_PCIE_ENABLED} {
    puts $configuration "pcie_lanes=$XUP_PCIE_LANES\npcie_axi_bits=$XUP_PCIE_AXI_BITS\npcie_axi_mhz=$XUP_PCIE_AXI_MHZ"
}
close $configuration
