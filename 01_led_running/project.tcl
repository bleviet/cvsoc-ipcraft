source ../../common/board/de10_nano/project.tcl

board_project 01_led_running
add_core      reset_generator led_runner
add_top       ../hdl/de10_nano_top
add_pins      clock leds
project_close
