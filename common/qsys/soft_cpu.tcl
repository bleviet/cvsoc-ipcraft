# What the Nios II and the Nios V systems have in common.
#
#   0x00000000  ram        code and data
#   0x00010100  jtag_uart  IRQ 0, terminal over the USB-Blaster
#   0x00010108  sysid
#
# nios2.tcl and niosv.tcl call soft_cpu_begin, add the processor as `cpu`, and
# call soft_cpu_finish.

source ../../common/qsys/system.tcl

# System with a 50 MHz clock and an active-high reset.
proc soft_cpu_begin {name} {
  new_system $name

  add_instance clk_0 altera_clock_bridge
  set_instance_parameter_value clk_0 EXPLICIT_CLOCK_RATE {50000000}
  add_interface clk clock sink
  set_interface_property clk EXPORT_OF clk_0.in_clk

  add_instance reset_0 altera_reset_bridge
  set_instance_parameter_value reset_0 ACTIVE_LOW_RESET {0}
  add_connection clk_0.out_clk reset_0.clk
  add_interface reset reset sink
  set_interface_property reset EXPORT_OF reset_0.in_reset

  set ::bus(clock) clk_0.out_clk
  set ::bus(reset) reset_0.out_reset
}

# Memory and Altera's peripherals. $instructions is the bus for instructions.
proc soft_cpu_finish {instructions ram_bytes} {
  global bus
  add_connection $bus(clock) cpu.clk
  add_connection $bus(reset) cpu.reset

  add_instance ram altera_avalon_onchip_memory2
  set_instance_parameter_value ram memorySize $ram_bytes
  set_instance_parameter_value ram dataWidth {32}
  set_instance_parameter_value ram singleClockOperation {1}
  add_connection $bus(clock) ram.clk1
  add_connection $bus(reset) ram.reset1
  foreach master [list $bus(master) $instructions] {
    add_connection $master ram.s1
    set_connection_parameter_value $master/ram.s1 baseAddress {0x00000000}
  }

  add_core jtag_uart altera_avalon_jtag_uart 0x00010100 \
    -slave avalon_jtag_slave -reset reset -irq 0
  add_core sysid altera_avalon_sysid_qsys 0x00010108 -slave control_slave -reset reset
}
