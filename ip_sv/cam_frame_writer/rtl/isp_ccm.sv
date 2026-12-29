////////////////////////////////////////////////////////////////////////////////
// isp_ccm: the SystemVerilog variant of ip/cam_frame_writer/rtl/isp_ccm.vhd.
//
// 3x3 color correction matrix on linear RGB:
//
//   R' = (m0 R + m1 G + m2 B) / 1024     G' = (m3 R + m4 G + m5 B) / 1024
//   B' = (m6 R + m7 G + m8 B) / 1024
//
// The coefficients are signed, 13 bits, in units of 1/1024; coefficient k is
// matrix[13k+12:13k]. Results are rounded and limited to 0..4095. Latency: 3 cycles.
////////////////////////////////////////////////////////////////////////////////

module isp_ccm (
  input  logic         clk,
  input  logic [116:0] matrix,

  input  logic         in_valid,
  input  logic         in_sof,
  input  logic         in_eol,
  input  logic [11:0]  in_r,
  input  logic [11:0]  in_g,
  input  logic [11:0]  in_b,

  output logic         out_valid,
  output logic         out_sof,
  output logic         out_eol,
  output logic [11:0]  out_r,
  output logic [11:0]  out_g,
  output logic [11:0]  out_b
);
  typedef logic signed [27:0] sum_t;

  logic signed [12:0] rgb [3];
  logic signed [12:0] m [9];
  logic signed [25:0] prod [9] = '{default: '0};
  sum_t sum [3] = '{default: '0};
  logic v1 = 1'b0, v2 = 1'b0, sof1 = 1'b0, sof2 = 1'b0, eol1 = 1'b0, eol2 = 1'b0;

  function automatic logic [11:0] clamp(sum_t v);
    sum_t r;
    r = v >>> 10;
    if (r < 0) return 12'd0;
    if (r > 28'sd4095) return 12'd4095;
    return r[11:0];
  endfunction

  always_comb begin
    rgb[0] = {1'b0, in_r};
    rgb[1] = {1'b0, in_g};
    rgb[2] = {1'b0, in_b};
    for (int k = 0; k < 9; k++) m[k] = matrix[13*k +: 13];
  end

  always_ff @(posedge clk) begin
    for (int k = 0; k < 9; k++) prod[k] <= rgb[k%3] * m[k];
    v1   <= in_valid;
    sof1 <= in_sof;
    eol1 <= in_eol;

    for (int i = 0; i < 3; i++)
      sum[i] <= 28'(prod[3*i]) + 28'(prod[3*i+1]) + 28'(prod[3*i+2]) + 28'sd512;
    v2   <= v1;
    sof2 <= sof1;
    eol2 <= eol1;

    out_r     <= clamp(sum[0]);
    out_g     <= clamp(sum[1]);
    out_b     <= clamp(sum[2]);
    out_valid <= v2;
    out_sof   <= sof2;
    out_eol   <= eol2;
  end
endmodule : isp_ccm
