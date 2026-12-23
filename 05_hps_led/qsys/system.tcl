# The HPS with the cores of this phase. The HPS itself is in common/qsys/hps.tcl.
# The ARM cores see address 0 of the bridge at 0xFF200000.
#
#   0x0000  leds  led_controller

package require -exact qsys 12.0
source ../../common/qsys/hps.tcl

hps_system

add_core      leds led_controller 0x00000000
export_signal led leds.led

save_system   hps_system.qsys
