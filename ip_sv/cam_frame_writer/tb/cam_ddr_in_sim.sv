// Simulation version of rtl/cam_ddr_in.sv (no vendor library needed).

module cam_ddr_in (
  input  logic clk,
  input  logic pad,
  output logic q_rise,
  output logic q_fall
);
  logic fall = 1'b0;

  always_ff @(negedge clk) fall <= pad;

  always_ff @(posedge clk) begin
    q_rise <= pad;
    q_fall <= fall;
  end
endmodule : cam_ddr_in
