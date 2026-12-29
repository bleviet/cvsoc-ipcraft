////////////////////////////////////////////////////////////////////////////////
// led_controller_core: the SystemVerilog variant of ip/led_controller/rtl/led_controller_core.vhd.
//
// DATA drives the LEDs.
////////////////////////////////////////////////////////////////////////////////

module led_controller_core import led_controller_pkg::*; (
  input  logic        clk,
  input  logic        rst,
  input  regs_sw2hw_t regs_in,
  output logic [7:0]  led
);
  assign led = regs_in.data.led;
endmodule : led_controller_core
