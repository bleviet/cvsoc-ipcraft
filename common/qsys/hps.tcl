# Base system with the HPS of the Cyclone V: the two ARM cores, their DDR3
# controller for the memory chips of the DE10-Nano, and the lightweight bridge to
# the FPGA. Address 0 of the bridge is 0xFF200000 for the ARM cores.
#
#   source ../../common/qsys/hps.tcl
#   hps_system    -interrupts 1
#   add_core      leds led_controller 0x00000000
#   add_core      buttons button_controller 0x00001000 -irq 0
#   export_signal led leds.led
#   save_system   hps_system.qsys

source ../../common/qsys/system.tcl

proc hps_ddr3_parameters {} {
  return {
    # Two DDR3 chips with 16 bits each form a 32-bit bus
    HPS_PROTOCOL                   {DDR3}
    MEM_VENDOR                     {Micron}
    MEM_FORMAT                     {DISCRETE}
    # DDR3-800 transfers on both edges of a 400 MHz clock
    MEM_CLK_FREQ                   {400.0}
    MEM_CLK_FREQ_MAX               {400.0}
    MEM_VOLTAGE                    {1.35V DDR3L}
    # MT41K256M16HA: 15 row and 10 column address bits, 8 banks
    MEM_DQ_WIDTH                   {32}
    MEM_DQ_PER_DQS                 {8}
    MEM_ROW_ADDR_WIDTH             {15}
    MEM_COL_ADDR_WIDTH             {10}
    MEM_BANKADDR_WIDTH             {3}
    MEM_IF_DM_PINS_EN              {1}
    MEM_NUMBER_OF_RANKS_PER_DIMM   {1}
    MEM_CK_WIDTH                   {1}
    # Timing of the MT41K256M16HA-107 at 400 MHz
    TIMING_TIS                     {175}
    TIMING_TIH                     {250}
    TIMING_TDS                     {50}
    TIMING_TDH                     {125}
    TIMING_TDQSQ                   {200}
    TIMING_TQH                     {0.38}
    TIMING_TQSH                    {0.38}
    TIMING_TDQSCK                  {350}
    TIMING_TDQSS                   {0.25}
    TIMING_TDSH                    {0.2}
    TIMING_TDSS                    {0.2}
    MEM_TINIT_US                   {500}
    MEM_TMRD_CK                    {4}
    MEM_TRAS_NS                    {35.0}
    MEM_TRCD_NS                    {13.75}
    MEM_TRP_NS                     {13.75}
    MEM_TREFI_US                   {7.8}
    MEM_TRFC_NS                    {260.0}
    MEM_TWR_NS                     {15.0}
    MEM_TWTR                       {4}
    MEM_TFAW_NS                    {40.0}
    MEM_TRRD_NS                    {7.5}
    MEM_TRTP_NS                    {7.5}
    # On-die termination. Quartus rejects the design without it (error 174068).
    MEM_RTT_NOM                    {RZQ/6}
    MEM_RTT_WR                     {Dynamic ODT off}
  }
}

# Options:
#   -interrupts 1  let cores interrupt the ARM cores: -irq N is GIC ID 72 + N
#   -fpga_to_hps 1 enable the bridge from the FPGA into the HPS (64 bit)
proc hps_system {args} {
  array set opt {-interrupts 0 -fpga_to_hps 0}
  array set opt $args

  new_system hps_system
  add_instance clk_0 altera_clock_bridge
  set_instance_parameter_value clk_0 EXPLICIT_CLOCK_RATE {50000000}
  add_interface clk clock sink
  set_interface_property clk EXPORT_OF clk_0.in_clk

  add_instance hps altera_hps
  # Comments are not possible inside a Tcl list, so skip those lines here.
  foreach line [split [hps_ddr3_parameters] "\n"] {
    set line [string trim $line]
    if {[string length $line] == 0 || [string match "#*" $line]} { continue }
    set_instance_parameter_value hps [lindex $line 0] [lindex $line 1]
  }
  set_instance_parameter_value hps LWH2F_Enable        {true}
  set_instance_parameter_value hps S2F_Width           {0}
  set_instance_parameter_value hps F2S_Width           [expr {$opt(-fpga_to_hps) ? 2 : 0}]
  set_instance_parameter_value hps F2SINTERRUPT_Enable $opt(-interrupts)
  set_instance_parameter_value hps MPU_EVENTS_Enable   {false}
  add_interface memory memory master
  set_interface_property memory EXPORT_OF hps.memory

  # One clock for the bridges and the cores: Platform Designer cannot generate
  # the clock crossing that the HPS would need otherwise.
  add_connection clk_0.out_clk hps.h2f_lw_axi_clock
  add_connection clk_0.out_clk hps.f2h_sdram0_clock
  if {$opt(-fpga_to_hps)} { add_connection clk_0.out_clk hps.f2h_axi_clock }

  # The HPS holds the cores in reset until it is up (see bridge_init in hps.c).
  array set ::bus {
    clock clk_0.out_clk  reset hps.h2f_reset
    master hps.h2f_lw_axi_master  irq hps.f2h_irq0
  }
}
