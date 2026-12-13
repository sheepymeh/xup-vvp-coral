# Connect shell/external memory to CoralNPU
set xup_bd_name core_bd
source [file join $root_dir tcl setup create_jtag_fabric.tcl]
set_property CONFIG.FEATURES \
    [expr {1 | ($XUP_RVV_ENABLED << 1) | ($XUP_VME_ENABLED << 2)}] \
    [get_bd_cells {status}]

create_bd_cell -type module -reference dma_axi dma
foreach {name inputs outputs} {core_access 2 1 dma_memory 1 2} {
    create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 $name
    set_property -dict [list CONFIG.NUM_SI $inputs CONFIG.NUM_MI $outputs CONFIG.NUM_CLKS 1] [get_bd_cells $name]
    connect_bd_net [get_bd_ports fabric_clk] [get_bd_pins $name/aclk]
    connect_bd_net [get_bd_ports fabric_aresetn] [get_bd_pins $name/aresetn]
}
connect_bd_net [get_bd_ports fabric_clk] [get_bd_pins dma/aclk]
connect_bd_net [get_bd_ports fabric_aresetn] [get_bd_pins dma/aresetn]

# Boot from ITCM. Disable external interrupts/debug requests
create_bd_cell -type module -reference core_mini_axi core
foreach {name width value} {
    core_zero 1 0
    core_zero_op 2 0
    core_zero_word 32 0
    core_one 1 1
} {
    create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 $name
    set_property -dict [list CONFIG.CONST_WIDTH $width CONFIG.CONST_VAL $value] [get_bd_cells $name]
}
connect_bd_net \
    [get_bd_pins {core_zero/dout}] \
    [get_bd_pins {core/irq}] \
    [get_bd_pins {core/timer_irq}] \
    [get_bd_pins {core/software_irq}] \
    [get_bd_pins {core/dm_req_valid}] \
    [get_bd_pins {core/te}]
connect_bd_net \
    [get_bd_pins {core_zero_op/dout}] \
    [get_bd_pins {core/dm_req_op}]
connect_bd_net \
    [get_bd_pins {core_zero_word/dout}] \
    [get_bd_pins {core/boot_addr}] \
    [get_bd_pins {core/dm_req_address}] \
    [get_bd_pins {core/dm_req_data}]
connect_bd_net \
    [get_bd_pins {core_one/dout}] \
    [get_bd_pins {core/dm_rsp_ready}]

create_bd_cell -type ip -vlnv xilinx.com:ip:axi_dwidth_converter:2.1 jtag_core_width_converter
# Pack only modifiable (AxCACHE[1]) transfers
set_property -dict [list \
    CONFIG.ACLK_ASYNC 0 \
    CONFIG.ADDR_WIDTH 32 \
    CONFIG.FIFO_MODE 0 \
    CONFIG.MI_DATA_WIDTH 128 \
    CONFIG.PACKING_LEVEL 1 \
    CONFIG.PROTOCOL AXI4 \
    CONFIG.READ_WRITE_MODE READ_WRITE \
    CONFIG.SI_DATA_WIDTH 32 \
    CONFIG.SI_ID_WIDTH 6 \
] [get_bd_cells {jtag_core_width_converter}]

