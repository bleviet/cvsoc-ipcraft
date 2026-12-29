////////////////////////////////////////////////////////////////////////////////
// isp_columns: the SystemVerilog variant of ip/cam_frame_writer/rtl/isp_columns.vhd.
//
// Column correction and black level. Each column of the sensor has a small offset of
// its own, which camd measures in the dark and writes to the table:
//
//   out = in - (table[row mod 2][column] * scale of the color) - black
//
// rounded, and limited to 0..4095. The table is signed, in 1/4 of a 12-bit step. The
// scale (1/256) follows the sensor's gain; 0 switches the correction off. A saturated
// pixel (top 8 bits all 1) gets no column correction: its value does not contain the
// offset.
//
// One pixel per clock at most, 6 cycles of latency.
////////////////////////////////////////////////////////////////////////////////

module isp_columns (
  input  logic        clk,

  // stable during a frame
  input  logic [11:0] black,
  input  logic [11:0] scale_r,
  input  logic [11:0] scale_g,
  input  logic [11:0] scale_b,

  // table, written in another clock domain
  input  logic        tab_clk,
  input  logic        tab_we,
  input  logic [12:0] tab_addr,         // odd row, column
  input  logic [9:0]  tab_data,

  input  logic        in_valid,
  input  logic        in_sof,
  input  logic        in_eol,
  input  logic [11:0] in_data,

  output logic        out_valid,
  output logic        out_sof,
  output logic        out_sat,
  output logic        out_xodd,
  output logic        out_yodd,
  output logic [11:0] out_data
);
  // What travels with a pixel
  typedef struct packed {
    logic valid, sof, sat, xodd, yodd;
    logic [11:0] data;
  } px_t;

  // Position of the next pixel, and of this one
  logic [11:0] x = '0, px;
  logic y = 1'b0, py;

  px_t [6:1] p = '0;
  logic [12:0] addr = '0;               // with p[1]
  logic [9:0] q;                        // with p[2]
  logic signed [9:0] value = '0;        // with p[3]
  logic [11:0] scale = '0;              // with p[3]
  logic signed [22:0] prod = '0, rnd;   // with p[4]
  logic signed [13:0] total = '0;       // with p[5]
  logic signed [14:0] diff;

  isp_ram #(.WIDTH(10), .ADDR_WIDTH(13)) table_inst (
    .wr_clk(tab_clk), .wr_en(tab_we), .wr_addr(tab_addr), .wr_data(tab_data),
    .rd_clk(clk), .rd_addr(addr), .rd_data(q)
  );

  assign px   = in_sof ? 12'd0 : x;
  assign py   = in_sof ? 1'b0 : y;
  assign rnd  = prod + 23'sd512;
  assign diff = $signed({3'b000, p[5].data}) - 15'(total);

  always_ff @(posedge clk) begin
    p[6:2] <= p[5:1];

    // 1: position and address
    p[1].valid <= in_valid;
    p[1].sof   <= in_sof;
    if (in_valid) begin
      addr      <= {py, px};
      p[1].xodd <= px[0];
      p[1].yodd <= py;
      p[1].data <= in_data;
      p[1].sat  <= in_data[11:4] == 8'hFF;
      x         <= in_eol ? 12'd0 : px + 12'd1;
      y         <= py ^ in_eol;
    end

    // 2: the RAM reads; 3: value and factor
    value <= q;
    if (p[2].sat)
      scale <= '0;
    else if (p[2].xodd == p[2].yodd)
      scale <= scale_g;
    else if (!p[2].yodd)
      scale <= scale_r;
    else
      scale <= scale_b;

    // 4: value x factor, in 1/1024 of a 12-bit step; 5: rounded, plus black
    prod  <= value * $signed({1'b0, scale});
    total <= 14'($signed(rnd[22:10])) + $signed({2'b00, black});

    // 6: subtract
    if (diff < 0)
      p[6].data <= '0;
    else if (diff > 15'sd4095)
      p[6].data <= '1;
    else
      p[6].data <= diff[11:0];
  end

  assign out_valid = p[6].valid;
  assign out_sof   = p[6].sof;
  assign out_sat   = p[6].sat;
  assign out_xodd  = p[6].xodd;
  assign out_yodd  = p[6].yodd;
  assign out_data  = p[6].data;
endmodule : isp_columns
