# Nios II/e with the cores of this phase. The rest of the system, and its addresses,
# are in common/qsys/nios2.tcl.
#
#   0x00010010  leds     led_controller

package require -exact qsys 12.0
source ../../common/qsys/nios2.tcl

nios2_system  32768

add_core      leds led_controller 0x00010010
export_signal led leds.led

save_system   nios2_system.qsys
