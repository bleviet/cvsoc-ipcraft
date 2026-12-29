////////////////////////////////////////////////////////////////////////////////
// isp_bin: the SystemVerilog variant of ip/cam_frame_writer/rtl/isp_bin.vhd.
//
// Averages blocks of 1x1, 2x2 or 4x4 RGB pixels (`log2` = 0, 1, 2). Pixels are summed
// along the line first; the sums of the lines of a block accumulate in a RAM, one entry
// per output pixel.
//
// The width and height of the input must be multiples of the block size. `log2` must be
// stable during a frame. Latency: 2 clock cycles after the last pixel of a block.
////////////////////////////////////////////////////////////////////////////////

module isp_bin (
  input  logic        clk,
  input  logic [1:0]  log2,

  input  logic        in_valid,
  input  logic        in_sof,
  input  logic        in_eol,
  input  logic [11:0] in_r,
  input  logic [11:0] in_g,
  input  logic [11:0] in_b,

  output logic        out_valid,
  output logic        out_sof,
  output logic        out_eol,
  output logic [11:0] out_r,
  output logic [11:0] out_g,
  output logic [11:0] out_b
);
  logic [1:0] mask;
  logic [1:0] hx = '0, vy = '0;         // position in the block
  logic [10:0] ox = '0;                 // output column
  logic [13:0] hr = '0, hg = '0, hb = '0;

  // The pixel that is here
  logic [1:0] x, y;
  logic [10:0] cur_ox;
  logic [13:0] sr, sg, sb;

  // Stage A: the sum of one line of a block
  logic a_valid = 1'b0, a_sof = 1'b0, a_eol = 1'b0, a_first = 1'b0, a_last = 1'b0;
  logic [10:0] a_ox = '0;
  logic [15:0] a_r = '0, a_g = '0, a_b = '0;
  logic sof_seen = 1'b0;

  logic [47:0] ram_q;
  logic [15:0] v_r, v_g, v_b;

  function automatic logic [11:0] scale(logic [15:0] v, logic [1:0] l);
    case (l)
      2'b00:   return v[11:0];
      2'b01:   return 12'((v + 16'd2) >> 2);
      default: return 12'((v + 16'd8) >> 4);
    endcase
  endfunction

  assign mask = log2 == 2'd0 ? 2'b00 : log2 == 2'd1 ? 2'b01 : 2'b11;

  assign x      = in_sof ? 2'd0 : hx;
  assign y      = in_sof ? 2'd0 : vy;
  assign cur_ox = in_sof ? 11'd0 : ox;
  assign sr     = (x == 0 ? 14'd0 : hr) + 14'(in_r);
  assign sg     = (x == 0 ? 14'd0 : hg) + 14'(in_g);
  assign sb     = (x == 0 ? 14'd0 : hb) + 14'(in_b);

  // Stage B: add the lines of the block above (from the RAM)
  assign v_r = a_r + (a_first ? 16'd0 : ram_q[15:0]);
  assign v_g = a_g + (a_first ? 16'd0 : ram_q[31:16]);
  assign v_b = a_b + (a_first ? 16'd0 : ram_q[47:32]);

  isp_ram #(.WIDTH(48), .ADDR_WIDTH(11)) line_ram (
    .wr_clk(clk), .wr_en(a_valid && !a_last), .wr_addr(a_ox), .wr_data({v_b, v_g, v_r}),
    .rd_clk(clk), .rd_addr(ox), .rd_data(ram_q)
  );

  always_ff @(posedge clk) begin
    a_valid <= 1'b0;
    if (in_valid) begin
      hr <= sr;
      hg <= sg;
      hb <= sb;
      if (in_sof) sof_seen <= 1'b1;

      hx <= x + 2'd1;
      ox <= cur_ox;
      if (x == mask) begin              // last pixel of the block's line
        a_valid <= 1'b1;
        a_r     <= 16'(sr);
        a_g     <= 16'(sg);
        a_b     <= 16'(sb);
        a_ox    <= cur_ox;
        a_first <= y == 0;
        a_last  <= y == mask;
        a_sof   <= sof_seen || in_sof;
        a_eol   <= in_eol;
        if (y == mask) sof_seen <= 1'b0;
        hx <= '0;
        ox <= cur_ox + 11'd1;
      end

      vy <= y;
      if (in_eol) begin
        hx <= '0;
        ox <= '0;
        vy <= y == mask ? 2'd0 : y + 2'd1;
      end
    end

    out_valid <= a_valid && a_last;
    out_sof   <= a_valid && a_last && a_sof;
    out_eol   <= a_valid && a_last && a_eol;
    out_r     <= scale(v_r, log2);
    out_g     <= scale(v_g, log2);
    out_b     <= scale(v_b, log2);
  end
endmodule : isp_bin
