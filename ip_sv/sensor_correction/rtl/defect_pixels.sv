////////////////////////////////////////////////////////////////////////////////
// defect_pixels: the SystemVerilog variant of
// ip/sensor_correction/rtl/defect_pixels.vhd.
//
// Replaces single pixels that shine or stay dark. A pixel is compared with its 8
// neighbors of the same color, two pixels away:
//
//   too bright   value > high + offset + high * factor / 16
//   too dark     value < low  - offset - low  * factor / 16
//
// `high` is the second largest neighbor and `low` the second smallest, so a pair of
// defects is found, too. The new value is the mean of the two opposite neighbors that
// differ least: it follows an edge instead of blurring it.
//
// A dot or a thin line of the picture may look like a defect to these 8 pixels. But the
// lens spreads its light to the 4 direct neighbors, of other colors. With `keep_detail`
// a pixel stays if they stand out from their own surroundings in the same direction, by
// more than 1/4 (green: 1/8) as much as the pixel differs from its new value:
//
//   mean(4 direct neighbors) - mean(8 pixels of their colors around) > (value - new) / 4
//
// The latency is 2 lines (isp_window) and 10 cycles. `out_defect` marks a defect also if
// `enable` is 0 and the pixel stays as it is.
////////////////////////////////////////////////////////////////////////////////

