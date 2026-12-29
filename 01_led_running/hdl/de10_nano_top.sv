////////////////////////////////////////////////////////////////////////////////
// 01_led_running: a single light moves across the LEDs, two steps per second.
// For HDL=systemverilog.
////////////////////////////////////////////////////////////////////////////////

module de10_nano_top (
  input  logic       fpga_clk1_50,
  output logic [7:0] led
);

  logic rst;

  reset_generator reset_generator_inst (
    .clk (fpga_clk1_50),
    .rst (rst)
  );

  led_runner #(
    .G_STEP_FREQ_HZ (2)
  ) led_runner_inst (
    .clk (fpga_clk1_50),
    .rst (rst),
    .led (led)
  );

endmodule : de10_nano_top
