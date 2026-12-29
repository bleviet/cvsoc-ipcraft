source ../../common/board/de10_nano/project.tcl

board_project 00_led_blinking
add_core      reset_generator led_blinker
add_top       ../hdl/de10_nano_top
add_pins      clock leds
project_close
