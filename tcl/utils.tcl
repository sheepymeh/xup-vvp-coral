# Shared Vivado Tcl utilities
# Synthesis leaves out-of-context IP and debug hub as black boxes until implementation
proc check_blackboxes {stage {allow_linked_later 0}} {
    foreach cell [get_cells -hierarchical -filter {IS_BLACKBOX == 1}] {
        set ref [get_property REF_NAME $cell]
        if {$allow_linked_later && (($cell eq "dbg_hub" && $ref eq "dbg_hub_CV") ||
                                    [llength [get_ips -all -quiet $ref]])} {
            continue
        }
        error "Unresolved $stage black box: $cell"
    }
}

proc xup_external_interface {internal external} {
    set pin [get_bd_intf_pins $internal]
    set port [create_bd_intf_port -mode [get_property MODE $pin] -vlnv [get_property VLNV $pin] $external]
    connect_bd_intf_net $pin $port
    return $port
}

proc create_ip_runs {object} {
    delete_ip_run -quiet $object
    create_ip_run -force $object
}
