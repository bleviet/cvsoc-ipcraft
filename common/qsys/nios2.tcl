# Base system with a Nios II/e processor (Quartus 23.1): soft_cpu.tcl plus
#
#   0x00010800  debugger of the processor
#
#   source ../../common/qsys/nios2.tcl
#   nios2_system  32768
#   add_core      leds led_controller 0x00010010
#   export_signal led leds.led
#   save_system   nios2_system.qsys

source ../../common/qsys/soft_cpu.tcl

proc nios2_system {ram_bytes} {
  soft_cpu_begin nios2_system
  set ::bus(master) cpu.data_master
  set ::bus(irq)    cpu.irq

  add_instance cpu altera_nios2_gen2
  set_instance_parameter_value cpu impl {Tiny}
  soft_cpu_finish cpu.instruction_master $ram_bytes

  foreach master {cpu.data_master cpu.instruction_master} {
    add_connection $master cpu.debug_mem_slave
    set_connection_parameter_value $master/cpu.debug_mem_slave baseAddress {0x00010800}
  }
  set_instance_parameter_value cpu resetSlave      {ram.s1}
  set_instance_parameter_value cpu resetOffset     {0x00000000}
  set_instance_parameter_value cpu exceptionSlave  {ram.s1}
  set_instance_parameter_value cpu exceptionOffset {0x00000020}
}
