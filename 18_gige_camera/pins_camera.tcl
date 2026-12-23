# TRDB-D5M camera on GPIO header JP1 (GPIO_0). Sources: TRDB-D5M User Manual,
# figure 2-1, and DE10-Nano User Manual, figure 3-20.
#
#   JP1 pin  GPIO_0  FPGA    D5M        JP1 pin  GPIO_0  FPGA    D5M
#   1        [0]     V12     PIXCLK     2        [1]     E8      D11
#   4        [3]     D11     D10        5        [4]     D8      D9
#   6        [5]     AH13    D8         7        [6]     AF7     D7
#   8        [7]     AH14    D6         9        [8]     AF4     D5
#   10       [9]     AH3     D4         13       [10]    AD5     D3
#   14       [11]    AG14    D2         15       [12]    AE23    D1
#   16       [13]    AE6     D0         19       [16]    D12     XCLKIN
#   20       [17]    AD20    RESETn     22       [19]    AD17    TRIGGER
#   23       [20]    AC23    STROBE     24       [21]    AC22    LVAL
#   25       [22]    Y19     FVAL       26       [23]    AB23    SDATA
#   27       [24]    AA19    SCLK       29       -       -       3.3 V
pin d5m_pixclk   PIN_V12
pin d5m_d[11]  PIN_E8
pin d5m_d[10]  PIN_D11
pin d5m_d[9]   PIN_D8
pin d5m_d[8]   PIN_AH13
pin d5m_d[7]   PIN_AF7
pin d5m_d[6]   PIN_AH14
pin d5m_d[5]   PIN_AF4
pin d5m_d[4]   PIN_AH3
pin d5m_d[3]   PIN_AD5
pin d5m_d[2]   PIN_AG14
pin d5m_d[1]   PIN_AE23
pin d5m_d[0]   PIN_AE6
pin d5m_xclkin   PIN_D12
pin d5m_reset_n  PIN_AD20
pin d5m_trigger  PIN_AD17
pin d5m_strobe   PIN_AC23
pin d5m_lval     PIN_AC22
pin d5m_fval     PIN_Y19
pin d5m_sdata    PIN_AB23
pin d5m_sclk     PIN_AA19

# Sample the pixel bus in the I/O cells: short paths, the same for all bits.
foreach port {d5m_d[*] d5m_fval d5m_lval} {
  set_instance_assignment -name FAST_INPUT_REGISTER ON -to $port
}

# I2C is open drain. These help the pull-ups on the camera.
foreach port {d5m_sclk d5m_sdata} {
  set_instance_assignment -name WEAK_PULL_UP_RESISTOR ON -to $port
}
