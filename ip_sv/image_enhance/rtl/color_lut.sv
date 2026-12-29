////////////////////////////////////////////////////////////////////////////////
// color_lut: the SystemVerilog variant of ip/image_enhance/rtl/color_lut.vhd.
//
// A 3D table with 17 x 17 x 17 colors, for any change of the colors.
//
//   shaper   table 12 -> 12 bit, the same for R, G and B: spreads the dark values, where
//            the eye sees more steps
//   nodes    [11:8] of the three values name a cube of the table, [7:0] the place in it
//   result   interpolated between four corners of the cube (tetrahedral): along the axis
//            with the largest fraction first, then the second, then the third
//
// With this interpolation greys stay grey if the nodes on the diagonal are grey. It
// needs the colors of up to eight nodes at once. They are in eight memories, by the
// parity of the three node numbers.
//
// With enable = 0 the pixels pass with the same delay.
////////////////////////////////////////////////////////////////////////////////

module color_lut (
  input  logic        clk,
  input  logic        enable,           // stable during a frame

  input  logic        tab_clk,
  input  logic        shaper_we,
  input  logic [11:0] shaper_addr,
  input  logic [11:0] shaper_data,
  input  logic        node_we,
  input  logic [4:0]  node_r,
  input  logic [4:0]  node_g,
  input  logic [4:0]  node_b,
  input  logic [35:0] node_data,        // B, G, R

  input  logic        in_valid,
  input  logic        in_sof,
  input  logic        in_eol,
  input  logic [35:0] in_rgb,
  output logic        out_valid,
  output logic        out_sof,
  output logic        out_eol,
  output logic [35:0] out_rgb
);
  localparam int LATENCY = 10;

  typedef logic [2:0][11:0] rgb_t;      // B, G, R
  typedef logic [2:0][7:0] fracs_t;
  typedef logic [2:0] corner_t;         // 1: the upper node; B, G, R
  typedef logic signed [2:0][12:0] diffs_t;
  typedef logic signed [21:0] product_t;

  rgb_t shaped;                                                 // 1
  logic [2:0][3:0] even = '0, odd = '0;                         // 2: node number / 2, 0 to 8
  fracs_t frac2 = '0, frac3 = '0, frac4 = '0;
  corner_t parity2 = '0, parity3 = '0, parity4 = '0;
  logic [7:0][9:0] addr = '0;                                   // 3
  corner_t corner_a3 = '0, corner_b3 = '0, corner_a4 = '0, corner_b4 = '0;
  rgb_t [7:0] q;                                                // 4
  rgb_t p_0 = '0, p_a = '0, p_b = '0, p_1 = '0;                 // 5
  logic [7:0] f1 = '0, f2 = '0, f3 = '0, f1_6 = '0, f2_6 = '0, f3_6 = '0;
  diffs_t d1 = '0, d2 = '0, d3 = '0;                            // 6
  product_t m1 [3], m2 [3], m3 [3];                             // 7
  rgb_t p6 = '0, p7 = '0;
  product_t sum_a [3], sum_b [3], total [3];                    // 8
  rgb_t result = '0;                                            // 9
  rgb_t selected = '0;                                          // 10

  logic [LATENCY:1] valid = '0, sof = '0, eol = '0;
  rgb_t [LATENCY-1:1] passing = '0;

  logic r_g, g_b, r_b;                  // which fraction is larger

  // 9 x 9 x 9 places in each memory: 81 r + 9 g + b
  function automatic logic [9:0] place(logic [3:0] r, logic [3:0] g, logic [3:0] b);
    return {r, 6'd0} + {2'd0, r, 4'd0} + 10'(r) + {3'd0, g, 3'd0} + 10'(g) + 10'(b);
  endfunction

  // The fraction along one axis
  function automatic logic [7:0] along(fracs_t f, corner_t axis);
    case (axis)
      3'b001:  return f[0];
      3'b010:  return f[1];
      default: return f[2];
    endcase
  endfunction

  function automatic logic signed [12:0] minus(logic [11:0] a, logic [11:0] b);
    return $signed({1'b0, a}) - $signed({1'b0, b});
  endfunction

  function automatic product_t times(logic signed [12:0] d, logic [7:0] f);
    return 22'(d) * $signed({14'd0, f});
  endfunction

  genvar k, n;
  generate
    for (k = 0; k < 3; k++) begin : channels
      isp_ram #(.WIDTH(12), .ADDR_WIDTH(12)) shaper (
        .wr_clk(tab_clk), .wr_en(shaper_we), .wr_addr(shaper_addr), .wr_data(shaper_data),
        .rd_clk(clk), .rd_addr(in_rgb[12*k +: 12]), .rd_data(shaped[k])
      );
    end

    for (n = 0; n < 8; n++) begin : memories
      isp_ram #(.WIDTH(36), .ADDR_WIDTH(10)) nodes (
        .wr_clk(tab_clk), .wr_en(node_we && {node_b[0], node_g[0], node_r[0]} == 3'(n)),
        .wr_addr(place(node_r[4:1], node_g[4:1], node_b[4:1])), .wr_data(node_data),
        .rd_clk(clk), .rd_addr(addr[n]), .rd_data(q[n])
      );
    end
  endgenerate

  assign r_g = frac2[0] >= frac2[1];
  assign g_b = frac2[1] >= frac2[2];
  assign r_b = frac2[0] >= frac2[2];

  always_comb for (int c = 0; c < 3; c++) total[c] = sum_a[c] + sum_b[c];

  always_ff @(posedge clk) begin
    valid   <= {valid[LATENCY-1:1], in_valid};
    sof     <= {sof[LATENCY-1:1], in_sof};
    eol     <= {eol[LATENCY-1:1], in_eol};
    passing <= {passing[LATENCY-2:1], in_rgb};

    // 2: the cube. Of the two nodes of an axis one is even and one is odd.
    for (int c = 0; c < 3; c++) begin
      even[c]    <= {1'b0, shaped[c][11:9]} + 4'(shaped[c][8]);
      odd[c]     <= {1'b0, shaped[c][11:9]};
      parity2[c] <= shaped[c][8];
      frac2[c]   <= shaped[c][7:0];
    end

    // 3: the places in the memories, and the way through the cube
    for (int i = 0; i < 8; i++)
      addr[i] <= place(i[0] ? odd[0] : even[0], i[1] ? odd[1] : even[1],
                       i[2] ? odd[2] : even[2]);
    parity3 <= parity2;
    frac3   <= frac2;
    if (r_g && r_b) begin
      corner_a3 <= 3'b001;
      corner_b3 <= g_b ? 3'b011 : 3'b101;
    end else if (g_b && !r_g) begin
      corner_a3 <= 3'b010;
      corner_b3 <= r_b ? 3'b011 : 3'b110;
    end else begin
      corner_a3 <= 3'b100;
      corner_b3 <= r_g ? 3'b101 : 3'b110;
    end

    // 4: the memories read
    parity4   <= parity3;
    frac4     <= frac3;
    corner_a4 <= corner_a3;
    corner_b4 <= corner_b3;

    // 5: the four corners, and the fractions in their order. A corner of the cube is in
    // the memory `parity xor corner`.
    p_0 <= q[parity4];
    p_a <= q[parity4 ^ corner_a4];
    p_b <= q[parity4 ^ corner_b4];
    p_1 <= q[~parity4];
    f1  <= along(frac4, corner_a4);
    f2  <= along(frac4, corner_a4 ^ corner_b4);
    f3  <= along(frac4, ~corner_b4);

    // 6 to 9: 256 p_0 + (p_a - p_0) f1 + (p_b - p_a) f2 + (p_1 - p_b) f3
    f1_6 <= f1;
    f2_6 <= f2;
    f3_6 <= f3;
    p6   <= p_0;
    p7   <= p6;
    for (int c = 0; c < 3; c++) begin
      d1[c]     <= minus(p_a[c], p_0[c]);
      d2[c]     <= minus(p_b[c], p_a[c]);
      d3[c]     <= minus(p_1[c], p_b[c]);
      m1[c]     <= times(d1[c], f1_6);
      m2[c]     <= times(d2[c], f2_6);
      m3[c]     <= times(d3[c], f3_6);
      sum_a[c]  <= $signed({2'b00, p7[c], 8'h80}) + m1[c];
      sum_b[c]  <= m2[c] + m3[c];
      result[c] <= total[c][19:8];
    end

    selected <= enable ? result : passing[LATENCY-1];
  end

  assign out_valid = valid[LATENCY];
  assign out_sof   = sof[LATENCY];
  assign out_eol   = eol[LATENCY];
  assign out_rgb   = selected;
endmodule : color_lut
