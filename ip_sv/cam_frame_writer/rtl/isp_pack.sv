////////////////////////////////////////////////////////////////////////////////
// isp_pack: the SystemVerilog variant of ip/cam_frame_writer/rtl/isp_pack.vhd.
//
// Packs the image bytes into 64-bit words for async_fifo and adds the frame's trailer
// and statistics (word format: cam_pkg).
//
// A pixel brings one byte (in_bytes[7:0]) or, with `in_three`, three (R in [7:0], G in
// [15:8], B in [23:16]). A line whose bytes do not fill its last word is padded with
// zeros.
//
// A pixel word that finds the FIFO full is dropped, and the trailer says so. The
// trailer and the fill words wait for room instead. The trailer goes out once
// `frame_done` has come and there were no pixels for 64 cycles. `stats` must be ready
// by then.
////////////////////////////////////////////////////////////////////////////////

module isp_pack import cam_pkg::*; (
  input  logic        clk,

  input  logic        in_valid,
  input  logic        in_sof,
  input  logic        in_eol,
  input  logic        in_three,
  input  logic [23:0] in_bytes,

  input  logic        frame_done,
  input  logic [11:0] st_lines,
  input  logic [11:0] st_last_px,
  input  logic [15:0] st_line_period,
  input  logic        st_irregular,
  input  logic [95:0] st_bits,
  input  logic [1:0]  st_pixclk,
  input  stat_array_t stats,            // words 2..7

  output logic        wr_en,
  output logic [CAP_WORD_WIDTH-1:0] wr_data,
  input  logic        wr_full
);
  // Bytes waiting for a full word: at most 7, plus the 3 of a pixel
  logic [9:0][7:0] acc = '0, a;
  logic [3:0] n = '0, cnt;
  logic sof_pend = 1'b0, sp, flush = 1'b0, flush_next, emit;

  logic e_valid = 1'b0;
  logic [CAP_WORD_WIDTH-1:0] e_word = '0;

  logic o_valid = 1'b0, o_ctrl = 1'b0;
  logic [CAP_WORD_WIDTH-1:0] o_word = '0;

  logic overflow = 1'b0, ovf, waiting;
  logic done_pend = 1'b0, trailer_pend = 1'b0;
  logic [6:0] idle = '0;
  logic [4:0] fill_left = '0;
  logic [3:0] fill_idx = '0;
  logic [11:0] or_all, and_all;
  logic [63:0] fill;

  assign wr_en   = o_valid;
  assign wr_data = o_word;

  // ── Bytes to words ────────────────────────────────────────────────────────
  always_comb begin
    a          = acc;
    cnt        = n;
    sp         = sof_pend;
    emit       = 1'b0;
    flush_next = flush;
    if (in_valid) begin
      if (in_sof) begin
        a   = '0;
        cnt = '0;
        sp  = 1'b1;
      end
      for (int pos = 0; pos < 10; pos++) begin
        if (pos == int'(cnt)) a[pos] = in_bytes[7:0];
        if (in_three && pos == int'(cnt) + 1) a[pos] = in_bytes[15:8];
        if (in_three && pos == int'(cnt) + 2) a[pos] = in_bytes[23:16];
      end
      cnt = cnt + (in_three ? 4'd3 : 4'd1);
      if (cnt >= 4'd8) begin
        emit = 1'b1;
        cnt  = cnt - 4'd8;
      end
      flush_next = in_eol && cnt != 0;
    end else if (flush) begin
      emit       = 1'b1;
      cnt        = '0;
      flush_next = 1'b0;
    end
  end

  // ── What follows the pixels ───────────────────────────────────────────────
  assign or_all  = st_bits[11:0] | st_bits[35:24] | st_bits[59:48] | st_bits[83:72];
  assign and_all = st_bits[23:12] & st_bits[47:36] & st_bits[71:60] & st_bits[95:84];

  always_comb begin
    case (fill_idx)
      4'd0:    fill = {14'd0, st_pixclk, st_bits[47:0]};
      4'd1:    fill = {16'd0, st_bits[95:48]};
      4'd2, 4'd3, 4'd4, 4'd5, 4'd6, 4'd7: fill = stats[fill_idx[2:0]];
      default: fill = '0;
    endcase
  end

  // The trailer or a fill word finds no room. A pixel word is lost then.
  assign waiting = o_valid && o_ctrl && wr_full;
  assign ovf     = overflow || (o_valid && !o_ctrl && wr_full) || (waiting && e_valid);

  always_ff @(posedge clk) begin
    flush   <= flush_next;
    n       <= cnt;
    e_valid <= emit;
    if (emit) begin
      e_word   <= {sp ? TAG_SOF : TAG_PIXELS, 2'b00, a[7:0]};
      sof_pend <= 1'b0;
      acc      <= {64'd0, a[9:8]};      // up to 2 bytes remain
    end else begin
      sof_pend <= sp;
      acc      <= a;
    end

    // ── End of frame ──────────────────────────────────────────────────────
    if (frame_done) done_pend <= 1'b1;
    if (in_valid || e_valid || !done_pend) begin
      idle <= '0;
    end else if (idle == 7'd63) begin
      idle         <= '0;
      done_pend    <= 1'b0;
      trailer_pend <= 1'b1;
    end else begin
      idle <= idle + 7'd1;
    end

    // ── FIFO write register ───────────────────────────────────────────────
    overflow <= ovf;
    if (waiting) begin
      // hold the word
    end else if (e_valid) begin
      o_valid <= 1'b1;
      o_ctrl  <= 1'b0;
      o_word  <= e_word;
    end else if (trailer_pend) begin
      o_valid <= 1'b1;
      o_ctrl  <= 1'b1;
      o_word  <= {TAG_TRAILER, st_irregular, ovf, and_all, or_all,
                  st_line_period, st_last_px, st_lines};
      overflow     <= 1'b0;
      trailer_pend <= 1'b0;
      fill_left    <= 5'(FILL_WORDS);
      fill_idx     <= '0;
    end else if (fill_left != 0) begin
      o_valid   <= 1'b1;
      o_ctrl    <= 1'b1;
      o_word    <= {TAG_FILL, 2'b00, fill};
      fill_left <= fill_left - 5'd1;
      fill_idx  <= fill_idx + 4'd1;
    end else begin
      o_valid <= 1'b0;
    end
  end
endmodule : isp_pack
