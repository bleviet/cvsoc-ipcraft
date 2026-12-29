////////////////////////////////////////////////////////////////////////////////
// cam_ddr_in: the SystemVerilog variant of ip/cam_frame_writer/rtl/cam_ddr_in.vhd.
//
// One input pin sampled on both edges of `clk`, in the two input registers of its I/O
// cell. After a rising edge of `clk`:
//   q_fall  the pin at the falling edge half a period before that edge
//   q_rise  the pin at that edge
//
// This is the version for the FPGA (Altera's ALTDDIO_IN). Simulations use
// tb/cam_ddr_in_sim.sv, which behaves the same.
////////////////////////////////////////////////////////////////////////////////

module cam_ddr_in (
  input  logic clk,
  input  logic pad,
  output logic q_rise,
  output logic q_fall
);
  altddio_in #(
    .intended_device_family ("Cyclone V"),
    .invert_input_clocks    ("OFF"),
    .lpm_hint               ("UNUSED"),
    .lpm_type               ("altddio_in"),
    .power_up_high          ("OFF"),
    .width                  (1)
  ) ddio (
    .datain    (pad),
    .inclock   (clk),
    .dataout_h (q_rise),
    .dataout_l (q_fall),
    .aclr      (1'b0),
    .aset      (1'b0),
    .inclocken (1'b1),
    .sclr      (1'b0),
    .sset      (1'b0)
  );
endmodule : cam_ddr_in
