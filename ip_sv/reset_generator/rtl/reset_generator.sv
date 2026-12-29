////////////////////////////////////////////////////////////////////////////////
// reset_generator: the SystemVerilog variant of ip/reset_generator/rtl/reset_generator.vhd.
//
// Holds the active-high reset for a fixed time after the start of the FPGA.
////////////////////////////////////////////////////////////////////////////////

module reset_generator #(
  parameter int G_RESET_CYCLES = 50000
) (
  input  logic clk,
  output logic rst
);
  localparam int C_BITS = $clog2(G_RESET_CYCLES + 1);
  logic [C_BITS-1:0] counter = '0;
  logic active = 1'b1;
  assign rst = active;

  always_ff @(posedge clk) begin
    if (counter == C_BITS'(G_RESET_CYCLES)) active <= 1'b0;
    else counter <= counter + 1'b1;
  end
endmodule : reset_generator
