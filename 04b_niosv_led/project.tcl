source ../../common/board/de10_nano/project.tcl

board_project 04b_niosv_led
add_core      reset_generator
add_system    niosv_system
add_vhdl      ../hdl/de10_nano_top.vhd
add_pins      clock leds
# With the default seed the fitter leaves a hold time violation of 0.1 ns inside the
# debug module of the Nios V. Where it places that module depends on the seed.
set_global_assignment -name SEED 2

project_close
