# The HPS with the five camera cores and the PLLs that make their clocks.
# The ARM cores see address 0 of the bridge at 0xFF200000.
#
#   0x0000  cam   cam_frame_writer: captures the camera and writes the DDR3
#   0x0100  hdmi  hdmi_preview: shows the latest frame on a monitor
#   0x0200  denoise  temporal_denoise: reduces the noise of the camera
#   0x0300  correct  sensor_correction: defect pixels, vignetting, white balance zones
#   0x0400  enhance  image_enhance: sharpening, local tone mapping, 3D color table
#
# All reach the DDR3 through the FPGA-to-HPS bridge, where memory has the same
# addresses as for the ARM cores. They do not use the direct ports of the DDR3
# controller (as in 15_ddr3_fpga_hps): the boot loader sets those up, and that
# cannot be changed safely once Linux runs from the DDR3.

package require -exact qsys 12.0
source ../../common/qsys/hps.tcl

proc add_pll {name mode clocks} {
  add_instance $name altera_pll
  set_instance_parameter_value $name gui_reference_clock_frequency {50.0}
  set_instance_parameter_value $name gui_pll_mode $mode
  set_instance_parameter_value $name gui_number_of_clocks [llength $clocks]
  for {set i 0} {$i < [llength $clocks]} {incr i} {
    set_instance_parameter_value $name gui_output_clock_frequency$i [lindex $clocks $i]
  }
  add_connection $::bus(clock) $name.refclk
  add_connection $::bus(reset) $name.reset
}

hps_system    -fpga_to_hps 1

# ── Clocks ──────────────────────────────────────────────────────────────────
# outclk0  samples the pixel bus. camd shifts its phase in steps of 130 ps.
# outclk1  goes to the camera as XCLKIN. The camera makes its pixel clock from
#          it, so the phase between the two stays the same.
# outclk2  image pipeline. As fast as outclk0, but its phase never moves.
add_pll       cam_pll {Integer-N PLL} {96.0 24.0 96.0}
set_instance_parameter_value cam_pll gui_use_locked {true}
set_instance_parameter_value cam_pll gui_en_dps_ports {true}

# 74.25 MHz is the pixel clock of 1280 x 720 at 60 Hz. It is not an integer
# ratio of 50 MHz.
add_pll       video_pll {Fractional-N PLL} {74.25}
set_instance_parameter_value video_pll gui_use_locked {false}

# ── Cores ───────────────────────────────────────────────────────────────────
add_core      cam cam_frame_writer 0x00000000 -reset reset_n
add_connection cam_pll.outclk0 cam.sample_clk
add_connection cam_pll.outclk1 cam.xclk_in
add_connection cam_pll.outclk2 cam.pix_clk

add_core      hdmi hdmi_preview 0x00000100 -reset reset_n
add_connection video_pll.outclk0 hdmi.pclk

# The pixels of the sensor go through the noise reduction on their way to the image
# pipeline, also when it is switched off.
add_core      denoise temporal_denoise 0x00000200 -reset rst
add_connection cam_pll.outclk2 denoise.pix_clk
add_connection cam.raw denoise.raw
add_connection denoise.clean cam.clean

# Two more cores in the image pipeline: one in front of the white balance, one behind the
# binning. Pixels pass through them unchanged until camd switches something on.
add_core      correct sensor_correction 0x00000300 -reset rst
add_connection cam_pll.outclk2 correct.pix_clk
add_connection cam.linear correct.linear
add_connection correct.flat cam.flat

add_core      enhance image_enhance 0x00000400 -reset rst
add_connection cam_pll.outclk2 enhance.pix_clk
add_connection cam.rgb enhance.rgb
add_connection enhance.graded cam.graded

# The writer tells the preview where the last complete frame is.
add_connection cam.frame hdmi.frame

foreach port {cam.mem hdmi.mem denoise.average_in denoise.average_out} {
  add_connection $port hps.f2h_axi_slave
  set_connection_parameter_value $port/hps.f2h_axi_slave baseAddress {0x00000000}
}

# ── Ports of the system ─────────────────────────────────────────────────────
export_signal d5m cam.d5m
export_signal hdmi hdmi.hdmi

# The core shifts the phase of cam_pll. Each signal of the PLL is an interface of
# its own, so they are connected in de10_nano_top.
export_signal cam_phase cam.pll
foreach port {phase_en updn cntsel phase_done scanclk locked} {
  export_signal pll_$port cam_pll.$port
}

save_system   hps_system.qsys
