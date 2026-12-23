# The HPS with the cores of this phase. The HPS itself is in common/qsys/hps.tcl.
# The ARM cores see address 0 of the bridge at 0xFF200000.
#
#   0x0000  leds       led_controller
#   0x1000  ddr3_test  ddr3_test_master, registers
#
# The master side of ddr3_test_master goes straight to the DDR3 controller. FPGA
# and ARM cores use the same addresses there.

package require -exact qsys 12.0
source ../../common/qsys/hps.tcl

hps_system    -fpga_to_hps 1

add_core      leds led_controller 0x00000000
export_signal led leds.led

add_core      ddr3_test ddr3_test_master 0x00001000
add_connection ddr3_test.mem hps.f2h_sdram0_data
set_connection_parameter_value ddr3_test.mem/hps.f2h_sdram0_data baseAddress {0x00000000}

save_system   hps_system.qsys
