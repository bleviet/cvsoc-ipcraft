////////////////////////////////////////////////////////////////////////////////
// d5m_capture: the SystemVerilog variant of ip/cam_frame_writer/rtl/d5m_capture.vhd.
//
// Turns the samples of the sensor's pixel bus into a pixel stream. It advances only
// with `valid`. `div` = 1 or 2 uses only every 2nd or 4th sample.
//
// With `trim` the sensor sends a window one pixel larger on every side (it is read out
// mirrored), and this block drops the first line of each frame and the first pixel of
// each line, so that the Bayer order is G R / B G again. Of what remains, `max_width`
// pixels of `max_lines` lines are kept.
//
// `enable` comes from another clock domain. `div`, `trim`, `max_width` and `max_lines`
// are sampled at each frame start. Capture starts at the next rise of FRAME_VALID after
// `enable`, so frames are never cut.
//
// frame_start comes with the first sample of FRAME_VALID high, frame_done one pixel
// period after it fell. The st_* results are valid from frame_done on.
////////////////////////////////////////////////////////////////////////////////

module d5m_capture (
  input  logic        clk,
  input  logic        valid,            // d, fval, lval are a new sample
  input  logic [11:0] d,
  input  logic        fval,
  input  logic        lval,
  input  logic        pixclk,           // the pin, sampled as data
  input  logic        enable,           // asynchronous
  input  logic [1:0]  div,              // use every 1st, 2nd, 4th sample
  input  logic        trim,
  input  logic [11:0] max_width,
  input  logic [11:0] max_lines,

  output logic        px_valid,
  output logic [11:0] px_data,
  output logic        px_sof,           // first pixel of the frame
  output logic        px_eol,           // pixel number max_width of the line

  output logic        frame_start,
  output logic        frame_done,
  output logic [11:0] frame_width,      // max_width, max_lines of the frame
  output logic [11:0] frame_lines,      // being captured

  output logic [11:0] st_lines,         // lines kept
  output logic [11:0] st_last_px,       // pixels kept in the last line
  output logic [15:0] st_line_period,
  output logic        st_irregular,
  output logic [95:0] st_bits,          // per Bayer position p: OR [24p+11:24p],
                                        // AND [24p+23:24p+12]
  output logic [1:0]  st_pixclk         // PIXCLK seen low, high
);
  typedef struct packed {
    logic [11:0] all_and;
    logic [11:0] all_or;
  } bits_t;

  // Input registers: placed in the I/O cells (FAST_INPUT_REGISTER).
  logic [11:0] d_r = '0;
  logic fval_r = 1'b0, lval_r = 1'b0, pclk_r = 1'b0;

  // The sample of this pixel period, and of the periods before
  logic [11:0] d_s = '0;
  logic fval_s = 1'b0, fval_p = 1'b0, fval_pp = 1'b0;
  logic lval_s = 1'b0, lval_p = 1'b0, pclk_s = 1'b0, tick_s = 1'b0;

  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic en_s1 = 1'b0;
  logic en_s2 = 1'b0;
  logic [1:0] div_cnt = '0;

  logic active = 1'b0, first = 1'b0, trim_f = 1'b0;
  logic [11:0] width_f = '0, width_m1 = '0, lines_f = '0;
  logic [11:0] col = '0;                // pixels seen in the line
  logic [11:0] raw_lines = '0;          // lines seen in the frame
  logic [11:0] pix = '0;                // pixels kept in the line
  logic [11:0] lines = '0;              // lines kept in the frame
  logic [11:0] last_px = '0;
  logic [15:0] lp_cnt = '0, period = '0;
  logic irregular = 1'b0;
  bits_t [3:0] bits = '0;
  logic [1:0] seen = '0;

  logic tick, keep_line, keep_pixel;
  logic [1:0] pos;                      // Bayer position

  assign frame_width = width_f;
  assign frame_lines = lines_f;

  assign tick       = div_cnt == 0;
  assign keep_line  = !trim_f || (raw_lines != 0 && lines < lines_f);
  assign keep_pixel = keep_line && (!trim_f || (col != 0 && pix < width_f));
  assign pos        = {lines[0], pix[0]};

  always_ff @(posedge clk) begin
    px_valid    <= 1'b0;
    px_sof      <= 1'b0;
    px_eol      <= 1'b0;
    frame_start <= 1'b0;
    frame_done  <= 1'b0;
    pclk_r      <= pixclk;
    en_s1       <= enable;
    en_s2       <= en_s1;

    if (valid) begin
      d_r    <= d;
      fval_r <= fval;
      lval_r <= lval;

      // ── One sample per pixel period ─────────────────────────────────────
      if (div == 2'd0 || (div == 2'd1 && div_cnt == 2'd1) || div_cnt == 2'd3)
        div_cnt <= '0;
      else
        div_cnt <= div_cnt + 2'd1;

      tick_s <= tick;
      if (tick) begin
        d_s     <= d_r;
        pclk_s  <= pclk_r;
        fval_s  <= fval_r;
        fval_p  <= fval_s;
        fval_pp <= fval_p;
        lval_s  <= lval_r;
        lval_p  <= lval_s;
      end

      px_data <= d_s;

      // ── Frame start: with the first sample of FRAME_VALID high, so the counters
      // are ready for a line that starts together with the frame.
      if (tick && fval_r && !fval_s) begin
        active    <= en_s2;
        first     <= 1'b1;
        trim_f    <= trim;
        width_f   <= max_width;
        width_m1  <= max_width - 12'd1;
        lines_f   <= max_lines;
        col       <= '0;
        raw_lines <= '0;
        pix       <= '0;
        lines     <= '0;
        irregular <= 1'b0;
        seen      <= '0;
        bits      <= {4{24'hFFF000}};   // AND, OR
        frame_start <= en_s2;

      end else if (tick_s) begin
        // ── Line period (between two rises of LINE_VALID) ─────────────────
        if (lval_s && !lval_p) begin
          if (active && lines != 0) period <= lp_cnt + 16'd1;
          lp_cnt <= '0;
        end else if (lp_cnt != 16'hFFFE) begin
          lp_cnt <= lp_cnt + 16'd1;
        end

        if (active) begin
          // ── Pixel ───────────────────────────────────────────────────────
          if (lval_s) begin
            if (keep_pixel) begin
              px_valid <= 1'b1;
              px_sof   <= first;
              first    <= 1'b0;
              px_eol   <= pix == width_m1;
              bits[pos].all_or  <= bits[pos].all_or | d_s;
              bits[pos].all_and <= bits[pos].all_and & d_s;
              seen[pclk_s] <= 1'b1;
              pix <= pix + 12'd1;
            end
            col <= col + 12'd1;
          end

          // ── Line end ────────────────────────────────────────────────────
          if (!lval_s && lval_p) begin
            if (keep_line) begin
              if (lines != 0 && pix != last_px) irregular <= 1'b1;
              last_px <= pix;
              lines   <= lines + 12'd1;
            end
            raw_lines <= raw_lines + 12'd1;
            col       <= '0;
            pix       <= '0;
          end

          // ── Frame end, one pixel period after FRAME_VALID fell (a last line that
          // ends together with the frame is counted first) ───────────────────
          if (!fval_p && fval_pp) begin
            active         <= 1'b0;
            frame_done     <= 1'b1;
            st_lines       <= lines;
            st_last_px     <= last_px;
            st_line_period <= period;
            st_irregular   <= irregular;
            st_bits        <= bits;
            st_pixclk      <= seen;
          end
        end
      end
    end
  end
endmodule : d5m_capture
