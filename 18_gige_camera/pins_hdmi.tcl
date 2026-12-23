# ADV7513, the HDMI transmitter of the DE10-Nano. Its audio inputs are not used.
pin hdmi_tx_clk    PIN_AG5
pin hdmi_tx_de     PIN_AD19
pin hdmi_tx_hs     PIN_T8
pin hdmi_tx_vs     PIN_V13
pin hdmi_tx_int    PIN_AF11
pin hdmi_i2c_scl   PIN_U10
pin hdmi_i2c_sda   PIN_AA4
pin hdmi_tx_d[0]   PIN_AD12
pin hdmi_tx_d[1]   PIN_AE12
pin hdmi_tx_d[2]   PIN_W8
pin hdmi_tx_d[3]   PIN_Y8
pin hdmi_tx_d[4]   PIN_AD11
pin hdmi_tx_d[5]   PIN_AD10
pin hdmi_tx_d[6]   PIN_AE11
pin hdmi_tx_d[7]   PIN_Y5
pin hdmi_tx_d[8]   PIN_AF10
pin hdmi_tx_d[9]   PIN_Y4
pin hdmi_tx_d[10]  PIN_AE9
pin hdmi_tx_d[11]  PIN_AB4
pin hdmi_tx_d[12]  PIN_AE7
pin hdmi_tx_d[13]  PIN_AF6
pin hdmi_tx_d[14]  PIN_AF8
pin hdmi_tx_d[15]  PIN_AF5
pin hdmi_tx_d[16]  PIN_AE4
pin hdmi_tx_d[17]  PIN_AH2
pin hdmi_tx_d[18]  PIN_AH4
pin hdmi_tx_d[19]  PIN_AH5
pin hdmi_tx_d[20]  PIN_AH6
pin hdmi_tx_d[21]  PIN_AG6
pin hdmi_tx_d[22]  PIN_AF9
pin hdmi_tx_d[23]  PIN_AE8

# The outputs come from registers in the I/O cells.
foreach port {hdmi_tx_d[*] hdmi_tx_de hdmi_tx_hs hdmi_tx_vs} {
  set_instance_assignment -name FAST_OUTPUT_REGISTER ON -to $port
}
