////////////////////////////////////////////////////////////////////////////////
// led_runner: the SystemVerilog variant of ip/led_runner/rtl/led_runner.vhd.
//
// A single light runs over the LEDs, one step per period.
////////////////////////////////////////////////////////////////////////////////

module led_runner #(
  parameter int G_CLK_FREQ_HZ  = 50000000,
  parameter int G_STEP_FREQ_HZ = 2
) (
  input  logic       clk,
  input  logic       rst,
  output logic [7:0] led
);
  localparam int C_STEP_CYCLES = G_CLK_FREQ_HZ / G_STEP_FREQ_HZ;
  localparam int C_BITS = C_STEP_CYCLES > 1 ? $clog2(C_STEP_CYCLES) : 1;

  logic [C_BITS-1:0] counter = '0;
  logic [7:0] light = 8'h01;
  assign led = light;

  always_ff @(posedge clk) begin
    if (rst) begin
      counter <= '0;
      light   <= 8'h01;
    end else if (counter == C_BITS'(C_STEP_CYCLES - 1)) begin
      counter <= '0;
      light   <= {light[6:0], light[7]}; // rotate left
    end else begin
      counter <= counter + 1'b1;
    end
  end
endmodule : led_runner
