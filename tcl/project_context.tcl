# Settings shared by project setup/run hooks
set root_dir [file normalize [file join [file dirname [info script]] ..]]
source [file join $root_dir tcl utils.tcl]
source [file join $root_dir config board.tcl]
source [file join $root_dir config build_settings.tcl]
source [file join $root_dir generated memory_map.tcl]

# RVV/VME cores both include RVV
set XUP_RVV_ENABLED [expr {$XUP_CORE_TYPE ne "scalar"}]
set XUP_VME_ENABLED [expr {$XUP_CORE_TYPE eq "vme"}]
# Core cell's synthesis run
set XUP_CORE_SYNTH_RUN core_bd_core_0_synth_1
switch -- $XUP_CORE_TYPE {
    scalar { set XUP_FABRIC_HZ $XUP_SCALAR_FABRIC_HZ }
    rvv { set XUP_FABRIC_HZ $XUP_RVV_FABRIC_HZ }
    vme { set XUP_FABRIC_HZ $XUP_VME_FABRIC_HZ }
}

set XUP_PCIE_ENABLED [expr {$XUP_PCIE ne "none"}]
if {$XUP_PCIE_ENABLED} {
    source [file join $root_dir config pcie_xdma.tcl]
}

# Read run outputs from FuseSoC's exported source tree
set xup_work_dir [file normalize [file join $root_dir .. .. ..]]
set release_dir [file join $xup_work_dir release]
set report_dir [file join $xup_work_dir reports]

# External memory banks
source [file join $root_dir tcl setup extmem_backend.tcl]
switch -- $XUP_EXT_MEM {
    bram - uram {
        set XUP_EXTMEM_BANKS [extmem_backend::onchip::split_aligned_banks $XUP_EXTERNAL_BASE \
            $XUP_EXT_MEM $XUP_EXTERNAL_SIZE]
    }
    dram {
        source [file join $root_dir tcl setup extmem_backends dram.tcl]
        source [file join $root_dir config dimm_mig.tcl]
        set XUP_EXTMEM_BANKS [list [dict create \
            kind dram \
            prefix extmem \
            base $XUP_EXTERNAL_BASE \
            size $XUP_EXTERNAL_SIZE \
        ]]
    }
    default {
        error "Unknown memory backend: $XUP_EXT_MEM"
    }
}

file mkdir $release_dir $report_dir
