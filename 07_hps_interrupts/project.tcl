source ../../common/board/de10_nano/project.tcl

board_project 07_hps_interrupts
add_core      virtual_buttons
add_system    hps_system
add_vhdl      ../hdl/de10_nano_top.vhd
add_pins      clock leds keys
project_close