module defect_pixels import cam_pkg::*; (
  input  logic        clk,

  // stable during a frame
  input  logic        enable,
  input  logic [11:0] offset,
  input  logic [3:0]  factor,
  input  logic        keep_detail,
  input  logic [11:0] width,
  input  logic [11:0] lines,

  input  logic        in_valid,
  input  logic        in_sof,
  input  isp_px_t     in_data,

  output logic        out_valid,
  output logic        out_sof,
  output logic        out_eol,
  output logic        out_xodd,
  output logic        out_yodd,
  output isp_px_t     out_data,
  output logic        out_defect,
  output logic        busy
);
  typedef logic [11:0] value_t;

  // The largest and the second largest of some values, or the smallest two
  typedef struct packed {
    value_t one, two;
  } top_t;

  typedef struct packed {
    logic valid, sof, eol, xodd, yodd;
    isp_px_t data;
  } px_t;

  logic w_valid, w_sof, w_eol, w_xodd, w_yodd;
  taps_t taps;
  value_t [3:0] a, b;                                   // pairs of opposite neighbors

  px_t [7:1] p = '0;
  value_t [3:0] pair_hi = '0, pair_lo = '0;             // 1
  logic [3:0][12:0] sum1 = '0, sum2 = '0;
  top_t [1:0] hi2 = '0, lo2 = '0;                       // 2
  value_t [3:0] diff2 = '0;
  value_t hi3 = '0, lo3 = '0;                           // 3
  logic [1:0][12:0] sum3 = '0;
  value_t [1:0] diff3 = '0;
  value_t hi_part = '0, lo_part = '0;                   // 4
  value_t hi4 = '0, lo4 = '0;
  value_t mean4 = '0, mean5 = '0, mean6 = '0;
  logic signed [14:0] most = '0, least = '0;            // 5
  logic bright = 1'b0, dark = 1'b0, above = 1'b0, below = 1'b0;  // 6
  logic defect = 1'b0;                                  // 7

  logic [1:0][12:0] inner1 = '0;                        // 1
  logic [3:0][12:0] outer1 = '0;
  logic [13:0] inner2 = '0, inner3 = '0;                // 2, 3
  logic [13:0] outer2a = '0, outer2b = '0;
  logic [14:0] outer3 = '0;
  // 8 times how far the direct neighbors stand out, and 2 times (green: once) how far
  // the pixel does
  logic signed [16:0] rise4 = '0, rise5 = '0, excess5 = '0;  // 4, 5

  top_t top_hi, top_lo;
  logic [15:0] part_hi, part_lo;
  logic signed [14:0] value;

  function automatic top_t highest(top_t s, top_t t);
    if (s.one >= t.one) return t.one >= s.two ? {s.one, t.one} : s;
    return s.one >= t.two ? {t.one, s.one} : t;
  endfunction

  function automatic top_t lowest(top_t s, top_t t);
    if (s.one <= t.one) return t.one <= s.two ? {s.one, t.one} : s;
    return s.one <= t.two ? {t.one, s.one} : t;
  endfunction

  function automatic logic [12:0] add(isp_px_t s, isp_px_t t);
    return {1'b0, s[11:0]} + {1'b0, t[11:0]};
  endfunction

  // At the end of the frame the window gives its last two lines at half speed: the frame
  // writer has to follow with three bytes per pixel.
  isp_window #(.FLUSH_EVERY(2)) window_inst (
    .clk, .width, .height(lines), .in_valid, .in_sof, .in_data,
    .out_valid(w_valid), .out_sof(w_sof), .out_eol(w_eol),
    .out_xodd(w_xodd), .out_yodd(w_yodd), .out_taps(taps), .busy
  );

  // The opposite neighbors: across, down, and the two diagonals
  assign a = {taps[4][11:0], taps[0][11:0], taps[2][11:0], taps[10][11:0]};
  assign b = {taps[20][11:0], taps[24][11:0], taps[22][11:0], taps[14][11:0]};

  assign top_hi  = highest(hi2[0], hi2[1]);
  assign top_lo  = lowest(lo2[0], lo2[1]);
  assign part_hi = 16'(hi3) * 16'(factor);
  assign part_lo = 16'(lo3) * 16'(factor);
  assign value   = {3'd0, p[5].data[11:0]};

  always_ff @(posedge clk) begin
    p[7:2] <= p[6:1];
    p[1]   <= {w_valid, w_sof, w_eol, w_xodd, w_yodd, taps[12]};

    // 1: the larger and the smaller one of each pair
    for (int i = 0; i < 4; i++) begin
      pair_hi[i] <= a[i] >= b[i] ? a[i] : b[i];
      pair_lo[i] <= a[i] >= b[i] ? b[i] : a[i];
      sum1[i]    <= {1'b0, a[i]} + {1'b0, b[i]};
    end

    // 2, 3: the second largest and the second smallest of all; the pair with the least
    // difference
    for (int i = 0; i < 2; i++) begin
      hi2[i] <= highest({pair_hi[2*i], pair_lo[2*i]}, {pair_hi[2*i+1], pair_lo[2*i+1]});
      lo2[i] <= lowest({pair_lo[2*i], pair_hi[2*i]}, {pair_lo[2*i+1], pair_hi[2*i+1]});
    end
    for (int i = 0; i < 4; i++) diff2[i] <= pair_hi[i] - pair_lo[i];
    sum2 <= sum1;

    hi3 <= top_hi.two;
    lo3 <= top_lo.two;
    for (int i = 0; i < 2; i++) begin
      if (diff2[2*i] <= diff2[2*i+1]) begin
        diff3[i] <= diff2[2*i];
        sum3[i]  <= sum2[2*i];
      end else begin
        diff3[i] <= diff2[2*i+1];
        sum3[i]  <= sum2[2*i+1];
      end
    end

    // 4, 5: the limits
    hi_part <= part_hi[15:4];
    lo_part <= part_lo[15:4];
    hi4     <= hi3;
    lo4     <= lo3;
    mean4   <= diff3[0] <= diff3[1] ? sum3[0][12:1] : sum3[1][12:1];

    most    <= 15'(hi4) + 15'(hi_part) + 15'(offset);
    least   <= 15'(lo4) - 15'(lo_part) - 15'(offset);
    mean5   <= mean4;

    // 1 to 5: the direct neighbors, and the pixels of the same colors around them
    inner1[0] <= add(taps[7], taps[17]);
    inner1[1] <= add(taps[11], taps[13]);
    outer1[0] <= add(taps[1], taps[23]);
    outer1[1] <= add(taps[3], taps[21]);
    outer1[2] <= add(taps[5], taps[19]);
    outer1[3] <= add(taps[9], taps[15]);
    inner2  <= {1'b0, inner1[0]} + {1'b0, inner1[1]};
    outer2a <= {1'b0, outer1[0]} + {1'b0, outer1[1]};
    outer2b <= {1'b0, outer1[2]} + {1'b0, outer1[3]};
    inner3  <= inner2;
    outer3  <= {1'b0, outer2a} + {1'b0, outer2b};
    rise4   <= {2'd0, inner3, 1'b0} - {2'd0, outer3};
    rise5   <= rise4;
    if (p[4].xodd == p[4].yodd)
      excess5 <= {5'd0, p[4].data[11:0]} - {5'd0, mean4};
    else
      excess5 <= {4'd0, p[4].data[11:0], 1'b0} - {4'd0, mean4, 1'b0};

    // 6: compare
    bright <= value > most;
    dark   <= value < least;
    above  <= keep_detail && rise5 > excess5;
    below  <= keep_detail && rise5 < excess5;
    mean6  <= mean5;

    // 7: replace
    defect <= 1'b0;
    if ((bright && !above) || (dark && !below)) begin
      defect <= p[6].valid;
      if (enable) p[7].data <= {1'b0, mean6};
    end
  end

  assign {out_valid, out_sof, out_eol, out_xodd, out_yodd, out_data} = p[7];
  assign out_defect = defect;
endmodule : defect_pixels
