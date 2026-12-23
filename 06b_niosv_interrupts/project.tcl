source ../../common/board/de10_nano/project.tcl

board_project 06b_niosv_interrupts
add_core      reset_generator virtual_buttons
add_system    niosv_system
add_vhdl      ../hdl/de10_nano_top.vhd
add_pins      clock leds keys
project_close
