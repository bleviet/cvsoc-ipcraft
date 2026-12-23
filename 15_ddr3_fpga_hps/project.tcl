source ../../common/board/de10_nano/project.tcl

board_project 15_ddr3_fpga_hps
add_system    hps_system
add_vhdl      ../hdl/de10_nano_top.vhd
add_pins      clock leds
project_close
