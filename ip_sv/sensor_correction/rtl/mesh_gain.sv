////////////////////////////////////////////////////////////////////////////////
// mesh_gain: the SystemVerilog variant of ip/sensor_correction/rtl/mesh_gain.vhd.
//
// A factor for every pixel, from a mesh over the image. The mesh has 16 x 12 cells of
// equal size, so 17 x 13 nodes, for up to four planes (colors), and two banks. Between
// the nodes the factor is interpolated along both axes.
//
// The four nodes around a pixel are needed at once: of two neighboring columns one is
// even and one is odd, and the same is true for the rows. So the nodes are in four
// memories, by the parity of row and column.
//
// step_x = 16 * 65536 / width and step_y = 12 * 65536 / lines, rounded down, are the
// parts of a cell from one pixel to the next.
//
// One pixel per clock at most. `cell_x`, `cell_y` belong to the pixel of the cycle
// before, `gain` comes MESH_LATENCY cycles after its pixel.
////////////////////////////////////////////////////////////////////////////////

package mesh_gain_pkg;
  localparam int MESH_LATENCY = 7;
endpackage : mesh_gain_pkg

module mesh_gain (
  input  logic        clk,

  // stable during a frame
  input  logic [15:0] step_x,
  input  logic [15:0] step_y,
  input  logic        bank,

  // nodes, written in another clock domain. Factors in 1/512
  input  logic        tab_clk,
  input  logic        tab_we,
  input  logic        tab_bank,
  input  logic [1:0]  tab_plane,
  input  logic [4:0]  tab_x,
  input  logic [3:0]  tab_y,
  input  logic [11:0] tab_data,

  input  logic        in_valid,
  input  logic        in_sof,
  input  logic        in_eol,
  input  logic [1:0]  in_plane,

  output logic [3:0]  cell_x,
  output logic [3:0]  cell_y,
  output logic [15:0] gain              // in 1/8192
);
  typedef logic [19:0] pos_t;           // cell, 1/65536 of a cell

  // Position of the next pixel, and of this one
  pos_t px = '0, py = '0, x, y;

  pos_t x1 = '0, y1 = '0;                               // 1
  logic [1:0] plane1 = '0, plane2 = '0;
  logic [3:0] x_even = '0, x_odd = '0;                  // 2: half node numbers
  logic [2:0] y_even = '0, y_odd = '0;
  logic [11:0] q_ee, q_oe, q_eo, q_oo;                  // 3: column, row
  logic [3:2] xodd = '0, yodd = '0;
  logic [5:2][7:0] fx = '0;
  logic [4:2][7:0] fy = '0;
  logic [11:0] n_lt = '0, n_rt = '0, n_lb = '0, n_rb = '0;  // 4
  logic [17:0] left = '0, right = '0;                   // 5
  logic [26:0] sum = '0, rounded;                       // 6
  logic [15:0] g = '0;                                  // 7

  logic [3:0] we;                       // odd row * 2 + odd column
  logic [9:0] wr_addr;

  // a at frac = 0, b at frac = 256; in 1/256
  function automatic logic [26:0] mix(logic [17:0] a, logic [17:0] b, logic [7:0] frac);
    return 27'(a) * 27'(9'd256 - {1'b0, frac}) + 27'(b) * 27'(frac);
  endfunction

  function automatic logic [17:0] down(logic [11:0] top, logic [11:0] bottom,
                                       logic [7:0] frac);
    logic [26:0] m;
    m = mix(18'(top), 18'(bottom), frac);
    return m[19:2];
  endfunction

  assign wr_addr = {tab_bank, tab_plane, tab_y[3:1], tab_x[4:1]};
  assign we      = tab_we ? 4'd1 << {tab_y[0], tab_x[0]} : 4'd0;

  isp_ram #(.WIDTH(12), .ADDR_WIDTH(10)) ram_ee (
    .wr_clk(tab_clk), .wr_en(we[0]), .wr_addr, .wr_data(tab_data),
    .rd_clk(clk), .rd_addr({bank, plane2, y_even, x_even}), .rd_data(q_ee)
  );
  isp_ram #(.WIDTH(12), .ADDR_WIDTH(10)) ram_oe (
    .wr_clk(tab_clk), .wr_en(we[1]), .wr_addr, .wr_data(tab_data),
    .rd_clk(clk), .rd_addr({bank, plane2, y_even, x_odd}), .rd_data(q_oe)
  );
  isp_ram #(.WIDTH(12), .ADDR_WIDTH(10)) ram_eo (
    .wr_clk(tab_clk), .wr_en(we[2]), .wr_addr, .wr_data(tab_data),
    .rd_clk(clk), .rd_addr({bank, plane2, y_odd, x_even}), .rd_data(q_eo)
  );
  isp_ram #(.WIDTH(12), .ADDR_WIDTH(10)) ram_oo (
    .wr_clk(tab_clk), .wr_en(we[3]), .wr_addr, .wr_data(tab_data),
    .rd_clk(clk), .rd_addr({bank, plane2, y_odd, x_odd}), .rd_data(q_oo)
  );

  // The centre of the first pixel is half a step inside.
  assign x = in_sof ? pos_t'(step_x[15:1]) : px;
  assign y = in_sof ? pos_t'(step_y[15:1]) : py;

  assign rounded = sum + 27'd512;

  always_ff @(posedge clk) begin
    // 1: position
    if (in_valid) begin
      x1     <= x;
      y1     <= y;
      plane1 <= in_plane;
      px     <= in_eol ? pos_t'(step_x[15:1]) : x + pos_t'(step_x);
      py     <= in_eol ? y + pos_t'(step_y) : y;
    end

    // 2: the nodes left and right, above and below, as numbers in their memories
    x_even <= {1'b0, x1[19:17]} + 4'(x1[16]);
    x_odd  <= {1'b0, x1[19:17]};
    y_even <= y1[19:17] + 3'(y1[16]);
    y_odd  <= y1[19:17];
    plane2 <= plane1;
    xodd   <= {xodd[2], x1[16]};
    yodd   <= {yodd[2], y1[16]};
    fx     <= {fx[4:2], x1[15:8]};
    fy     <= {fy[3:2], y1[15:8]};

    // 3: the memories read; 4: sort
    case ({yodd[3], xodd[3]})
      2'b00:   {n_lt, n_rt, n_lb, n_rb} <= {q_ee, q_oe, q_eo, q_oo};
      2'b01:   {n_lt, n_rt, n_lb, n_rb} <= {q_oe, q_ee, q_oo, q_eo};
      2'b10:   {n_lt, n_rt, n_lb, n_rb} <= {q_eo, q_oo, q_ee, q_oe};
      default: {n_lt, n_rt, n_lb, n_rb} <= {q_oo, q_eo, q_oe, q_ee};
    endcase

    // 5: down, in 1/64 of a step; 6: across; 7: rounded
    left  <= down(n_lt, n_lb, fy[4]);
    right <= down(n_rt, n_rb, fy[4]);
    sum   <= mix(left, right, fx[5]);
    g     <= rounded[25:10];
  end

  assign cell_x = x1[19:16];
  assign cell_y = y1[19:16];
  assign gain   = g;
endmodule : mesh_gain
