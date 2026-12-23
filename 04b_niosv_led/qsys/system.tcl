# Nios V/m with the cores of this phase. The rest of the system, and its addresses,
# are in common/qsys/niosv.tcl.
#
#   0x00010010  leds     led_controller

package require -exact qsys 16.1
source ../../common/qsys/niosv.tcl

niosv_system  65536

add_core      leds led_controller 0x00010010
export_signal led leds.led

save_system   niosv_system.qsys
