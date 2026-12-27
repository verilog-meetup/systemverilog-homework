set root_dir [file dirname [file normalize [file join [info script] .. ]]]
set sky130_dir [file join $root_dir "third_party"]
set sky130_liberty [file join $sky130_dir sky130_fd_sc_hd__tt_025C_1v80.lib.gz]

yosys synth -flatten -run :fine
yosys synth -run fine: -noabc
yosys opt -purge
yosys dfflibmap -liberty $sky130_liberty
yosys opt
yosys splitnets
yosys opt_clean -purge
yosys abc -liberty $sky130_liberty
yosys opt_clean -purge
yosys write_verilog -noattr netlist.v
yosys tee -a synth_results.txt stat -liberty $sky130_liberty
