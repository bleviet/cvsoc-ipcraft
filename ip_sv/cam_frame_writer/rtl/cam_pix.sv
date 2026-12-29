////////////////////////////////////////////////////////////////////////////////
// cam_pix: the SystemVerilog variant of ip/cam_frame_writer/rtl/cam_pix.vhd.
//
// Everything in the 96 MHz pixel clock domain: sensor capture and the image signal
// processor (ISP).
//
//   d5m_sampler   samples the sensor bus (sample_clk)       14 lines
//   d5m_capture   frames, lines, trim                       12-bit Bayer
//        |
//   raw_* --> temporal_denoise (a core of its own) --> clean_*
//        |
//        +--------------------------------------------+     (FMT_RAW: the top
//        |                                            |      8 bits, untouched)
//   isp_columns   subtract the column correction and  |
//                 `black`, limit at 0                 |
//   linear_* --> sensor_correction --> flat_*         |
//   white balance x gain_r / gain_g / gain_b (/256)   |
//        |                                            |
//   isp_window    5x5 neighbourhood ---- isp_stats    |
//        |                               (AE/AWB sums)|
//   isp_demosaic  Malvar-He-Cutler       RGB, 12 bit  |
//   isp_ccm       3x3 color matrix                    |
//   isp_bin       1x1, 2x2 or 4x4 average             |
//   rgb_* --> image_enhance --> graded_*              |
//   gamma         table 12 -> 8 bit per channel       |
//   luma          Y = (77 R + 150 G + 29 B) / 256     |
//        |                                            |
//   isp_pack  <---------------------------------------+
//        |        RGB8 (3 bytes), Mono8 or raw Bayer8 -> 64-bit words,
//        v        trailer and statistics
//   async_fifo (in cam_frame_writer)
//
// Every stage is a fixed pipeline without back-pressure: one pixel per clock at most,
// flags `valid`, `sof` (first pixel of the frame) and `eol` (last pixel of a line)
// travelling with the data.
//
// Configuration comes from the fabric clock domain:
//   sampled at each frame start: enable, div, trim, max_width, max_lines, fmt, bin
//   black, gains, col_scale, matrix: taken over together when `commit` toggles, and
//     used from the next frame start, so a frame never mixes two settings. They must be
//     stable when `commit` toggles and for 4 cycles after. The last lines of a frame can
//     still be on their way when the next one starts. So gains and matrix change when
//     the first pixel of the frame reaches them.
//   gamma table, column correction: written through their own ports in the fabric clock
//     domain (dual-clock RAMs); a change is visible at once.
////////////////////////////////////////////////////////////////////////////////

