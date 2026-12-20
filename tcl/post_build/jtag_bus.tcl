# One JTAG session serving tools/jtag_bus.py JtagBus, a request per stdin line:
#   read <address> <words> <region base> <region size>
#   write <address> <region base> <region size> <hex bytes>
# Region size 0 accesses single words (registers), otherwise bursts bounded by the region. Replies
# are XUP_OK with read bytes in hex, or XUP_ERROR <message>
lassign $argv server target device axi_selector
source [file join [file dirname [info script]] jtag_memory.tcl]

proc serve_request {axi request} {
    lassign $request command address
    switch -- $command {
        read {
            lassign $request - - count base size
            if {$size} {
                set words [axi_memory_read_words $axi $address $count $base $size]
            } else {
                set words {}
                for {set i 0} {$i < $count} {incr i} {
                    lappend words [axi_read32 $axi [expr {$address + 4 * $i}]]
                }
            }
            return [binary encode hex [binary format i* $words]]
        }
        write {
            lassign $request - - base size data
            binary scan [binary decode hex $data] iu* words
            if {$size} {
                axi_memory_write_words $axi $address $words $base $size
            } else {
                foreach word $words {
                    axi_write32 $axi $address $word
                    incr address 4
                }
            }
            return {}
        }
        default {
            error "Unknown request: $command"
        }
    }
}

hardware_entry {
    set_msg_config -id {Labtoolstcl 44-481} -suppress
    set selected [connect_selected_device $server $target $device]
    refresh_hw_device $selected
    set axi [select_axi $selected $axi_selector]
    puts XUP_READY
    flush stdout
    while {[gets stdin request] >= 0} {
        if {[catch {serve_request $axi $request} result]} {
            puts "XUP_ERROR [string map {\n { }} $result]"
        } else {
            puts "XUP_OK $result"
        }
        flush stdout
    }
}
