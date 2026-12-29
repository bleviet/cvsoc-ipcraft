////////////////////////////////////////////////////////////////////////////////
// tile_means: the SystemVerilog variant of ip/image_enhance/rtl/tile_means.vhd.
//
// The brightness of 16 x 12 tiles of the image, for the local tone mapping. Each tile
// has the sum of its pixels and their number. The pixels of a tile in one row are summed
// up in registers and then added to the memory. After the last pixel of a row one cycle
// must be free: isp_window gives at least two.
//
// There are two banks: one is written while the other one can be read. `frame_done`
// exchanges them and clears the new one in the next 256 cycles. No pixel may come then:
// a camera pauses for several lines between two frames.
////////////////////////////////////////////////////////////////////////////////

module tile_means (
  input  logic        clk,

  input  logic        in_valid,
  input  logic        in_eol,
  input  logic [11:0] in_luma,
  input  logic [7:0]  in_tile,          // row, column
  input  logic        frame_done,

  input  logic        rd_clk,
  input  logic        rd_bank,
  input  logic [7:0]  rd_tile,
  output logic [27:0] rd_sum,
  output logic [15:0] rd_pixels,
  output logic        bank              // being written
);
  // A piece of a row
  typedef struct packed {
    logic [7:0] tile;
    logic [23:0] total;
    logic [11:0] number;
  } piece_t;

  piece_t now = '0, piece1 = '0, piece2 = '0;
  logic open_sum = 1'b0, last_pending = 1'b0;
  logic [3:1] add_valid = '0;
  logic [7:0] tile3 = '0;
  logic [43:0] total = '0;              // number of pixels, sum

  logic w_bank = 1'b0, clearing = 1'b0;
  logic [7:0] clear_tile = '0;

  logic ram_we;
  logic [8:0] ram_wr;
  logic [43:0] ram_d, ram_q, read_q;

  always_ff @(posedge clk) begin
    // 1: a piece of a row is complete
    add_valid[1] <= 1'b0;
    last_pending <= 1'b0;
    if (in_valid) begin
      if (open_sum && in_tile == now.tile) begin
        now.total  <= now.total + 24'(in_luma);
        now.number <= now.number + 12'd1;
      end else begin
        add_valid[1] <= open_sum;
        piece1       <= now;
        now          <= {in_tile, 24'(in_luma), 12'd1};
      end
      open_sum     <= !in_eol;
      last_pending <= in_eol;
    end else if (last_pending) begin
      add_valid[1] <= 1'b1;
      piece1       <= now;
    end

    // 2: the memory reads; 3: add
    add_valid[3:2] <= add_valid[2:1];
    piece2 <= piece1;
    tile3  <= piece2.tile;
    total  <= {ram_q[43:28] + 16'(piece2.number), ram_q[27:0] + 28'(piece2.total)};

    if (clearing) begin
      clear_tile <= clear_tile + 8'd1;
      if (clear_tile == 8'd255) clearing <= 1'b0;
    end
    if (frame_done) begin
      w_bank     <= !w_bank;
      clearing   <= 1'b1;
      clear_tile <= '0;
    end
  end

  assign ram_we = clearing || add_valid[3];
  assign ram_wr = {w_bank, clearing ? clear_tile : tile3};
  assign ram_d  = clearing ? 44'd0 : total;

  isp_ram #(.WIDTH(44), .ADDR_WIDTH(9)) sums (
    .wr_clk(clk), .wr_en(ram_we), .wr_addr(ram_wr), .wr_data(ram_d),
    .rd_clk(clk), .rd_addr({w_bank, piece1.tile}), .rd_data(ram_q)
  );
  // a copy with a reading port for camd
  isp_ram #(.WIDTH(44), .ADDR_WIDTH(9)) reading (
    .wr_clk(clk), .wr_en(ram_we), .wr_addr(ram_wr), .wr_data(ram_d),
    .rd_clk, .rd_addr({rd_bank, rd_tile}), .rd_data(read_q)
  );

  assign {rd_pixels, rd_sum} = read_q;
  assign bank = w_bank;
endmodule : tile_means