# Arbitrate memory and DMA register access between core/JTAG/DMA/XDMA
create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 extmem_interconnect
set_property -dict [list \
    CONFIG.NUM_SI 3 \
    CONFIG.NUM_MI 2 \
    CONFIG.NUM_CLKS 1 \
] [get_bd_cells {extmem_interconnect}]
# All external memory traffic passes one latency model/monitor, then fans out to banks
create_bd_cell -type module -reference axi_mem_delay extmem_delay
connect_bd_intf_net [get_bd_intf_pins extmem_interconnect/M00_AXI] [get_bd_intf_pins extmem_delay/S_AXI]
connect_bd_net [get_bd_pins status/extmem_delay] [get_bd_pins extmem_delay/delay]
connect_bd_net [get_bd_pins status/extmem_rate] [get_bd_pins extmem_delay/rate]
connect_bd_net [get_bd_pins extmem_delay/active_delay] [get_bd_pins status/extmem_active_delay]
connect_bd_net [get_bd_pins extmem_delay/counters] [get_bd_pins status/extmem_counters]
set bank_count [llength $XUP_EXTMEM_BANKS]
set bank_ports [list [get_bd_intf_pins extmem_delay/M_AXI]]
if {$bank_count > 1} {
    create_bd_cell -type ip -vlnv xilinx.com:ip:smartconnect:1.0 extmem_bank_interconnect
    set_property -dict [list CONFIG.NUM_SI 1 CONFIG.NUM_MI $bank_count CONFIG.NUM_CLKS 1] \
        [get_bd_cells {extmem_bank_interconnect}]
    connect_bd_intf_net [get_bd_intf_pins extmem_delay/M_AXI] [get_bd_intf_pins extmem_bank_interconnect/S00_AXI]
    connect_bd_net [get_bd_ports {fabric_clk}] [get_bd_pins {extmem_bank_interconnect/aclk}]
    connect_bd_net [get_bd_ports {fabric_aresetn}] [get_bd_pins {extmem_bank_interconnect/aresetn}]
    set bank_ports {}
    for {set index 0} {$index < $bank_count} {incr index} {
        lappend bank_ports [get_bd_intf_pins [format extmem_bank_interconnect/M%02d_AXI $index]]
    }
}
set extmem_banks {}
foreach bank $XUP_EXTMEM_BANKS {
    set memory_bank [extmem_backend::create_bank [dict get $bank kind] [dict get $bank prefix] 128 [dict get $bank size]]
    dict set memory_bank base [dict get $bank base]
    set index [llength $extmem_banks]
    connect_bd_intf_net [lindex $bank_ports $index] [dict get $memory_bank axi]
    connect_bd_net [get_bd_ports {fabric_clk}] {*}[dict get $memory_bank clock_pins]
    connect_bd_net [get_bd_ports {fabric_aresetn}] {*}[dict get $memory_bank reset_pins]
    lappend extmem_banks $memory_bank
}
# On-chip banks share fabric reset and become ready together
# DRAM uses one MIG window, no bank splitting needed
connect_bd_net [dict get [lindex $extmem_banks 0] ready_pin] [get_bd_pins {status/extmem_ready}]

# Host-to-width converter
connect_bd_intf_net [get_bd_intf_pins {jtag_interconnect/M01_AXI}] [get_bd_intf_pins {jtag_core_width_converter/S_AXI}]
# Width converter to core (ITCM/DTCM/CSR)
connect_bd_intf_net [get_bd_intf_pins jtag_core_width_converter/M_AXI] [get_bd_intf_pins core_access/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins core_access/M00_AXI] [get_bd_intf_pins core/S_AXI]
connect_bd_intf_net [get_bd_intf_pins dma/M_AXI] [get_bd_intf_pins dma_memory/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins dma_memory/M00_AXI] [get_bd_intf_pins core_access/S01_AXI]
connect_bd_intf_net [get_bd_intf_pins dma_memory/M01_AXI] [get_bd_intf_pins extmem_interconnect/S02_AXI]
connect_bd_intf_net [get_bd_intf_pins extmem_interconnect/M01_AXI] [get_bd_intf_pins dma/S_AXI]
# Host-to-external memory path
connect_bd_intf_net [get_bd_intf_pins {jtag_interconnect/M02_AXI}] [get_bd_intf_pins {extmem_interconnect/S00_AXI}]
# Core-to-external memory path
connect_bd_intf_net [get_bd_intf_pins {core/M_AXI}] [get_bd_intf_pins {extmem_interconnect/S01_AXI}]
# JTAG AXI enters top through S_AXI_HOST
set extmem_address_spaces [list [get_bd_addr_spaces {S_AXI_HOST}] [get_bd_addr_spaces {core/M_AXI}] [get_bd_addr_spaces {dma/M_AXI}]]
if {$XUP_PCIE_ENABLED} {
    source [file join $root_dir tcl setup pcie_host.tcl]
    lappend extmem_address_spaces [xup_pcie::attach]
}

# Connect clock/reset/fault signals
connect_bd_net \
    [get_bd_ports {fabric_clk}] \
    [get_bd_pins {core/aclk}] \
    [get_bd_pins {jtag_core_width_converter/s_axi_aclk}] \
    [get_bd_pins {extmem_interconnect/aclk}] \
    [get_bd_pins {extmem_delay/aclk}]
connect_bd_net \
    [get_bd_ports {fabric_aresetn}] \
    [get_bd_pins {core/aresetn}] \
    [get_bd_pins {jtag_core_width_converter/s_axi_aresetn}] \
    [get_bd_pins {extmem_interconnect/aresetn}] \
    [get_bd_pins {extmem_delay/aresetn}]
