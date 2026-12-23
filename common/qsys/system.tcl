# Helpers for qsys/system.tcl: build a Platform Designer system from cores.
#
# nios2.tcl, niosv.tcl and hps.tcl include this file and create the base system.
# They set where a peripheral connects:
#   bus(clock) bus(reset) bus(master) bus(irq)

# Add a core from ip/ (or one of Altera) and connect its clock, reset and
# registers. Options: -irq N, and -slave, -clock, -reset, -interrupt for the
# names of interfaces that differ from those of an IPCraft core.
proc add_core {name core address args} {
  global bus
  array set opt {-irq "" -slave csr -clock clk -reset rst -interrupt irq}
  array set opt $args

  add_instance $name $core
  add_connection $bus(clock) $name.$opt(-clock)
  add_connection $bus(reset) $name.$opt(-reset)
  add_connection $bus(master) $name.$opt(-slave)
  set_connection_parameter_value $bus(master)/$name.$opt(-slave) baseAddress $address

  if {[string length $opt(-irq)]} {
    add_connection $bus(irq) $name.$opt(-interrupt)
    set_connection_parameter_value $bus(irq)/$name.$opt(-interrupt) irqNumber $opt(-irq)
  }
}

# Make a signal of a core a port of the system. Its name there is that of the
# interface and that of the signal: `export_signal led leds.led` gives led_led.
proc export_signal {name core_interface} {
  add_interface $name conduit end
  set_interface_property $name EXPORT_OF $core_interface
}

# Every system starts like this.
proc new_system {name} {
  create_system $name
  set_project_property DEVICE_FAMILY {Cyclone V}
  set_project_property DEVICE {5CSEBA6U23I7}
}
