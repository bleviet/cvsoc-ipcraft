# Nios II/e with the cores of this phase. The rest of the system, and its addresses,
# are in common/qsys/nios2.tcl.
#
#   0x00010010  leds     led_controller
#   0x00010020  buttons  button_controller, IRQ 1

package require -exact qsys 12.0
source ../../common/qsys/nios2.tcl

nios2_system  32768

add_core      leds led_controller 0x00010010
export_signal led leds.led

add_core      buttons button_controller 0x00010020 -irq 1
export_signal button buttons.button_n

save_system   nios2_system.qsys
