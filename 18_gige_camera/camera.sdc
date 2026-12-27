# Timing constraints of the camera design, in addition to
# common/board/de10_nano/de10_nano.sdc, which has the 50 MHz clock and the LEDs.

# Sensor clocks (cam_pll, from the 50 MHz oscillator): 96 MHz (counter 0)
# samples the D5M's pixel bus, 24 MHz (counter 1) is the sensor's XCLKIN and
# 96 MHz (counter 2) runs cam_pix. derive_pll_clocks creates them.
derive_pll_clocks
derive_clock_uncertainty

# The 96 MHz domain meets the fabric clock only in async_fifo (Gray-coded
# pointers through synchronizers), in quasi-static settings, in the commit
# toggle of the ISP settings and in the dual-clock gamma table. temporal_denoise
# does it the same way: two async_fifo, toggles, and values that stand still.
# sensor_correction and image_enhance have toggles for their settings and results,
# and dual-clock memories of which one bank stands still.
# The sampling clock is separate from the pipeline's 96 MHz clock although
# both come from one PLL: camd moves its phase at run time (dynamic phase shift),
# so the samples cross in d5m_sampler's own small async_fifo.
set_clock_groups -asynchronous -group [get_clocks {*cam_pll*counter?0?.output_counter*}]
set_clock_groups -asynchronous -group [get_clocks {*cam_pll*counter?1?.output_counter*}]
set_clock_groups -asynchronous -group [get_clocks {*cam_pll*counter?2?.output_counter*}]

# Bound the skew between the bits of each Gray pointer, so that a
# synchronizer never samples a mix of two pointer values further apart than
# one increment.
set_max_skew -from [get_keepers {*|fifo_inst|wgray[*]}] \
             -to   [get_keepers {*|fifo_inst|wgray_s1[*]}] 10.000
set_max_skew -from [get_keepers {*|fifo_inst|rgray[*]}] \
             -to   [get_keepers {*|fifo_inst|rgray_s1[*]}] 10.000
set_max_skew -from [get_keepers {*|sfifo|wgray[*]}] \
             -to   [get_keepers {*|sfifo|wgray_s1[*]}] 5.000
set_max_skew -from [get_keepers {*|sfifo|rgray[*]}] \
             -to   [get_keepers {*|sfifo|rgray_s1[*]}] 5.000
foreach fifo {read_fifo write_fifo} {
  foreach pointer {wgray rgray} {
    set_max_skew -from [get_keepers "*|$fifo|${pointer}\[*\]"] \
                 -to   [get_keepers "*|$fifo|${pointer}_s1\[*\]"] 10.000
  }
}

# Pixel bus. The sensor's pixel clock is not a clock in the FPGA. Both edges
# of cam_pll's 96 MHz sampling clock sample every line of the bus, and camd chooses
# at run time, for each line, the sample to use and the phase of that clock
# (dynamic phase shift), judging by the sensor's test patterns (camd
# --sensor-test prints the result). A static analysis cannot describe that,
# so these inputs are not analyzed. What the FPGA contributes is a constant
# delay per pin: the sampling registers are the two input registers of each
# I/O cell (ALTDDIO_IN), so it does not change from one compile to the next.
set_false_path -from [get_ports {d5m_d[*] d5m_fval d5m_lval d5m_pixclk}]

# Slow or static control pins, synchronized or driven from registers:
# XCLKIN (no timing relationship is used), RESETn, TRIGGER, STROBE and the
# bit-banged I2C lines.
set_false_path -to   [get_ports {d5m_xclkin d5m_reset_n d5m_trigger d5m_sclk d5m_sdata}]
set_false_path -from [get_ports {d5m_strobe d5m_sclk d5m_sdata}]

# HDMI pixel clock (74.25 MHz from video_pll). hdmi_preview only crosses
# between it and the fabric clock through synchronized toggles, quasi-static
# settings and its dual-clock line buffers.
set_clock_groups -asynchronous -group [get_clocks {*video_pll*}]

# The ADV7513 samples data, DE and syncs with HDMI_TX_CLK. All of them
# leave the FPGA from I/O-cell registers on the pixel clock: the data at its
# rising edge, HDMI_TX_CLK inverted (a DDR output cell in de10_nano_top), so
# the ADV7513 samples half a period after the data changes, by construction.
# No timing relationship is analyzed here.
set_false_path -to [get_ports {hdmi_tx_d[*] hdmi_tx_de hdmi_tx_hs hdmi_tx_vs hdmi_tx_clk}]
set_false_path -to   [get_ports {hdmi_i2c_scl hdmi_i2c_sda}]
set_false_path -from [get_ports {hdmi_i2c_scl hdmi_i2c_sda hdmi_tx_int}]
