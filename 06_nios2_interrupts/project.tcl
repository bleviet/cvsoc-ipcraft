source ../../common/board/de10_nano/project.tcl

board_project 06_nios2_interrupts
add_core      reset_generator virtual_buttons
add_system    nios2_system
add_vhdl      ../hdl/de10_nano_top.vhd
add_pins      clock leds keys
project_close
