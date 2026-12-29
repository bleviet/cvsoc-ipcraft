////////////////////////////////////////////////////////////////////////////////
// isp_demosaic: the SystemVerilog variant of ip/cam_frame_writer/rtl/isp_demosaic.vhd.
//
// Bayer (G R / B G) to RGB, 12 bits per channel: Malvar-He-Cutler linear interpolation.
// It needs the 5x5 neighbourhood and only additions and shifts. With c the centre,
// N S W E its direct neighbours, D the sum of the four diagonal ones and N2 S2 W2 E2
// those two pixels away (all times 16):
//
//   green at red or blue      8c + 4(N+S+W+E) - 2(N2+S2+W2+E2)
//   color left and right      10c + 8(W+E) - 2D - 2(W2+E2) + (N2+S2)
//   color above and below     10c + 8(N+S) - 2D - 2(N2+S2) + (W2+E2)
//   red at blue, blue at red  12c + 4D - 3(N2+S2+W2+E2)
//
// Results are rounded and limited to 0..4095. Latency: 3 clock cycles.
////////////////////////////////////////////////////////////////////////////////

module isp_demosaic import cam_pkg::*; (
  input  logic        clk,
  input  logic        in_valid,
  input  logic        in_sof,
  input  logic        in_eol,
  input  logic        in_xodd,
  input  logic        in_yodd,
  input  taps_t       in_taps,

  output logic        out_valid,
  output logic        out_sof,
  output logic        out_eol,
  output logic [11:0] out_r,
  output logic [11:0] out_g,
  output logic [11:0] out_b
);
  typedef logic signed [18:0] sum_t;

  function automatic sum_t tap(taps_t t, int r, int c);
    return {7'd0, t[5*r+c][11:0]};
  endfunction

  function automatic logic [11:0] clamp(sum_t v);
    sum_t r;
    r = (v + 19'sd8) >>> 4;
    if (r < 0) return 12'd0;
    if (r > 19'sd4095) return 12'd4095;
    return r[11:0];
  endfunction

  // Stage 1: partial sums
  sum_t s1_c = '0, s1_hs = '0, s1_vs = '0, s1_ds = '0, s1_h2 = '0, s1_v2 = '0;
  logic s1_valid = 1'b0, s1_sof = 1'b0, s1_eol = 1'b0, s1_xodd = 1'b0, s1_yodd = 1'b0;
  // Stage 2: the four interpolations (times 16)
  sum_t s2_c = '0, s2_fg = '0, s2_fh = '0, s2_fv = '0, s2_fd = '0;
  logic s2_valid = 1'b0, s2_sof = 1'b0, s2_eol = 1'b0, s2_xodd = 1'b0, s2_yodd = 1'b0;

  always_ff @(posedge clk) begin
    s1_c     <= tap(in_taps, 2, 2);
    s1_hs    <= tap(in_taps, 2, 1) + tap(in_taps, 2, 3);
    s1_vs    <= tap(in_taps, 1, 2) + tap(in_taps, 3, 2);
    s1_ds    <= tap(in_taps, 1, 1) + tap(in_taps, 1, 3) +
                tap(in_taps, 3, 1) + tap(in_taps, 3, 3);
    s1_h2    <= tap(in_taps, 2, 0) + tap(in_taps, 2, 4);
    s1_v2    <= tap(in_taps, 0, 2) + tap(in_taps, 4, 2);
    s1_valid <= in_valid;
    s1_sof   <= in_sof;
    s1_eol   <= in_eol;
    s1_xodd  <= in_xodd;
    s1_yodd  <= in_yodd;

    s2_c     <= s1_c <<< 4;
    s2_fg    <= (s1_c <<< 3) + ((s1_hs + s1_vs) <<< 2) - ((s1_h2 + s1_v2) <<< 1);
    s2_fh    <= (s1_c <<< 3) + (s1_c <<< 1) + (s1_hs <<< 3) - (s1_ds <<< 1) -
                (s1_h2 <<< 1) + s1_v2;
    s2_fv    <= (s1_c <<< 3) + (s1_c <<< 1) + (s1_vs <<< 3) - (s1_ds <<< 1) -
                (s1_v2 <<< 1) + s1_h2;
    s2_fd    <= (s1_c <<< 3) + (s1_c <<< 2) + (s1_ds <<< 2) -
                ((s1_h2 + s1_v2) <<< 1) - (s1_h2 + s1_v2);
    s2_valid <= s1_valid;
    s2_sof   <= s1_sof;
    s2_eol   <= s1_eol;
    s2_xodd  <= s1_xodd;
    s2_yodd  <= s1_yodd;

    out_valid <= s2_valid;
    out_sof   <= s2_sof;
    out_eol   <= s2_eol;
    case ({s2_yodd, s2_xodd})
      2'b00: begin                      // green, red left and right
        out_r <= clamp(s2_fh);
        out_g <= clamp(s2_c);
        out_b <= clamp(s2_fv);
      end
      2'b01: begin                      // red
        out_r <= clamp(s2_c);
        out_g <= clamp(s2_fg);
        out_b <= clamp(s2_fd);
      end
      2'b10: begin                      // blue
        out_r <= clamp(s2_fd);
        out_g <= clamp(s2_fg);
        out_b <= clamp(s2_c);
      end
      default: begin                    // green, blue left and right
        out_r <= clamp(s2_fv);
        out_g <= clamp(s2_c);
        out_b <= clamp(s2_fh);
      end
    endcase
  end
endmodule : isp_demosaic
