# Base system with a Nios V/m processor (Quartus 25.1): soft_cpu.tcl plus
#
#   0x00010140  timer and software interrupt of the processor
#   0x00100000  debugger of the processor
#
#   source ../../common/qsys/niosv.tcl
#   niosv_system  65536
#   add_core      leds led_controller 0x00010010
#   export_signal led leds.led
#   save_system   niosv_system.qsys

source ../../common/qsys/soft_cpu.tcl

proc niosv_system {ram_bytes} {
  soft_cpu_begin niosv_system
  set ::bus(master) cpu.data_manager
  set ::bus(irq)    cpu.platform_irq_rx

  # With Avalon masters the peripherals need no AXI adapter.
  add_instance cpu intel_niosv_m
  set_instance_parameter_value cpu enableAvalonInterface {True}
  soft_cpu_finish cpu.instruction_manager $ram_bytes

  add_connection cpu.data_manager cpu.timer_sw_agent
  set_connection_parameter_value cpu.data_manager/cpu.timer_sw_agent baseAddress {0x00010140}
  foreach master {cpu.data_manager cpu.instruction_manager} {
    add_connection $master cpu.dm_agent
    set_connection_parameter_value $master/cpu.dm_agent baseAddress {0x00100000}
  }
  set_instance_parameter_value cpu resetSlave  {Absolute}
  set_instance_parameter_value cpu resetOffset {0x00000000}
}
