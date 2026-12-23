source ../../common/board/de10_nano/project.tcl

board_project 18_gige_camera
add_system    hps_system
add_vhdl      ../hdl/de10_nano_top.vhd
add_pins      clock leds
source ../pins_camera.tcl
source ../pins_hdmi.tcl
set_global_assignment -name SDC_FILE ../camera.sdc
project_close
