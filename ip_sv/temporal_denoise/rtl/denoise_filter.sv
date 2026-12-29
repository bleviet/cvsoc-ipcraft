////////////////////////////////////////////////////////////////////////////////
// denoise_filter: the SystemVerilog variant of
// ip/temporal_denoise/rtl/denoise_filter.vhd.
//
// The pixel side of temporal_denoise.
//
//   pixel ----+----------------------> line buffer (4 lines) --+--> blend --> pixel
//             |                          ^                     |      |
//   average --+-- change per block ------|--> decision --------+      +-----> average
//   (words from the memory)              |    (per block)                 (words to the
//                                        +-- average, 4 lines                   memory)
//
// For every block of 5 x 4 pixels the change since the average is summed up and compared
// with the noise. That decides how much the new frame counts:
//
//   still    1 part in n + 1, where n frames are in the average, until `strength`
//   moving   up to all of it, and n starts again
//
// The decision is known after the 4th line of a block, so the pixels leave 4 lines after
// they came. Every incoming pixel pushes one out, with the same timing. After the last
// line this block goes on by itself, one line in the time that a line of the sensor
// takes: what follows could not store them faster.
//
// A frame that does not have width x lines pixels leaves without its last lines, so
// cam_frame_writer sees that it is incomplete and drops it.
//
// Memory. denoise_memory reads and writes exactly `words` words for every frame that
// starts with `mem_start`. This block always takes and delivers that many: what is
// missing after an incomplete frame, or after a delay of the memory, it makes up at the
// end. A word that is not there in time makes the rest of the frame pass unchanged; it
// starts a new average.
//
// `enable` and `strength` are sampled at the start of a frame. While `hold` is high (a
// reset of the memory side) both FIFOs run empty and no frame uses the memory.
////////////////////////////////////////////////////////////////////////////////

