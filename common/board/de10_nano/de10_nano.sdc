# Timing constraints that hold for every phase.
create_clock -name fpga_clk1_50 -period 20.000 [get_ports fpga_clk1_50]

# Clock of the JTAG hub, present in designs with a processor that has a debugger.
if {[get_collection_size [get_ports -nowarn altera_reserved_tck]] > 0} {
  create_clock -name altera_reserved_tck -period 41.667 [get_ports altera_reserved_tck]
  set_clock_groups -asynchronous -group [get_clocks altera_reserved_tck]
}

# People press the buttons and look at the LEDs: no timing requirement.
if {[get_collection_size [get_ports -nowarn key[*]]] > 0} {
  set_false_path -from [get_ports key[*]]
}
set_false_path -to [get_ports led[*]]