connect_bd_net \
    [get_bd_pins {core/fault}] \
    [get_bd_pins {status/core_fault}]

# Pass global memory addresses through fabric without translation
set jtag_address_space [get_bd_addr_spaces {S_AXI_HOST}]
set core_address_space [get_bd_addr_spaces {core/M_AXI}]
if {[llength $jtag_address_space] != 1 || [llength $core_address_space] != 1} {
    error "Expected one host/core manager address space. Found host='$jtag_address_space' core='$core_address_space' available='[get_bd_addr_spaces]'"
}
set core_segment [get_bd_addr_segs {core/S_AXI/reg0}]
# Core internal-memory regions
foreach {name base size} [list \
    itcm $XUP_ITCM_BASE $XUP_ITCM_SIZE \
    dtcm $XUP_DTCM_BASE $XUP_DTCM_SIZE \
    csr $XUP_CORE_CSR_BASE $XUP_CORE_CSR_SIZE \
] {
    create_bd_addr_seg -range $size -offset $base $jtag_address_space $core_segment SEG_core_$name
}
# DMA accesses TCM through the core's AXI slave port
foreach {name base size} [list itcm $XUP_ITCM_BASE $XUP_ITCM_SIZE dtcm $XUP_DTCM_BASE $XUP_DTCM_SIZE] {
    create_bd_addr_seg -range $size -offset $base [get_bd_addr_spaces dma/M_AXI] $core_segment SEG_dma_$name
}
set dma_register_spaces [list $jtag_address_space $core_address_space]
# XDMA shares DMA path, add CSR for host comands
if {$XUP_PCIE_ENABLED} {
    foreach {name base size} [list \
        itcm $XUP_ITCM_BASE $XUP_ITCM_SIZE \
        dtcm $XUP_DTCM_BASE $XUP_DTCM_SIZE \
        csr $XUP_CORE_CSR_BASE $XUP_CORE_CSR_SIZE \
    ] {
        create_bd_addr_seg -range $size -offset $base [get_bd_addr_spaces pcie_xdma/M_AXI] $core_segment SEG_pcie_$name
    }
    # xup_pcie::attach reroutes status, reassign JTAG
    foreach space [list $jtag_address_space [get_bd_addr_spaces dma/M_AXI] [get_bd_addr_spaces pcie_xdma/M_AXI]] {
        assign_bd_address -offset $XUP_SHELL_BASE -range $XUP_SHELL_SIZE -target_address_space $space [get_bd_addr_segs {status/S_AXI/reg0}] -force
    }
    lappend dma_register_spaces [get_bd_addr_spaces pcie_xdma/M_AXI]
}
foreach space $dma_register_spaces {
    assign_bd_address -offset $XUP_DMA_BASE -range $XUP_DMA_SIZE -target_address_space $space [get_bd_addr_segs dma/S_AXI/reg0] -force
}
# Prevent DMA from reprogramming mid transfer
exclude_bd_addr_seg -target_address_space [get_bd_addr_spaces dma/M_AXI] [get_bd_addr_segs dma/S_AXI/reg0]
# External memory region: managers see one aligned power-of-two window, the delay model maps banks
foreach space $extmem_address_spaces {
    assign_bd_address -offset $XUP_EXTERNAL_WINDOW_BASE -range $XUP_EXTERNAL_WINDOW_SIZE -target_address_space $space \
        [get_bd_addr_segs extmem_delay/S_AXI/reg0] -force
}
foreach memory_bank $extmem_banks {
    assign_bd_address -offset [dict get $memory_bank base] -range [dict get $memory_bank capacity_bytes] \
        -target_address_space [get_bd_addr_spaces extmem_delay/M_AXI] [dict get $memory_bank address_segment] -force
}

validate_bd_design
save_bd_design
set bd_file [get_files -quiet */core_bd.bd]
# Out-of-context IP synthesis, synth_1 links prebuilt netlists
# Synthesizing VME, DDR4 and PCIe gen2x4 in one run exceeds 64 GB of memory
set_property synth_checkpoint_mode Hierarchical $bd_file
generate_target all $bd_file
create_ip_runs $bd_file
set wrappers [make_wrapper -files $bd_file -top]
add_files -norecurse $wrappers
