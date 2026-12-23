source ../../common/board/de10_nano/project.tcl

board_project 05_hps_led
add_system    hps_system
add_vhdl      ../hdl/de10_nano_top.vhd
add_pins      clock leds
project_close
