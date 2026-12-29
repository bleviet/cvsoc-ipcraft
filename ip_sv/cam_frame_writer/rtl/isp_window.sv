////////////////////////////////////////////////////////////////////////////////
// isp_window: the SystemVerilog variant of ip/cam_frame_writer/rtl/isp_window.vhd.
//
// The 5x5 neighbourhood of every pixel of a frame. Four line buffers hold the previous
// four lines; with the incoming line they give a column of five pixels, which shifts
// through a 5x5 register window. The output has exactly the size of the input: at the
// borders the missing neighbours are mirrored (pixel -1 = pixel 1, -2 = 2, W = W - 2,
// W + 1 = W - 3, and the same for lines), which keeps every tap on its own Bayer color.
//
// To deliver the last two pixels of a line and the last two lines of a frame the block
// shifts on its own: two cycles after each line, and two whole lines after the last
// line, one pixel every FLUSH_EVERY cycles. `busy` is high during those flushes. Two
// free cycles between two lines are enough, and the output has them too.
//
// `width` and `height` (4..4094, even) must be stable from one in_sof to the end of the
// frame. in_sof restarts everything.
//
// Latency: 3 clock cycles from the input pixel that completes a window.
////////////////////////////////////////////////////////////////////////////////

module isp_window import cam_pkg::*; #(
  parameter int FLUSH_EVERY = 1
) (
  input  logic        clk,
  input  logic [11:0] width,
  input  logic [11:0] height,

  input  logic        in_valid,
  input  logic        in_sof,
  input  isp_px_t     in_data,

  output logic        out_valid,
  output logic        out_sof,
  output logic        out_eol,
  output logic        out_xodd,         // centre pixel: odd column
  output logic        out_yodd,         // centre pixel: odd line
  output taps_t       out_taps,
  output logic        busy
);
  localparam int PAUSE_BITS = FLUSH_EVERY > 1 ? $clog2(FLUSH_EVERY) : 1;

  // Flags of the window centre (x = cx - 2, y = cy - 2)
  typedef struct packed {
    logic ok;                           // the centre is inside the frame
    logic x0, x1, xl1, xl;              // x = 0, 1, W - 2, W - 1
    logic y0, y1, yl1, yl;
    logic xodd, yodd;
  } flags_t;

  // Position of the next input column (cx, cy); flush counters
  logic [12:0] cx = '0, cy = '0;
  logic [1:0] hfl = '0, vfl = '0;
  logic [PAUSE_BITS-1:0] pause = '0;

  // This cycle's column, if any: an input pixel, or a flush column
  logic tick;
  logic [12:0] tcx, tcy, w_m1, h_m1;

  // Stage 1: line-buffer outputs and the flags of the column
  logic t1_tick = 1'b0, t2_tick = 1'b0;
  logic [11:0] t1_cx = '0;
  isp_px_t t1_in = '0, q1, q2, q3, q4;
  flags_t t0_f, t1_f = '0, t2_f = '0;

  isp_px_t [4:0] colm;                  // 0 = newest line
  isp_px_t [4:0][4:0] win = '0;         // [line][column], 0 = newest

  assign w_m1 = {1'b0, width} - 13'd1;
  assign h_m1 = {1'b0, height} - 13'd1;

  assign tick = in_valid || hfl != 0 || (vfl != 0 && pause == 0);
  assign tcx  = in_valid && in_sof ? 13'd0 : cx;
  assign tcy  = in_valid && in_sof ? 13'd0 : cy;
  assign busy = hfl != 0 || vfl != 0;

  always_comb begin
    t0_f.ok   = tcx >= 13'd2 && tcy >= 13'd2;
    t0_f.x0   = tcx == 13'd2;
    t0_f.x1   = tcx == 13'd3;
    t0_f.xl1  = tcx == {1'b0, width};
    t0_f.xl   = tcx == {1'b0, width} + 13'd1;
    t0_f.y0   = tcy == 13'd2;
    t0_f.y1   = tcy == 13'd3;
    t0_f.yl1  = tcy == {1'b0, height};
    t0_f.yl   = tcy == {1'b0, height} + 13'd1;
    t0_f.xodd = tcx[0];
    t0_f.yodd = tcy[0];
  end

  always_ff @(posedge clk) begin
    // ── Stage 0: advance the position ─────────────────────────────────────
    t1_tick <= tick;
    if (tick)
      pause <= PAUSE_BITS'(FLUSH_EVERY - 1);
    else if (pause != 0)
      pause <= pause - 1'b1;

    if (tick) begin
      t1_cx <= tcx[11:0];
      t1_in <= in_data;
      t1_f  <= t0_f;

      cx <= tcx + 13'd1;
      cy <= tcy;
      if (in_valid) begin
        if (in_sof) begin
          vfl <= '0;
          hfl <= '0;
        end
        if (tcx == w_m1) hfl <= 2'd2;
      end else if (hfl != 0) begin
        hfl <= hfl - 2'd1;
        if (hfl == 2'd1) begin          // the line is complete
          cx <= '0;
          cy <= cy + 13'd1;
          if (cy == h_m1)
            vfl <= 2'd2;
          else if (vfl != 0)
            vfl <= vfl - 2'd1;
        end
      end else if (cx == w_m1) begin    // a column of a flush line
        hfl <= 2'd2;
      end
    end

    // ── Stage 1: the column of five lines enters the window ───────────────
    t2_tick <= t1_tick;
    t2_f    <= t1_f;
    if (t1_tick)
      for (int r = 0; r < 5; r++) win[r] <= {win[r][3:0], colm[r]};

    // ── Stage 2: the taps, mirrored at the left and right edges ───────────
    out_valid <= t2_tick && t2_f.ok;
    out_sof   <= t2_tick && t2_f.ok && t2_f.x0 && t2_f.y0;
    out_eol   <= t2_tick && t2_f.ok && t2_f.xl;
    out_xodd  <= t2_f.xodd;
    out_yodd  <= t2_f.yodd;
    for (int r = 0; r < 5; r++) begin
      // Tap row r (top = 0) is window line 4 - r; tap column c (left = 0) is window
      // column 4 - c.
      out_taps[5*r+2] <= win[4-r][2];
      // left neighbours: window columns 3 (x - 1) and 4 (x - 2)
      out_taps[5*r+1] <= t2_f.x0 ? win[4-r][1] : win[4-r][3];
      out_taps[5*r+0] <= t2_f.x0 ? win[4-r][0] : t2_f.x1 ? win[4-r][2] : win[4-r][4];
      // right neighbours: window columns 1 (x + 1) and 0 (x + 2)
      out_taps[5*r+3] <= t2_f.xl ? win[4-r][3] : win[4-r][1];
      out_taps[5*r+4] <= t2_f.xl ? win[4-r][4] : t2_f.xl1 ? win[4-r][2] : win[4-r][0];
    end
  end

  // ── Line buffers: line n at the input, lines n-1 .. n-4 from the RAMs ──────
  // Column x is read when its pixel arrives and rewritten, one line older in each RAM,
  // a cycle later.
  isp_ram ram1 (.wr_clk(clk), .wr_en(t1_tick), .wr_addr(t1_cx), .wr_data(t1_in),
                .rd_clk(clk), .rd_addr(tcx[11:0]), .rd_data(q1));
  isp_ram ram2 (.wr_clk(clk), .wr_en(t1_tick), .wr_addr(t1_cx), .wr_data(q1),
                .rd_clk(clk), .rd_addr(tcx[11:0]), .rd_data(q2));
  isp_ram ram3 (.wr_clk(clk), .wr_en(t1_tick), .wr_addr(t1_cx), .wr_data(q2),
                .rd_clk(clk), .rd_addr(tcx[11:0]), .rd_data(q3));
  isp_ram ram4 (.wr_clk(clk), .wr_en(t1_tick), .wr_addr(t1_cx), .wr_data(q3),
                .rd_clk(clk), .rd_addr(tcx[11:0]), .rd_data(q4));

  // Index 0 = line cy (newest) .. 4 = line cy - 4; the centre line is index 2. Mirror
  // at the top (y = 0, 1) and the bottom (y = H - 2, H - 1).
  always_comb begin
    colm[2] = q2;
    // lines below the centre: index 1 (y + 1), 0 (y + 2)
    colm[1] = t1_f.yl ? q3 : q1;
    colm[0] = t1_f.yl ? q4 : t1_f.yl1 ? q2 : t1_in;
    // lines above the centre: index 3 (y - 1), 4 (y - 2)
    colm[3] = t1_f.y0 ? q1 : q3;
    colm[4] = t1_f.y0 ? t1_in : t1_f.y1 ? q2 : q4;
  end
endmodule : isp_window
