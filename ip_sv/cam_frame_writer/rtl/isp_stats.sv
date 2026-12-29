////////////////////////////////////////////////////////////////////////////////
// isp_stats: the SystemVerilog variant of ip/cam_frame_writer/rtl/isp_stats.vhd.
//
// Sums per frame for auto exposure and auto white balance, over 2x2 Bayer cells
// (G1 R / B G2) after black level and white balance. They come from the taps of
// isp_window whenever the centre is a G2. A cell's green is the mean of G1 and G2.
//
//   all    cells without a saturated sensor value: sums of G, R, B and their number
//   grey   those of them that look neutral: R and B between 0.75 G and 1.31 G, and G
//          at least 256
//
// The sums restart at in_sof. `latch` copies them to `stats` (words 2..7).
////////////////////////////////////////////////////////////////////////////////

module isp_stats import cam_pkg::*; (
  input  logic        clk,
  input  logic        in_valid,
  input  logic        in_sof,
  input  logic        in_xodd,
  input  logic        in_yodd,
  input  taps_t       in_taps,
  input  logic        latch,
  output stat_array_t stats
);
  logic s1_valid = 1'b0, s1_clear = 1'b0, s1_sat = 1'b0;
  logic [11:0] s1_g = '0, s1_r = '0, s1_b = '0;
  logic s2_valid = 1'b0, s2_clear = 1'b0, s2_grey = 1'b0;
  logic [11:0] s2_g = '0, s2_r = '0, s2_b = '0;

  logic [5:0][39:0] sum = '0;
  logic [23:0] n_all = '0, n_grey = '0;
  logic [5:0][63:0] held;

  isp_px_t g1, r, b, g2;
  logic [12:0] gsum;
  logic [16:0] g3, g21, r4, r16, b4, b16;

  assign g1   = in_taps[5*1+1];
  assign r    = in_taps[5*1+2];
  assign b    = in_taps[5*2+1];
  assign g2   = in_taps[5*2+2];
  assign gsum = {1'b0, g1[11:0]} + {1'b0, g2[11:0]};

  assign g3   = {4'd0, s1_g, 1'b0} + 17'(s1_g);                              // 3 G
  assign g21  = {1'b0, s1_g, 4'd0} + {3'd0, s1_g, 2'd0} + 17'(s1_g);         // 21 G
  assign r4   = {3'd0, s1_r, 2'd0};
  assign r16  = {1'b0, s1_r, 4'd0};
  assign b4   = {3'd0, s1_b, 2'd0};
  assign b16  = {1'b0, s1_b, 4'd0};

  always_ff @(posedge clk) begin
    // Stage 1: the cell
    s1_g     <= gsum[12:1];
    s1_r     <= r[11:0];
    s1_b     <= b[11:0];
    s1_sat   <= g1[12] || r[12] || b[12] || g2[12];
    s1_valid <= in_valid && in_xodd && in_yodd;
    s1_clear <= in_valid && in_sof;

    // Stage 2: neutral?
    s2_grey  <= r4 >= g3 && r16 <= g21 && b4 >= g3 && b16 <= g21 && s1_g >= 12'd256;
    s2_g     <= s1_g;
    s2_r     <= s1_r;
    s2_b     <= s1_b;
    s2_valid <= s1_valid && !s1_sat;
    s2_clear <= s1_clear;

    // Stage 3: sums
    if (s2_clear) begin
      sum    <= '0;
      n_all  <= '0;
      n_grey <= '0;
    end else if (s2_valid) begin
      sum[0] <= sum[0] + 40'(s2_g);
      sum[1] <= sum[1] + 40'(s2_r);
      sum[2] <= sum[2] + 40'(s2_b);
      n_all  <= n_all + 24'd1;
      if (s2_grey) begin
        sum[3] <= sum[3] + 40'(s2_g);
        sum[4] <= sum[4] + 40'(s2_r);
        sum[5] <= sum[5] + 40'(s2_b);
        n_grey <= n_grey + 24'd1;
      end
    end

    if (latch) begin
      held[0] <= {n_all, sum[0]};
      held[1] <= {24'd0, sum[1]};
      held[2] <= {24'd0, sum[2]};
      held[3] <= {n_grey, sum[3]};
      held[4] <= {24'd0, sum[4]};
      held[5] <= {24'd0, sum[5]};
    end
  end

  assign stats = {held, 128'd0};
endmodule : isp_stats
