////////////////////////////////////////////////////////////////////////////////
// white_zones: the SystemVerilog variant of ip/sensor_correction/rtl/white_zones.vhd.
//
// Colors of 8 x 6 zones of the image, for the white balance. Works on 2 x 2 Bayer cells
// (G1 R / B G2). A cell counts if none of its pixels is saturated, its green (the mean
// of G1 and G2) is at least `level`, and red and blue lie within their limits, in 1/256
// of green. A zone has four words of 32 bits:
//
//   0, 1, 2   sums of red, green and blue over the cells that count
//   3         [15:0] their number, [31:16] number of cells with a saturated pixel
//
// The cells of a zone in one row are summed up in registers and then added to the
// memory. There are two banks: one is written while the other one can be read.
// `frame_done` exchanges them.
////////////////////////////////////////////////////////////////////////////////

module white_zones import cam_pkg::*; (
  input  logic         clk,

  // stable during a frame
  input  logic [11:0]  level,
  input  logic [11:0]  red_min,
  input  logic [11:0]  red_max,
  input  logic [11:0]  blue_min,
  input  logic [11:0]  blue_max,

  input  logic         in_valid,
  input  logic         in_sof,
  input  logic         in_eol,
  input  logic         in_xodd,
  input  logic         in_yodd,
  input  isp_px_t      in_data,
  input  logic [5:0]   in_zone,         // row, column
  input  logic         frame_done,

  input  logic         rd_clk,
  input  logic         rd_bank,
  input  logic [5:0]   rd_zone,
  output logic [127:0] rd_data,
  output logic         bank             // being written
);
  // What travels with a cell
  typedef struct packed {
    logic valid, eol, sat;
    logic [5:0] zone;
    logic [11:0] r, g, b;
  } cell_t;

  // Sums of a piece of a row
  typedef struct packed {
    logic [22:0] r, g, b;
    logic [10:0] n, sat;
  } sums_t;

  logic [10:0] column = '0, rd_column;
  isp_px_t left = '0;                   // the pixel left of this one
  isp_px_t store_r, store_g;            // the upper half of the cell

  logic s1_valid = 1'b0, s1_eol = 1'b0;  // the lower half of the cell
  logic [5:0] s1_zone = '0;
  isp_px_t b1 = '0, g1 = '0;
  logic [12:0] g;
  cell_t [4:2] c = '0;
  logic [23:0] r_lo = '0, r_hi = '0, b_lo = '0, b_hi = '0;
  logic counts = 1'b0;

  logic [5:0] zone = '0;
  logic open_sum = 1'b0;                // `sums` has something
  logic new_zone;
  sums_t sums = '0, sum;

  logic last_pending = 1'b0;
  logic [2:1] add_valid = '0;
  logic [5:0] add_zone = '0, add_zone2 = '0;
  sums_t add_sums = '0, add_sums2 = '0;
  logic add_first = 1'b0;
  logic [63:0] seen = '0;
  logic w_bank = 1'b0;

  logic ram_we = 1'b0;
  logic [127:0] ram_d = '0, ram_q, old;
  logic [6:0] ram_wr = '0;

  // ── The upper half of the cells waits for the lower one ───────────────────
  assign rd_column = in_sof && in_valid ? 11'd0 : column;
  isp_ram #(.WIDTH(26), .ADDR_WIDTH(11)) store (
    .wr_clk(clk), .wr_en(in_valid && in_xodd && !in_yodd), .wr_addr(column),
    .wr_data({in_data, left}), .rd_clk(clk), .rd_addr(rd_column),
    .rd_data({store_r, store_g})
  );

  assign g = {1'b0, store_g[11:0]} + {1'b0, g1[11:0]};

  // The sums with the cell c[4]
  assign new_zone = open_sum && c[4].zone != zone;
  always_comb begin
    sum = open_sum && !new_zone ? sums : '0;
    if (counts) begin
      sum.r = sum.r + 23'(c[4].r);
      sum.g = sum.g + 23'(c[4].g);
      sum.b = sum.b + 23'(c[4].b);
      sum.n = sum.n + 11'd1;
    end
    if (c[4].sat) sum.sat = sum.sat + 11'd1;
  end

  assign old = add_first ? 128'd0 : ram_q;

  always_ff @(posedge clk) begin
    s1_valid <= 1'b0;
    s1_eol   <= 1'b0;
    s1_zone  <= '0;
    if (in_valid) begin
      left   <= in_data;
      column <= in_eol ? 11'd0 : rd_column + 11'(in_xodd);
      if (in_xodd && in_yodd) begin
        s1_valid <= 1'b1;
        s1_eol   <= in_eol;
        s1_zone  <= in_zone;
        b1       <= left;
        g1       <= in_data;
      end
    end

    // 2: the whole cell. 3, 4: does it count?
    c[4:3]     <= c[3:2];
    c[2].valid <= s1_valid;
    c[2].eol   <= s1_eol;
    c[2].zone  <= s1_zone;
    c[2].g     <= g[12:1];
    c[2].r     <= store_r[11:0];
    c[2].b     <= b1[11:0];
    c[2].sat   <= store_g[12] || store_r[12] || b1[12] || g1[12];

    r_lo <= 24'(c[2].g) * 24'(red_min);
    r_hi <= 24'(c[2].g) * 24'(red_max);
    b_lo <= 24'(c[2].g) * 24'(blue_min);
    b_hi <= 24'(c[2].g) * 24'(blue_max);

    counts <= !c[3].sat && c[3].g >= level &&
              {4'd0, c[3].r, 8'd0} >= r_lo && {4'd0, c[3].r, 8'd0} <= r_hi &&
              {4'd0, c[3].b, 8'd0} >= b_lo && {4'd0, c[3].b, 8'd0} <= b_hi;

    // 5: sum up the cells of a zone in this row
    add_valid <= {add_valid[1], 1'b0};
    if (c[4].valid) begin
      if (new_zone) begin
        add_valid[1] <= 1'b1;
        add_zone     <= zone;
        add_sums     <= sums;
      end
      sums     <= sum;
      zone     <= c[4].zone;
      open_sum <= 1'b1;
    end
    // The last zone of the row, one cycle later: the cycle after a cell is free.
    if (c[4].valid && c[4].eol) begin
      open_sum     <= 1'b0;
      last_pending <= 1'b1;
    end else if (last_pending) begin
      last_pending <= 1'b0;
      add_valid[1] <= 1'b1;
      add_zone     <= zone;
      add_sums     <= sums;
    end

    // 6: the memory reads; 7: add and write
    add_zone2 <= add_zone;
    add_sums2 <= add_sums;
    add_first <= !seen[add_zone];
    if (add_valid[1]) seen[add_zone] <= 1'b1;

    ram_we <= add_valid[2];
    ram_wr <= {w_bank, add_zone2};
    ram_d  <= {old[127:112] + 16'(add_sums2.sat), old[111:96] + 16'(add_sums2.n),
               old[95:64] + 32'(add_sums2.b), old[63:32] + 32'(add_sums2.g),
               old[31:0] + 32'(add_sums2.r)};

    if (frame_done) begin
      w_bank <= !w_bank;
      seen   <= '0;
    end
  end

  isp_ram #(.WIDTH(128), .ADDR_WIDTH(7)) sums_ram (
    .wr_clk(clk), .wr_en(ram_we), .wr_addr(ram_wr), .wr_data(ram_d),
    .rd_clk(clk), .rd_addr({w_bank, add_zone}), .rd_data(ram_q)
  );
  // a copy with a reading port for camd
  isp_ram #(.WIDTH(128), .ADDR_WIDTH(7)) read_ram (
    .wr_clk(clk), .wr_en(ram_we), .wr_addr(ram_wr), .wr_data(ram_d),
    .rd_clk, .rd_addr({rd_bank, rd_zone}), .rd_data
  );

  assign bank = w_bank;
endmodule : white_zones
