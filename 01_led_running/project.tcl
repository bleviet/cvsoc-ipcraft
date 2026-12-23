source ../../common/board/de10_nano/project.tcl

board_project 01_led_running
add_core      reset_generator led_runner
add_vhdl      ../hdl/de10_nano_top.vhd
add_pins      clock leds
project_close
