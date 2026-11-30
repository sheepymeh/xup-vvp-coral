# MIG for 64-bit UDIMM at DDR4-2400
# 100 MHz refclk - 9996 ps = 12 x 833 ps ~= 2400 MHz
# Part and CSV from board.yaml dimm_part, see config/dimm_parts/<dimm_part>.csv

proc xup_dimm_configure {cell} {
    set csv_files [get_files -all -quiet */$::XUP_DIMM_PART.csv]
    if {[llength $csv_files] != 1} {
        error "Missing DIMM profile: config/dimm_parts/$::XUP_DIMM_PART.csv"
    }

    set_property -dict [list \
        CONFIG.C0.DDR4_AxiNarrowBurst true \
        CONFIG.C0.DDR4_CustomParts [lindex $csv_files 0] \
        CONFIG.C0.DDR4_DataWidth 64 \
        CONFIG.C0.DDR4_InputClockPeriod 9996 \
        CONFIG.C0.DDR4_isCustom true \
        CONFIG.C0.DDR4_MemoryPart $::XUP_DIMM_PART \
        CONFIG.C0.DDR4_MemoryType UDIMMs \
        CONFIG.C0.DDR4_TimePeriod 833 \
    ] $cell
}
