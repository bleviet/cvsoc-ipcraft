////////////////////////////////////////////////////////////////////////////////
// led_blinker: the SystemVerilog variant of ip/led_blinker/rtl/led_blinker.vhd.
//
// Toggles one LED at a fixed frequency.
////////////////////////////////////////////////////////////////////////////////

module led_blinker #(
  parameter int G_CLK_FREQ_HZ   = 50000000,
  parameter int G_BLINK_FREQ_HZ = 1
) (
  input  logic clk,
  input  logic rst,
  output logic led
);
  // The LED changes twice per blink period.
  localparam int C_HALF_PERIOD = G_CLK_FREQ_HZ / (2 * G_BLINK_FREQ_HZ);
  localparam int C_BITS = C_HALF_PERIOD > 1 ? $clog2(C_HALF_PERIOD) : 1;

  logic [C_BITS-1:0] counter = '0;
  logic led_reg = 1'b0;
  assign led = led_reg;

  always_ff @(posedge clk) begin
    if (rst) begin
      counter <= '0;
      led_reg <= 1'b0;
    end else if (counter == C_BITS'(C_HALF_PERIOD - 1)) begin
      counter <= '0;
      led_reg <= ~led_reg;
    end else begin
      counter <= counter + 1'b1;
    end
  end
endmodule : led_blinker