module cam_pix import cam_pkg::*; (
  input  logic         clk,             // 96 MHz
  input  logic         sample_clk,      // 96 MHz, phase set by camd

  // sensor pins
  input  logic [11:0]  d,
  input  logic         fval,
  input  logic         lval,
  input  logic         pixclk,

  // configuration (fabric clock domain)
  input  logic         enable,
  input  logic [1:0]   div,
  input  logic [55:0]  taps,
  input  logic [3:0]   period,
  input  logic         trim,
  input  logic [11:0]  max_width,
  input  logic [11:0]  max_lines,
  input  logic [1:0]   fmt,
  input  logic [1:0]   bin,
  input  logic [11:0]  black,
  input  logic [11:0]  gain_r,
  input  logic [11:0]  gain_g,
  input  logic [11:0]  gain_b,
  input  logic [11:0]  col_scale_r,
  input  logic [11:0]  col_scale_g,
  input  logic [11:0]  col_scale_b,
  input  logic [116:0] matrix,
  input  logic         commit,

  input  logic         tab_clk,
  input  logic         gam_we,
  input  logic [11:0]  gam_addr,
  input  logic [7:0]   gam_data,
  input  logic         col_we,
  input  logic [12:0]  col_addr,
  input  logic [9:0]   col_data,

  // The noise reduction between capture and ISP: a frame starts with raw_start, the
  // pixels come back some lines later, clean_done after the last one
  output logic         raw_start,
  output logic [11:0]  raw_width,
  output logic [11:0]  raw_lines,
  output logic         raw_valid,
  output logic [11:0]  raw_data,
  output logic         raw_done,
  input  logic         clean_valid,
  input  logic [11:0]  clean_data,
  input  logic         clean_sof,
  input  logic         clean_eol,
  input  logic         clean_done,

  // The corrections between black level and white balance
  output logic [11:0]  linear_width,
  output logic [11:0]  linear_lines,
  output logic         linear_valid,
  output logic         linear_sof,
  output logic         linear_sat,
  output logic [11:0]  linear_data,
  output logic         linear_done,
  input  logic         flat_valid,
  input  logic         flat_sof,
  input  logic         flat_sat,
  input  logic         flat_xodd,
  input  logic         flat_yodd,
  input  logic [11:0]  flat_data,
  input  logic         flat_done,

  // Sharpening, tone mapping and colors between binning and gamma table
  output logic [11:0]  rgb_width,
  output logic [11:0]  rgb_lines,
  output logic         rgb_valid,
  output logic         rgb_sof,
  output logic         rgb_eol,
  output logic [11:0]  rgb_r,
  output logic [11:0]  rgb_g,
  output logic [11:0]  rgb_b,
  output logic         rgb_done,
  input  logic         graded_valid,
  input  logic         graded_sof,
  input  logic         graded_eol,
  input  logic [11:0]  graded_r,
  input  logic [11:0]  graded_g,
  input  logic [11:0]  graded_b,
  input  logic         graded_done,

  // to async_fifo
  output logic         wr_en,
  output logic [CAP_WORD_WIDTH-1:0] wr_data,
  input  logic         wr_full
);
  // Everything that `commit` takes over together
  typedef struct packed {
    logic [11:0]  black;
    logic [11:0]  gain_r, gain_g, gain_b;
    logic [11:0]  scale_r, scale_g, scale_b;
    logic [116:0] matrix;
  } config_t;

  localparam logic [116:0] UNIT_MATRIX =
    {13'd1024, 39'd0, 13'd1024, 39'd0, 13'd1024};
  localparam config_t CONFIG_RESET =
    {12'd0, {3{12'd256}}, 36'd0, UNIT_MATRIX};

  // Capture
  logic frame_start;
  logic [11:0] f_width, f_lines;
  logic [11:0] st_lines, st_last_px;
  logic [15:0] st_line_period;
  logic st_irregular;
  logic [95:0] st_bits;
  logic [1:0] st_pixclk;
  logic s_valid, s_lval, s_fval;
  logic [11:0] s_d;

  // Configuration in this domain
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic c_s1 = 1'b0;
  logic c_s2 = 1'b0, c_s3 = 1'b0;
  config_t shadow = CONFIG_RESET;       // taken over with `commit`
  config_t work = CONFIG_RESET;         // of the frame that is being captured
  // The same where they are used
  logic [11:0] u_gain_r = 12'd256, u_gain_g = 12'd256, u_gain_b = 12'd256;
  logic [116:0] u_matrix = UNIT_MATRIX;
  logic [1:0] fmt_f = '0, bin_f = '0;

  // White balance, after isp_columns has subtracted the black level
  logic fl_valid = 1'b0, fl_sof = 1'b0, fl_sat = 1'b0, fl_xodd = 1'b0, fl_yodd = 1'b0;
  logic [11:0] fl_data = '0;
  logic b1_valid = 1'b0, b1_sof = 1'b0, b1_sat = 1'b0;
  logic [11:0] b1_v = '0, b1_gain = '0;
  logic b2_valid = 1'b0, b2_sof = 1'b0, b2_sat = 1'b0;
  logic [23:0] b2_prod = '0;
  logic [24:0] rnd;
  logic b3_valid = 1'b0, b3_sof = 1'b0;
  isp_px_t b3_data = '0;

  // Stages
  logic win_valid, win_sof, win_eol, win_xodd, win_yodd, win_busy;
  taps_t win_taps;
  logic dm_valid, dm_sof, dm_eol;
  logic [11:0] dm_r, dm_g, dm_b;
  logic cc_valid, cc_sof, cc_eol;
  logic [11:0] cc_r, cc_g, cc_b;
  logic bd_valid = 1'b0, bd_sof = 1'b0, bd_eol = 1'b0;
  logic [11:0] bd_r = '0, bd_g = '0, bd_b = '0;
  logic g1_valid = 1'b0, g1_sof = 1'b0, g1_eol = 1'b0;
  logic [7:0] gq_r, gq_g, gq_b;
  logic [15:0] y16;
  logic g2_valid = 1'b0, g2_sof = 1'b0, g2_eol = 1'b0;
  logic [23:0] g2_rgb = '0;
  logic [7:0] g2_y = '0;

  // The statistics are complete and the last RGB pixel has left
  logic flat_pend = 1'b0, rgb_end = 1'b0, pk_done;
  logic [4:0] idle = '0;

  logic pk_valid = 1'b0, pk_sof = 1'b0, pk_eol = 1'b0, pk_three = 1'b0;
  logic [23:0] pk_bytes = '0;

  stat_array_t stats;

  d5m_sampler sampler_inst (
    .clk(sample_clk), .d, .lval, .fval, .taps, .period,
    .rd_clk(clk), .rd_valid(s_valid), .rd_d(s_d), .rd_lval(s_lval), .rd_fval(s_fval)
  );

  d5m_capture capture_inst (
    .clk, .valid(s_valid), .d(s_d), .fval(s_fval), .lval(s_lval), .pixclk,
    .enable, .div, .trim, .max_width, .max_lines,
    .px_valid(raw_valid), .px_data(raw_data), .px_sof(), .px_eol(),
    .frame_start, .frame_done(raw_done), .frame_width(f_width), .frame_lines(f_lines),
    .st_lines, .st_last_px, .st_line_period, .st_irregular, .st_bits, .st_pixclk
  );

  assign raw_start = frame_start;
  assign raw_width = f_width;
  assign raw_lines = f_lines;

  assign rnd = {1'b0, b2_prod} + 25'd128;
  assign y16 = 16'd77 * 16'(gq_r) + 16'd150 * 16'(gq_g) + 16'd29 * 16'(gq_b) + 16'd128;

  always_ff @(posedge clk) begin
    // ── Configuration ─────────────────────────────────────────────────────
    c_s1 <= commit;
    c_s2 <= c_s1;
    c_s3 <= c_s2;
    if (c_s2 != c_s3)
      shadow <= {black, gain_r, gain_g, gain_b,
                 col_scale_r, col_scale_g, col_scale_b, matrix};
    if (frame_start) begin
      work  <= shadow;
      fmt_f <= fmt;
      bin_f <= bin;
    end

    // ── White balance ─────────────────────────────────────────────────────
    fl_valid <= flat_valid;
    fl_sof   <= flat_sof;
    fl_sat   <= flat_sat;
    fl_xodd  <= flat_xodd;
    fl_yodd  <= flat_yodd;
    fl_data  <= flat_data;
    if (flat_valid && flat_sof) begin
      u_gain_r <= work.gain_r;
      u_gain_g <= work.gain_g;
      u_gain_b <= work.gain_b;
    end
    if (win_valid && win_sof) u_matrix <= work.matrix;

    b1_valid <= fl_valid;
    b1_sof   <= fl_sof;
    b1_sat   <= fl_sat;
    b1_v     <= fl_data;
    if (fl_xodd == fl_yodd)
      b1_gain <= u_gain_g;
    else if (!fl_yodd)
      b1_gain <= u_gain_r;
    else
      b1_gain <= u_gain_b;

    b2_prod  <= b1_v * b1_gain;
    b2_valid <= b1_valid;
    b2_sof   <= b1_sof;
    b2_sat   <= b1_sat;

    b3_data  <= {b2_sat, rnd[24:20] != 0 ? 12'hFFF : rnd[19:8]};
    b3_valid <= b2_valid;
    b3_sof   <= b2_sof;

    // ── End of the RGB image: 31 cycles without a pixel ───────────────────
    rgb_end <= 1'b0;
    if (flat_done) begin
      flat_pend <= 1'b1;
      idle      <= '0;
    end else if (win_busy || win_valid || rgb_valid) begin
      idle <= '0;
    end else if (flat_pend && idle == 5'd31) begin
      flat_pend <= 1'b0;
      rgb_end   <= 1'b1;
    end else begin
      idle <= idle + 5'd1;
    end

    // ── Gamma table (read in the RAMs below), then luma ───────────────────
    // One more register before the gamma tables: their address registers sit inside
    // the RAM blocks, too far for the last stage of image_enhance.
    bd_valid <= graded_valid;
    bd_sof   <= graded_sof;
    bd_eol   <= graded_eol;
    bd_r     <= graded_r;
    bd_g     <= graded_g;
    bd_b     <= graded_b;

    g1_valid <= bd_valid;
    g1_sof   <= bd_sof;
    g1_eol   <= bd_eol;

    g2_y     <= y16[15:8];
    g2_rgb   <= {gq_b, gq_g, gq_r};
    g2_valid <= g1_valid;
    g2_sof   <= g1_sof;
    g2_eol   <= g1_eol;

    // ── Output format ─────────────────────────────────────────────────────
    pk_three <= fmt_f == FMT_RGB;
    if (fmt_f == FMT_RAW) begin
      pk_valid <= clean_valid;
      pk_sof   <= clean_sof;
      pk_eol   <= clean_eol;
      pk_bytes <= {16'd0, clean_data[11:4]};
    end else begin
      pk_valid <= g2_valid;
      pk_sof   <= g2_sof;
      pk_eol   <= g2_eol;
      pk_bytes <= fmt_f == FMT_RGB ? g2_rgb : {16'd0, g2_y};
    end
  end

  isp_columns columns_inst (
    .clk, .black(work.black),
    .scale_r(work.scale_r), .scale_g(work.scale_g), .scale_b(work.scale_b),
    .tab_clk, .tab_we(col_we), .tab_addr(col_addr), .tab_data(col_data),
    .in_valid(clean_valid), .in_sof(clean_sof), .in_eol(clean_eol), .in_data(clean_data),
    .out_valid(linear_valid), .out_sof(linear_sof), .out_sat(linear_sat),
    .out_xodd(), .out_yodd(), .out_data(linear_data)
  );

  assign linear_width = f_width;
  assign linear_lines = f_lines;
  assign linear_done  = clean_done;

  isp_window window_inst (
    .clk, .width(f_width), .height(f_lines),
    .in_valid(b3_valid), .in_sof(b3_sof), .in_data(b3_data),
    .out_valid(win_valid), .out_sof(win_sof), .out_eol(win_eol),
    .out_xodd(win_xodd), .out_yodd(win_yodd), .out_taps(win_taps), .busy(win_busy)
  );

  isp_stats stats_inst (
    .clk, .in_valid(win_valid), .in_sof(win_sof), .in_xodd(win_xodd), .in_yodd(win_yodd),
    .in_taps(win_taps), .latch(rgb_end), .stats
  );

  isp_demosaic demosaic_inst (
    .clk, .in_valid(win_valid), .in_sof(win_sof), .in_eol(win_eol),
    .in_xodd(win_xodd), .in_yodd(win_yodd), .in_taps(win_taps),
    .out_valid(dm_valid), .out_sof(dm_sof), .out_eol(dm_eol),
    .out_r(dm_r), .out_g(dm_g), .out_b(dm_b)
  );

  isp_ccm ccm_inst (
    .clk, .matrix(u_matrix),
    .in_valid(dm_valid), .in_sof(dm_sof), .in_eol(dm_eol),
    .in_r(dm_r), .in_g(dm_g), .in_b(dm_b),
    .out_valid(cc_valid), .out_sof(cc_sof), .out_eol(cc_eol),
    .out_r(cc_r), .out_g(cc_g), .out_b(cc_b)
  );

  isp_bin bin_inst (
    .clk, .log2(bin_f),
    .in_valid(cc_valid), .in_sof(cc_sof), .in_eol(cc_eol),
    .in_r(cc_r), .in_g(cc_g), .in_b(cc_b),
    .out_valid(rgb_valid), .out_sof(rgb_sof), .out_eol(rgb_eol),
    .out_r(rgb_r), .out_g(rgb_g), .out_b(rgb_b)
  );

  assign rgb_width = f_width >> bin_f;
  assign rgb_lines = f_lines >> bin_f;
  assign rgb_done  = rgb_end;

  isp_ram #(.WIDTH(8), .ADDR_WIDTH(12)) gamma_r (
    .wr_clk(tab_clk), .wr_en(gam_we), .wr_addr(gam_addr), .wr_data(gam_data),
    .rd_clk(clk), .rd_addr(bd_r), .rd_data(gq_r)
  );
  isp_ram #(.WIDTH(8), .ADDR_WIDTH(12)) gamma_g (
    .wr_clk(tab_clk), .wr_en(gam_we), .wr_addr(gam_addr), .wr_data(gam_data),
    .rd_clk(clk), .rd_addr(bd_g), .rd_data(gq_g)
  );
  isp_ram #(.WIDTH(8), .ADDR_WIDTH(12)) gamma_b (
    .wr_clk(tab_clk), .wr_en(gam_we), .wr_addr(gam_addr), .wr_data(gam_data),
    .rd_clk(clk), .rd_addr(bd_b), .rd_data(gq_b)
  );

  // Raw pixels are here long before the statistics, so the frame ends with those. The
  // other formats end with the last pixel.
  assign pk_done = fmt_f == FMT_RAW ? rgb_end : graded_done;

  isp_pack pack_inst (
    .clk, .in_valid(pk_valid), .in_sof(pk_sof), .in_eol(pk_eol),
    .in_three(pk_three), .in_bytes(pk_bytes), .frame_done(pk_done),
    .st_lines, .st_last_px, .st_line_period, .st_irregular, .st_bits, .st_pixclk, .stats,
    .wr_en, .wr_data, .wr_full
  );
endmodule : cam_pix
