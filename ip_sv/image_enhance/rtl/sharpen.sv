////////////////////////////////////////////////////////////////////////////////
// sharpen: the SystemVerilog variant of ip/image_enhance/rtl/sharpen.vhd.
//
// Unsharp mask on the brightness of an RGB image.
//
//   Y    = (R + 2 G + B) / 4
//   blur = 5 x 5 mean of Y with the weights 1 4 6 4 1 in both directions
//   edge = Y - blur, less the noise: `offset` + blur * `slope` / 256
//   add    edge * `amount` / 16, at most blur * `limit` / 256, to R, G and B
//
// Noise grows with the brightness, so the threshold does too. The limit prevents bright
// and dark lines along strong edges. All channels get the same amount, so the colors of
// an edge do not change. amount = 0 leaves the image as it is.
//
// The image comes out 2 lines, 2 pixels and LATENCY cycles later. The pixels wait in a
// ring of 8192, so a line can have 4094 pixels at most.
////////////////////////////////////////////////////////////////////////////////

module sharpen import cam_pkg::*; (
  input  logic        clk,

  // stable during a frame
  input  logic [7:0]  amount,
  input  logic [7:0]  limit,
  input  logic [11:0] offset,
  input  logic [7:0]  slope,
  input  logic [11:0] width,
  input  logic [11:0] lines,

  input  logic        in_valid,
  input  logic        in_sof,
  input  logic [35:0] in_rgb,           // B, G, R

  output logic        out_valid,
  output logic        out_sof,
  output logic        out_eol,
  output logic [35:0] out_rgb,

  output logic [11:0] luma,             // of the input, one cycle later
  output logic        busy
);
  localparam int LATENCY = 10;          // from the window to the output

  logic valid1 = 1'b0, sof1 = 1'b0;
  logic [35:0] rgb1 = '0;
  logic [13:0] y_sum;
  logic [11:0] y1 = '0;

  logic w_valid, w_sof, w_eol;
  taps_t taps;

  // The pixels wait for their neighborhood
  logic [12:0] wr_ptr = '0, start = '0, rd_ptr = '0;
  logic [35:0] ring_q;
  logic [LATENCY-1:3][2:0][11:0] rgb = '0;
  logic [LATENCY:1] valid = '0, sof = '0, eol = '0;

  logic [4:0][14:0] h_outer = '0, h_inner = '0, h_centre = '0;  // 1
  logic [4:0][15:0] h = '0;                                     // 2
  logic [18:0] v_outer = '0, v_inner = '0, v_centre = '0;       // 3
  logic [19:0] total;
  logic [11:0] blur = '0;                                       // 4
  logic [4:1][11:0] y = '0;
  logic signed [12:0] diff = '0;                                // 5
  logic [19:0] noise_p = '0, limit_p = '0;
  logic [9:6] negative = '0;                                    // 6
  logic [12:0] size = '0, noise = '0;
  logic [11:0] limit6 = '0, limit7 = '0, limit8 = '0;
  logic [11:0] excess = '0;                                     // 7: the edge
  logic [19:0] scaled = '0;                                     // 8
  logic [11:0] add = '0;                                        // 9
  logic [2:0][11:0] result = '0;                                // 10

  isp_window #(.FLUSH_EVERY(2)) window_inst (
    .clk, .width, .height(lines),
    .in_valid(valid1), .in_sof(sof1), .in_data({1'b0, y1}),
    .out_valid(w_valid), .out_sof(w_sof), .out_eol(w_eol),
    .out_xodd(), .out_yodd(), .out_taps(taps), .busy
  );

  isp_ram #(.WIDTH(36), .ADDR_WIDTH(13)) ring (
    .wr_clk(clk), .wr_en(valid1), .wr_addr(wr_ptr), .wr_data(rgb1),
    .rd_clk(clk), .rd_addr(rd_ptr), .rd_data(ring_q)
  );

  assign y_sum = 14'(in_rgb[11:0]) + {1'b0, in_rgb[23:12], 1'b0} + 14'(in_rgb[35:24]);
  assign total = 20'(v_outer) + {v_inner[17:0], 2'b00} + 20'(v_centre) + 20'd128;

  // A color with `add`, limited to 0..4095
  function automatic logic [11:0] change(logic [11:0] color, logic [11:0] by, logic down);
    logic [12:0] up;
    up = {1'b0, color} + {1'b0, by};
    if (down) return color > by ? color - by : 12'd0;
    return up[12] ? 12'hFFF : up[11:0];
  endfunction

  always_ff @(posedge clk) begin
    valid1 <= in_valid;
    sof1   <= in_sof;
    rgb1   <= in_rgb;
    y1     <= y_sum[13:2];

    // The ring: the pixels come out in the order in which they went in.
    if (valid1) begin
      wr_ptr <= wr_ptr + 13'd1;
      if (sof1) start <= wr_ptr;
    end
    if (w_valid) rd_ptr <= w_sof ? start : rd_ptr + 13'd1;  // 1
    rgb   <= {rgb[LATENCY-2:3], ring_q};                    // 2 is the output of the memory

    valid <= {valid[LATENCY-1:1], w_valid};
    sof   <= {sof[LATENCY-1:1], w_sof};
    eol   <= {eol[LATENCY-1:1], w_eol};

    // 1, 2: the five rows; 3, 4: their sum
    for (int r = 0; r < 5; r++) begin
      h_outer[r]  <= 15'(taps[5*r][11:0]) + 15'(taps[5*r+4][11:0]);
      h_inner[r]  <= 15'(taps[5*r+1][11:0]) + 15'(taps[5*r+3][11:0]);
      h_centre[r] <= {1'b0, taps[5*r+2][11:0], 2'b00} + {2'b00, taps[5*r+2][11:0], 1'b0};
      h[r]        <= 16'(h_outer[r]) + {h_inner[r][13:0], 2'b00} + 16'(h_centre[r]);
    end
    v_outer  <= 19'(h[0]) + 19'(h[4]);
    v_inner  <= 19'(h[1]) + 19'(h[3]);
    v_centre <= {1'b0, h[2], 2'b00} + {2'b00, h[2], 1'b0};
    blur     <= total[19:8];
    y        <= {y[3:1], taps[12][11:0]};

    // 5, 6, 7: the edge, less the noise
    diff    <= $signed({1'b0, y[4]}) - $signed({1'b0, blur});
    noise_p <= 20'(blur) * 20'(slope);
    limit_p <= 20'(blur) * 20'(limit);

    negative <= {negative[8:6], diff[12]};
    size     <= diff[12] ? -diff : diff;
    noise    <= {1'b0, noise_p[19:8]} + {1'b0, offset};
    limit6   <= limit_p[19:8];

    excess   <= size > noise ? 12'(size - noise) : 12'd0;
    limit7   <= limit6;

    // 8, 9, 10: amplify, limit, add
    scaled <= 20'(excess) * 20'(amount);
    limit8 <= limit7;
    add    <= scaled[19:4] > 16'(limit8) ? limit8 : scaled[15:4];

    for (int c = 0; c < 3; c++) result[c] <= change(rgb[LATENCY-1][c], add, negative[9]);
  end

  assign luma      = y1;
  assign out_valid = valid[LATENCY];
  assign out_sof   = sof[LATENCY];
  assign out_eol   = eol[LATENCY];
  assign out_rgb   = result;
endmodule : sharpen
