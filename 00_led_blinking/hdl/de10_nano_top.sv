////////////////////////////////////////////////////////////////////////////////
// 00_led_blinking: all eight LEDs blink once per second. For HDL=systemverilog.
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

  // Quartus needs generate ... endgenerate and a separate genvar
  genvar i;
  generate
    for (i = 0; i < 8; i++) begin : g_led
      led_blinker #(
        .G_BLINK_FREQ_HZ (1)
      ) led_blinker_inst (
        .clk (fpga_clk1_50),
        .rst (rst),
        .led (led[i])
      );
    end
  endgenerate

endmodule : de10_nano_top
