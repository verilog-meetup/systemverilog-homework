set root_dir [file dirname [file normalize [file join [info script] .. ]]]
set sky130_dir [file join $root_dir "third_party"]
set asic_dir [file dirname [file normalize [info script]]]

set sky130_liberty [file join $sky130_dir sky130_fd_sc_hd__tt_025C_1v80.lib.gz]
set constraints [file join $asic_dir constraints.sdc]
set top $::env(RTL_TOP)

read_liberty $sky130_liberty
read_verilog netlist.v
link_design $top
read_sdc $constraints
report_checks
exit
