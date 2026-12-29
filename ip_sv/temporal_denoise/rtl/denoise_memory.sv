////////////////////////////////////////////////////////////////////////////////
// denoise_memory: the SystemVerilog variant of
// ip/temporal_denoise/rtl/denoise_memory.vhd.
//
// The memory side of temporal_denoise. For every frame (a toggle of `start`) it writes
// `words` words from the filter to the memory at `base` and, with `read_avg`, first reads
// the ones that are there. Both go through a FIFO between the two clocks, in bursts of 16
// words:
//
//   memory --> read FIFO --> filter --> write FIFO --> memory (the same place)
//
// A word is written only after the filter has used it, so reading is always ahead of
// writing. Reading and writing have a port each: with a single one the interconnect is
// too slow for the sensor. `done` toggles when the memory has acknowledged the last write.
//
// After a reset the block waits until both FIFOs are empty (`hold`), because words of an
// interrupted frame may be in them.
////////////////////////////////////////////////////////////////////////////////

module denoise_memory import denoise_pkg::*; #(
  parameter int G_FIFO_BITS = 10        // 2**n words per FIFO
) (
  input  logic        clk,
  input  logic        rst,
  input  logic [31:0] base,
  output logic        hold,

  output logic [31:0] avr_address,
  output logic [4:0]  avr_burstcount,
  output logic        avr_read,
  input  logic [63:0] avr_readdata,
  input  logic        avr_readdatavalid,
  input  logic        avr_waitrequest,
  output logic [31:0] avw_address,
  output logic [4:0]  avw_burstcount,
  output logic        avw_write,
  output logic [63:0] avw_writedata,
  output logic [7:0]  avw_byteenable,
  input  logic        avw_waitrequest,
  input  logic        avw_writeresponsevalid,
  input  logic [1:0]  avw_response,

  // Filter, pix_clk
  input  logic        pix_clk,
  input  logic        start,            // toggle
  input  logic [19:0] words,            // stable from the toggle on
  input  logic        read_avg,
  output logic        done,             // toggle
  output logic        error,            // stable from the toggle on
  output logic        rd_empty,
  output logic [63:0] rd_data,
  input  logic        rd_en,
  output logic        wr_full,
  input  logic [63:0] wr_data,
  input  logic        wr_en
);
  typedef logic [G_FIFO_BITS:0] fill_t;
  localparam fill_t ROOM = fill_t'(2**G_FIFO_BITS / BURST);  // bursts in the read FIFO
  localparam logic [7:0] PENDING = 8'(7 * BURST);  // words asked for, at most 8 bursts

  fill_t hold_count = '1;
  logic holding = 1'b1;

  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic [1:0] start_s = '0;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic [2:0] used_s = '0;
  logic start_seen = 1'b0, running = 1'b0, done_tgl = 1'b0, failed = 1'b0;

  logic rd = 1'b0, wr = 1'b0;
  logic [4:0] rd_burst = '0, wr_burst = '0, beats = '0;
  logic [31:0] rd_address = '0, wr_address = '0, rd_next = '0, wr_next = '0;
  logic [19:0] rd_left = '0, wr_left = '0;
  fill_t room = '0;
  logic [7:0] pending = '0;             // words
  logic [7:0] unanswered = '0;          // write bursts

  // The three counters after what came back in this cycle
  fill_t room_now;
  logic [7:0] pending_now, unanswered_now;
  logic frame_start, rd_start, wr_start;
  logic [4:0] rd_n, wr_n;               // words of the next bursts

  logic in_valid, out_en, out_empty;
  logic [63:0] out_data;
  fill_t out_count;

  // pix_clk: a toggle for every 16 words that the filter took
  logic [3:0] used_count = '0;
  logic used_tgl = 1'b0, start_p = 1'b0;

  function automatic logic [4:0] burst_of(logic [19:0] left);
    return left >= 20'(BURST) ? 5'(BURST) : left[4:0];
  endfunction

  assign hold  = holding;
  assign done  = done_tgl;
  assign error = failed;

  assign avr_address    = rd_address;
  assign avr_burstcount = rd_burst;
  assign avr_read       = rd;

  assign avw_address    = wr_address;
  assign avw_burstcount = wr_burst;
  assign avw_write      = wr;
  assign avw_writedata  = out_data;
  assign avw_byteenable = '1;

  // The room for these words was reserved with the request, so it is never full.
  assign in_valid = avr_readdatavalid && pending != 0;

  async_fifo #(.WIDTH(64), .ADDR_WIDTH(G_FIFO_BITS)) read_fifo (
    .wr_clk(clk), .wr_en(in_valid), .wr_data(avr_readdata), .wr_full(),
    .rd_clk(pix_clk), .rd_en, .rd_data, .rd_empty, .rd_count()
  );

  // A burst starts only when all its words are there, so `write` stays high.
  assign out_en = !out_empty && (holding || (wr && !avw_waitrequest));

  async_fifo #(.WIDTH(64), .ADDR_WIDTH(G_FIFO_BITS)) write_fifo (
    .wr_clk(pix_clk), .wr_en, .wr_data, .wr_full,
    .rd_clk(clk), .rd_en(out_en), .rd_data(out_data), .rd_empty(out_empty),
    .rd_count(out_count)
  );

  always_ff @(posedge pix_clk) begin
    start_p <= start;
    if (start_p != start) begin         // the last burst may be shorter
      used_count <= '0;
    end else if (rd_en) begin
      used_count <= used_count + 4'd1;
      if (used_count == 4'(BURST - 1)) used_tgl <= !used_tgl;
    end
  end

  assign room_now       = room + fill_t'(used_s[2] != used_s[1]);
  assign pending_now    = pending - 8'(in_valid);
  assign unanswered_now = unanswered - 8'(avw_writeresponsevalid && unanswered != 0);

  assign rd_n     = burst_of(rd_left);
  assign wr_n     = burst_of(wr_left);
  assign rd_start = !rd && rd_left != 0 && room_now != 0 && pending_now <= PENDING;
  assign wr_start = !wr && wr_left != 0 && out_count >= fill_t'(wr_n) && unanswered != '1;

  assign frame_start = !running && start_s[1] != start_seen;

  always_ff @(posedge clk) begin
    start_s <= {start_s[0], start};
    used_s  <= {used_s[1:0], used_tgl};

    if (avw_writeresponsevalid && unanswered != 0 && avw_response != 0) failed <= 1'b1;

    if (rd && !avr_waitrequest) rd <= 1'b0;
    if (rd_start) begin
      rd         <= 1'b1;
      rd_burst   <= rd_n;
      rd_address <= rd_next;
      rd_next    <= rd_next + 32'(8 * BURST);
      rd_left    <= rd_left - 20'(rd_n);
    end

    if (wr && !avw_waitrequest) begin
      beats <= beats - 5'd1;
      if (beats == 5'd1) wr <= 1'b0;
    end
    if (wr_start) begin
      wr         <= 1'b1;
      wr_burst   <= wr_n;
      beats      <= wr_n;
      wr_address <= wr_next;
      wr_next    <= wr_next + 32'(8 * BURST);
      wr_left    <= wr_left - 20'(wr_n);
    end

    room       <= room_now - fill_t'(rd_start);
    pending    <= pending_now + (rd_start ? 8'(rd_n) : 8'd0);
    unanswered <= unanswered_now + 8'(wr_start);

    if (running && !rd && !wr && rd_left == 0 && wr_left == 0 && pending == 0 &&
        unanswered == 0) begin
      running  <= 1'b0;
      done_tgl <= !done_tgl;
    end

    if (frame_start) begin
      start_seen <= start_s[1];
      running    <= 1'b1;
      failed     <= 1'b0;
      rd_next    <= {base[31:7], 7'd0};
      wr_next    <= {base[31:7], 7'd0};
      wr_left    <= words;
      rd_left    <= read_avg ? words : 20'd0;
      room       <= ROOM;
    end

    if (hold_count != 0)
      hold_count <= hold_count - fill_t'(1);
    else
      holding <= 1'b0;
    if (rst) begin
      holding    <= 1'b1;
      hold_count <= '1;
    end
    if (rst || holding) begin
      rd         <= 1'b0;
      wr         <= 1'b0;
      running    <= 1'b0;
      rd_left    <= '0;
      wr_left    <= '0;
      pending    <= '0;
      unanswered <= '0;
      start_seen <= start_s[1];
    end
  end
endmodule : denoise_memory