module denoise_filter import denoise_pkg::*; #(
  parameter int G_MAX_WIDTH = 2592
) (
  input  logic        clk,

  input  logic        hold,             // asynchronous
  input  logic        enable,           // asynchronous
  input  logic [3:0]  strength,         // stands still
  input  logic        restart_tgl,      // asynchronous

  input  logic        raw_start,
  input  logic [11:0] raw_width,
  input  logic [11:0] raw_lines,
  input  logic        raw_valid,
  input  logic [11:0] raw_data,
  input  logic        raw_done,

  output logic        clean_valid,
  output logic [11:0] clean_data,
  output logic        clean_sof,
  output logic        clean_eol,
  output logic        clean_done,

  // Memory: a toggle starts a frame, another one comes back when it is stored
  output logic        mem_start,
  output logic [19:0] mem_words,
  output logic        mem_read,         // read the average, too
  input  logic        mem_done,         // asynchronous
  input  logic        mem_error,        // stable when mem_done toggles
  input  logic        rd_empty,
  input  logic [63:0] rd_data,
  output logic        rd_en,
  input  logic        wr_full,
  output logic [63:0] wr_data,
  output logic        wr_en,

  // Results of the last frame: stable from one toggle to the next
  output logic        st_toggle,
  output logic        st_averaged,
  output logic [19:0] st_motion,
  output logic [8:0]  st_noise,
  output logic        st_read_late,
  output logic        st_write_late
);
  // Cycles for the last block's decision, and at least between lines at the end of a
  // frame
  localparam logic [4:0] SETTLE_TIME = 5'd31;

  localparam spread_t   SPREAD   = spread_table();
  localparam unspread_t UNSPREAD = unspread_table();
  localparam shares_t   SHARES   = share_table();

  localparam logic [2:0] LAST_PX  = 3'(BLOCK - 1);
  localparam logic [1:0] LAST_ROW = 2'(ROWS - 1);
  localparam int SLOT_BITS = $clog2(ROWS * G_MAX_WIDTH);

  // ── Configuration and control ─────────────────────────────────────────────
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic enable_s1 = 1'b0;
  logic enable_s2 = 1'b0;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic [1:0] restart_s = '0;
  logic restart_seen = 1'b0;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic [1:0] done_s = '0;
  logic [1:0] hold_s = '0;

  logic [2:0] setup = '0;
  logic [11:0] width = '0, lines = '0;
  logic [9:0] per_line = '0;            // words
  logic [24:0] fifths;
  logic [19:0] words = '0;
  logic [3:0] limit = 4'd1;             // strength, 1 to 15

  typedef enum logic [2:0] {IDLE, PIXELS, SETTLE, FLUSH, GAP, FINISH} state_t;
  state_t state = IDLE;
  logic [4:0] timer = '0;
  logic [15:0] line_age = '0;           // clocks since a line began
  logic [15:0] line_time = '0;          // from one to the next
  logic complete = 1'b0;                // width x lines pixels came
  logic excess = 1'b0;                  // and more
  logic [11:0] x = '0, y = '0;          // of the next step
  logic st_tgl = 1'b0;
  logic [2:0] px = '0;                  // x mod 5
  logic [9:0] block_x = '0;             // x / 5
  logic [13:0] slot = '0;               // in the line buffer
  logic step, eol, all_out, has_avg;

  logic averaging = 1'b0;               // there is an average for this frame
  logic late = 1'b0;                    // ... but not in time

  // ── The memory ────────────────────────────────────────────────────────────
  typedef enum logic [1:0] {T_IDLE, T_FRAME, T_PAD, T_STORE} tail_t;
  tail_t tail = T_IDLE;
  logic begin_run = 1'b0;               // this frame uses the memory
  logic end_run = 1'b0;                 // its pixels are through
  logic forget = 1'b0, frame_good = 1'b0, good = 1'b0;
  logic [19:0] run_words = '0, pushed = '0, popped = '0;
  logic run_read = 1'b0;
  logic lost = 1'b0;                    // a word found the FIFO full
  logic skipped = 1'b0;                 // the frame before was not stored yet
  logic have_avg = 1'b0;                // a complete average is stored
  logic [11:0] avg_width = '0, avg_lines = '0;
  logic start_tgl = 1'b0, done_seen = 1'b0, store_error = 1'b0;
  logic pop, put;

  // ── Pipeline ──────────────────────────────────────────────────────────────
  // a: the step. b: line buffer read. c, d, e: blend. The sums of the blocks branch off
  // at b.
  logic a_step = 1'b0, a_in = 1'b0, a_out = 1'b0, a_sof = 1'b0, a_eol = 1'b0;
  logic a_fresh = 1'b0, a_last_line = 1'b0;
  logic [2:0] a_px = '0;
  logic [9:0] a_block = '0;
  logic [1:0] a_row = '0;
  logic a_bank_o = 1'b0, a_bank_i = 1'b0;  // of the decisions: out, in
  logic [13:0] a_slot = '0;
  logic [11:0] a_new = '0, a_avg = '0;
  logic [3:0] a_count = '0;

  logic b_in = 1'b0, b_out = 1'b0, b_sof = 1'b0, b_eol = 1'b0;
  logic [2:0] b_px = '0;
  logic [13:0] b_slot = '0;
  logic [11:0] b_new = '0, b_avg = '0;

  (* ramstyle = "no_rw_check" *)
  logic [23:0] line_ram [ROWS*G_MAX_WIDTH] = '{default: '0};
  logic [23:0] line_q = '0;             // average, pixel

  (* ramstyle = "no_rw_check" *)
  logic [12:0] decision_ram [2048] = '{default: '0};
  logic [12:0] decision_q = '0;         // frames, share

  logic c_out = 1'b0, c_sof = 1'b0, c_eol = 1'b0;
  logic [2:0] c_px = '0;
  logic [11:0] c_avg = '0;
  logic signed [12:0] c_diff = '0;
  logic [8:0] c_share = '0;
  logic [3:0] c_count = '0;
  logic d_out = 1'b0, d_sof = 1'b0, d_eol = 1'b0;
  logic [2:0] d_px = '0;
  logic [11:0] d_avg = '0;
  logic signed [22:0] d_prod = '0;
  logic [3:0] d_count = '0;
  logic [22:0] total;
  logic e_out = 1'b0, e_eol = 1'b0;
  logic [2:0] e_px = '0;
  logic [11:0] e_data = '0;
  logic [3:0] e_count = '0;
  logic [3:0][11:0] e_word = '0;        // pixels 0 to 3
  logic [4:0][11:0] word;
  logic [15:0] random = 16'hACE1;
  logic push = 1'b0;
  logic [63:0] push_data = '0;

  // ── Sums of a block ───────────────────────────────────────────────────────
  logic s_valid = 1'b0, s_end = 1'b0, s_new_block = 1'b0, s_partial = 1'b0;
  logic s_fresh = 1'b0, s_last_line = 1'b0, s_bank = 1'b0;
  logic [9:0] s_block = '0;
  logic [1:0] s_row = '0;
  logic [3:0] s_count = '0;
  logic [11:0] s_change = '0, s_beside = '0, s_level = '0;
  logic [11:0] new_1 = '0, new_2 = '0;  // pixels before

  // What is summed up: change, level, difference to the pixel beside
  typedef struct packed {
    logic fresh;
    logic [16:0] beside, level, change;
  } sums_t;
  sums_t line_sum = '0;                 // of this line
  sums_t above;                         // of the lines above
  sums_t k1 = '0;                       // of both
  logic l_end = 1'b0, l_partial = 1'b0, l_last_line = 1'b0, l_bank = 1'b0;
  logic [9:0] l_block = '0;
  logic [1:0] l_row = '0;
  logic [3:0] l_count = '0;

  (* ramstyle = "no_rw_check" *)
  logic [51:0] sum_ram [1024] = '{default: '0};
  sums_t sum_q = '0;

  // ── Decision: one block every 5 cycles goes through these stages ──────────
  typedef struct packed {
    logic valid, store, partial, fresh, short_block, bank;
    logic [9:0] at;                     // block in its row
    logic [3:0] frames;                 // in the average
    logic [1:0] row;
    logic [3:0] level;
  } flags_t;
  flags_t [8:1] f = '0;
  logic [1:0] twice;
  logic [16:0] level_sum;
  logic [22:0] level_scaled;
  logic [16:0] k2_change = '0, k3_change = '0, k4_change = '0, k5_change = '0;
  logic [16:0] k6_change = '0, k2_beside = '0, k3_beside = '0;
  logic [4:0] k2_index = '0;
  logic [6:0] k3_spread = '0;
  logic [10:0] k3_unspread = '0;
  logic [8:0] k3_noise;
  logic [15:0] k4_usual = '0;
  logic [27:0] k4_time = '0, k4_space = '0;
  logic [18:0] k5_usual = '0;           // x 5
  logic [7:0][24:0] k6_limits = '0;
  logic [7:0] k7_over = '0;
  logic [3:0] over_count;
  logic [3:0] k8_motion = '0, k8_frames = '0;
  logic k9_valid = 1'b0, k9_bank = 1'b0;
  logic [9:0] k9_at = '0;
  logic [8:0] k9_share = 9'd256;
  logic [3:0] k9_count = 4'd1;

  logic n_valid = 1'b0, n_time = 1'b0, n_finish = 1'b0;
  logic [3:0] n_level = '0;
  logic [6:0] n_space_bin = '0, n_time_bin = '0;
  logic [8:0] n_typical;
  logic [19:0] motion = '0;

  function automatic logic [11:0] distance(logic [11:0] a, logic [11:0] b);
    return a > b ? a - b : b - a;
  endfunction

  // ── Control: one step for each pixel, then for 4 more lines ───────────────
  assign step    = (state == PIXELS && raw_valid && !complete) || state == FLUSH;
  assign eol     = x == width - 12'd1;
  assign all_out = y == lines + 12'(ROWS);

  // The average of this pixel. A word stays at the head of the FIFO for all its pixels.
  assign has_avg = averaging && !late && !rd_empty;

  assign fifths = (25'(width) + 25'd4) * 25'd3277;       // (width + 4) / 5, x 2**14

  always_ff @(posedge clk) begin
    enable_s1  <= enable;
    enable_s2  <= enable_s1;
    restart_s  <= {restart_s[0], restart_tgl};
    hold_s     <= {hold_s[0], hold};
    setup      <= {setup[1:0], 1'b0};
    clean_done <= 1'b0;
    n_finish   <= 1'b0;
    begin_run  <= 1'b0;
    end_run    <= 1'b0;
    forget     <= 1'b0;

    case (state)
      PIXELS: begin
        if (raw_valid && complete) excess <= 1'b1;
        if (raw_done) begin
          timer <= '0;
          state <= SETTLE;
        end
      end

      SETTLE, GAP:
        if (timer != SETTLE_TIME)
          timer <= timer + 5'd1;
        else if (line_age >= line_time || !complete || all_out)
          state <= complete && !excess && !all_out ? FLUSH : FINISH;

      FLUSH:
        if (eol) begin
          timer <= '0;
          state <= GAP;
        end

      FINISH: begin
        clean_done    <= 1'b1;
        n_finish      <= 1'b1;
        end_run       <= 1'b1;
        frame_good    <= complete && !excess;
        st_tgl        <= !st_tgl;
        st_averaged   <= averaging && !late;
        st_motion     <= motion;
        st_noise      <= n_typical;
        st_read_late  <= late;
        st_write_late <= lost || skipped || store_error;
        state         <= IDLE;
      end

      default: ;                        // IDLE
    endcase

    // ── One step ────────────────────────────────────────────────────────────
    if (line_age != '1) line_age <= line_age + 16'd1;
    if (step && x == 0) begin
      line_age <= '0;
      if (state == PIXELS && y != 0) line_time <= line_age;
    end
    a_step <= step;
    a_in   <= step && state == PIXELS;
    if (step) begin
      x    <= x + 12'd1;
      slot <= slot + 14'd1;
      if (px == LAST_PX) begin
        px      <= '0;
        block_x <= block_x + 10'd1;
      end else begin
        px <= px + 3'd1;
      end
      if (eol) begin
        x       <= '0;
        px      <= '0;
        block_x <= '0;
        y       <= y + 12'd1;
        if (y[1:0] == LAST_ROW) slot <= '0;
        if (y == lines - 12'd1) complete <= 1'b1;
      end
      if (state == PIXELS && averaging && rd_empty) late <= 1'b1;
    end

    // Without an average the pixel takes its place.
    a_new   <= raw_data;
    a_avg   <= raw_data;
    a_count <= 4'd1;
    a_fresh <= !has_avg;
    if (has_avg) begin
      case (px)
        3'd0:    a_avg <= rd_data[11:0];
        3'd1:    a_avg <= rd_data[23:12];
        3'd2:    a_avg <= rd_data[35:24];
        3'd3:    a_avg <= rd_data[47:36];
        default: a_avg <= rd_data[59:48];
      endcase
      a_count <= rd_data[63:60];
    end
    a_px        <= px;
    a_block     <= block_x;
    a_row       <= y[1:0];
    a_slot      <= slot;
    a_bank_i    <= y[2];
    a_bank_o    <= !y[2];               // the row of blocks above
    a_out       <= y >= 12'(ROWS);
    a_sof       <= y == 12'(ROWS) && x == 0;
    a_eol       <= eol;
    a_last_line <= y == lines - 12'd1;

    // ── Frame start ─────────────────────────────────────────────────────────
    if (raw_start) begin
      state     <= PIXELS;
      width     <= raw_width;
      lines     <= raw_lines;
      limit     <= strength == 0 ? 4'd1 : strength;
      x         <= '0;
      y         <= '0;
      px        <= '0;
      block_x   <= '0;
      slot      <= '0;
      complete  <= 1'b0;
      excess    <= 1'b0;
      line_time <= '0;
      late      <= 1'b0;
      averaging <= 1'b0;
      skipped   <= 1'b0;
      setup     <= 3'b001;
    end
    if (setup[0]) per_line <= fifths[23:14];
    if (setup[1]) words <= 20'(per_line) * 20'(lines[10:0]);
    if (setup[2]) begin
      if (!enable_s2) begin
        forget       <= 1'b1;
        restart_seen <= restart_s[1];
      end else if (tail != T_IDLE || hold_s[1]) begin    // the frame before is not stored yet
        skipped <= 1'b1;
      end else begin
        begin_run    <= 1'b1;
        restart_seen <= restart_s[1];
        if (have_avg && avg_width == width && avg_lines == lines &&
            restart_s[1] == restart_seen)
          averaging <= 1'b1;
      end
    end
  end
  assign st_toggle = st_tgl;

  // ── The memory: as many words in and out as denoise_memory expects ────────
  always_ff @(posedge clk) begin
    done_s <= {done_s[0], mem_done};
    if (put) pushed <= pushed + 20'd1;
    if (pop) popped <= popped + 20'd1;
    if (push && tail == T_FRAME && wr_full) lost <= 1'b1;

    case (tail)
      T_IDLE:
        if (begin_run) begin
          tail      <= T_FRAME;
          run_words <= words;
          run_read  <= averaging;
          start_tgl <= !start_tgl;
          avg_width <= width;
          avg_lines <= lines;
          have_avg  <= 1'b0;
          pushed    <= '0;
          popped    <= '0;
          lost      <= 1'b0;
        end

      T_FRAME: begin
        good <= frame_good && !lost;
        if (end_run) begin
          tail <= T_PAD;
        end else if (raw_start) begin   // a frame without an end
          good <= 1'b0;
          tail <= T_PAD;
        end
      end

      T_PAD:
        if (pushed == run_words && (popped == run_words || !run_read)) tail <= T_STORE;

      T_STORE:
        if (done_s[1] != done_seen) begin
          done_seen   <= done_s[1];
          have_avg    <= good && !mem_error;
          store_error <= mem_error;
          tail        <= T_IDLE;
        end
    endcase

    if (forget) begin
      have_avg <= 1'b0;
      good     <= 1'b0;
    end
    if (hold_s[1]) begin
      tail      <= T_IDLE;
      have_avg  <= 1'b0;
      done_seen <= done_s[1];
    end
  end

  assign mem_start = start_tgl;
  assign mem_words = run_words;
  assign mem_read  = run_read;

  // Take a word with its last pixel; at the end take the ones that are left.
  assign pop = !rd_empty &&
               ((state == PIXELS && raw_valid && !complete && averaging && !late &&
                 (px == LAST_PX || eol)) ||
                (tail == T_PAD && run_read && popped != run_words) || hold_s[1]);
  assign rd_en = pop;

  assign put = !wr_full && !hold_s[1] &&
               ((tail == T_FRAME && push) || (tail == T_PAD && pushed != run_words));
  assign wr_en   = put;
  assign wr_data = push_data;

  // ── Line buffer, decisions, blend ─────────────────────────────────────────
  always_ff @(posedge clk) begin
    line_q <= line_ram[SLOT_BITS'(a_slot)];
    if (b_in) line_ram[SLOT_BITS'(b_slot)] <= {b_avg, b_new};
  end

  always_ff @(posedge clk) begin
    decision_q <= decision_ram[{a_bank_o, a_block}];
    if (k9_valid) decision_ram[{k9_bank, k9_at}] <= {k9_count, k9_share};
  end

  always_ff @(posedge clk) begin
    sum_q <= sum_ram[s_block];
    if (f[1].store) sum_ram[f[1].at] <= k1;
  end

  // average + share * difference. What is behind the point is not cut off or rounded,
  // but decides how often the result is one higher: a small difference would have no
  // effect otherwise.
  assign total = {3'd0, d_avg, 8'd0} + d_prod + 23'(random[7:0]);

  always_comb begin
    word = {12'd0, e_word};
    for (int i = 0; i < BLOCK; i++) if (e_px == 3'(i)) word[i] = e_data;
  end

  always_ff @(posedge clk) begin
    b_in    <= a_step && a_in;
    b_out   <= a_step && a_out;
    b_sof   <= a_sof;
    b_eol   <= a_eol;
    b_px    <= a_px;
    b_slot  <= a_slot;
    b_new   <= a_new;
    b_avg   <= a_avg;

    c_out   <= b_out;
    c_sof   <= b_sof;
    c_eol   <= b_eol;
    c_px    <= b_px;
    c_avg   <= line_q[23:12];
    c_diff  <= $signed({1'b0, line_q[11:0]}) - $signed({1'b0, line_q[23:12]});
    c_share <= decision_q[8:0];
    c_count <= decision_q[12:9];

    d_out   <= c_out;
    d_sof   <= c_sof;
    d_eol   <= c_eol;
    d_px    <= c_px;
    d_avg   <= c_avg;
    d_prod  <= 23'(c_diff) * $signed({14'd0, c_share});
    d_count <= c_count;

    if (d_out) random <= {random[14:0], random[15] ^ random[13] ^ random[12] ^ random[10]};
    e_out     <= d_out;
    e_eol     <= d_out && d_eol;
    e_px      <= d_px;
    e_data    <= total[19:8];
    e_count   <= d_count;
    clean_sof <= d_out && d_sof;

    // Words for the memory
    push <= 1'b0;
    if (e_out) begin
      e_word <= word[3:0];
      if (e_px == LAST_PX || e_eol) begin
        push      <= 1'b1;
        push_data <= {e_count, word};
        e_word    <= '0;
      end
    end
    if (raw_start) e_word <= '0;
  end
  assign clean_valid = e_out;
  assign clean_eol   = e_eol;
  assign clean_data  = e_data;

  // ── Sums over a block ─────────────────────────────────────────────────────
  assign above = l_row == 0 ? '0 : sum_q;  // read together with the last pixel

  always_ff @(posedge clk) begin
    // One pixel
    s_valid     <= a_step && a_in;
    s_new_block <= a_px == 0;
    s_end       <= a_px == LAST_PX || a_eol;
    s_partial   <= a_px != LAST_PX;
    s_block     <= a_block;
    s_row       <= a_row;
    s_bank      <= a_bank_i;
    s_last_line <= a_last_line;
    s_count     <= a_count;
    s_fresh     <= a_fresh;
    s_level     <= a_avg;
    s_change    <= distance(a_new, a_avg);
    s_beside    <= a_px >= 3'd2 ? distance(a_new, new_2) : 12'd0;
    if (a_step) begin
      new_1 <= a_new;
      new_2 <= new_1;
    end

    // The pixels of one line
    l_end       <= s_valid && s_end;
    l_partial   <= s_partial;
    l_block     <= s_block;
    l_row       <= s_row;
    l_bank      <= s_bank;
    l_last_line <= s_last_line;
    l_count     <= s_count;
    if (s_valid) begin
      if (s_new_block) begin
        line_sum <= {s_fresh, 17'(s_beside), 17'(s_level), 17'(s_change)};
      end else begin
        line_sum.change <= line_sum.change + 17'(s_change);
        line_sum.level  <= line_sum.level + 17'(s_level);
        line_sum.beside <= line_sum.beside + 17'(s_beside);
        line_sum.fresh  <= line_sum.fresh || s_fresh;
      end
    end

    // The lines of the block
    k1.change <= line_sum.change + above.change;
    k1.level  <= line_sum.level + above.level;
    k1.beside <= line_sum.beside + above.beside;
    k1.fresh  <= line_sum.fresh || above.fresh;
  end

  // ── Decision ──────────────────────────────────────────────────────────────
  denoise_noise noise_inst (
    .clk, .block_valid(n_valid), .block_level(n_level), .space_bin(n_space_bin),
    .time_valid(n_time), .time_bin(n_time_bin), .finish(n_finish),
    .level(f[2].level), .noise(k3_noise), .typical(n_typical)
  );

  // As if the block had all 4 lines
  assign twice        = f[1].row == 2'd0 ? 2'd2 : f[1].row == 2'd3 ? 2'd0 : 2'd1;
  assign level_sum    = k1.level << twice;
  assign level_scaled = 23'(level_sum) * 23'd51;

  always_comb begin
    over_count = '0;
    for (int i = 0; i < 8; i++) over_count = over_count + 4'(k7_over[i]);
  end

  always_ff @(posedge clk) begin
    f[8:3] <= f[7:2];

    // 1: together with k1
    f[1].store       <= l_end;
    f[1].valid       <= l_end && (l_row == LAST_ROW || l_last_line);
    f[1].short_block <= l_row != LAST_ROW;
    f[1].partial     <= l_partial;
    f[1].fresh       <= line_sum.fresh || above.fresh;
    f[1].bank        <= l_bank;
    f[1].at          <= l_block;
    f[1].frames      <= l_count;
    f[1].row         <= l_row;
    f[1].level       <= '0;

    // 2: brightness 0 to 15, sum / 20 / 256; the frames in the average, not more than
    // the limit
    f[2]       <= f[1];
    f[2].level <= level_scaled[22] ? 4'd15 : level_scaled[21:18];
    k2_change  <= k1.change << twice;
    k2_beside  <= k1.beside << twice;
    if (f[1].frames >= limit) begin
      f[2].frames <= limit;
      k2_index    <= {limit, 1'b0} - 5'd1;
    end else begin
      k2_index    <= {1'b0, f[1].frames};
    end

    // 3: tables, and the noise at this brightness (from noise_inst)
    k3_change   <= k2_change;
    k3_beside   <= k2_beside;
    k3_spread   <= SPREAD[k2_index];
    k3_unspread <= UNSPREAD[k2_index];

    // 4: the usual change of a pixel, and the bins for the noise measurement:
    // change / (40 * spread) and beside / (24 * sqrt(2)), x 2**16
    k4_change <= k3_change;
    k4_usual  <= 16'(k3_noise) * 16'(k3_spread);
    k4_time   <= 28'(k3_change) * 28'(k3_unspread);
    k4_space  <= 28'(k3_beside) * 28'd1931;

    // 5
    k5_change   <= k4_change;
    k5_usual    <= 19'(k4_usual) + {1'b0, k4_usual, 2'b00};
    n_valid     <= f[4].valid && !f[4].partial && !f[4].short_block;
    n_time      <= !f[4].fresh;
    n_level     <= f[4].level;
    n_time_bin  <= k4_time[27:23] != 0 ? '1 : k4_time[22:16];
    n_space_bin <= k4_space[27:23] != 0 ? '1 : k4_space[22:16];

    // 6, 7: change / 20 > noise * spread/64 * limit/16, for 8 limits
    k6_change <= k5_change;
    for (int i = 0; i < 8; i++) begin
      k6_limits[i] <= 25'(k5_usual) * 25'(MOTION[i]);
      k7_over[i]   <= {k6_change, 8'd0} > k6_limits[i];
    end

    // 8: motion 0 to 8, and the frames in the average with this one
    k8_motion <= over_count;
    k8_frames <= f[7].frames != limit ? f[7].frames + 4'd1 : limit;

    // 9: the part of the new frame. A block cut off by the right edge does as its
    // neighbor, which came just before.
    k9_valid <= f[8].valid;
    k9_bank  <= f[8].bank;
    k9_at    <= f[8].at;
    if (f[8].valid && !f[8].partial) begin
      if (f[8].fresh) begin
        k9_count <= 4'd1;
        k9_share <= 9'd256;
      end else begin
        {k9_count, k9_share} <= SHARES[{k8_frames, k8_motion}];
        if (k8_motion != 0) motion <= motion + 20'd1;
      end
    end
    if (raw_start) motion <= '0;
  end
endmodule : denoise_filter
