////////////////////////////////////////////////////////////////////////////////
// denoise_noise: the SystemVerilog variant of
// ip/temporal_denoise/rtl/denoise_noise.vhd.
//
// Measures how much a pixel changes by noise alone. Noise depends on brightness, so
// there is one result for each of 16 levels. For every block two values are counted in
// histograms (bins of 2 steps of the 12-bit sensor value, per pixel):
//
//   time   the change since the average, without the average's own noise
//   space  the difference to the next pixel of the same color
//
// Motion raises the first and texture the second, but only in some blocks. So the noise
// is taken where 30 % of the blocks have less. That is a little below the mean of blocks
// that have only noise, which the factors correct. The smaller of the two counts, `space`
// with half as much again, as it is less exact.
//
// `finish` after the last block of a frame starts the evaluation, 4200 cycles. The
// histograms are cleared on the way. Blocks that come meanwhile do not count.
////////////////////////////////////////////////////////////////////////////////

module denoise_noise (
  input  logic       clk,

  input  logic       block_valid,       // at most every 4th cycle
  input  logic [3:0] block_level,
  input  logic [6:0] space_bin,
  input  logic       time_valid,        // there is an average
  input  logic [6:0] time_bin,
  input  logic       finish,

  input  logic [3:0] level,
  output logic [8:0] noise,             // of `level`, one cycle later
  output logic [8:0] typical            // of the most frequent level
);
  localparam logic [8:0] FLOOR = 9'd6;  // 0.4 of an 8-bit step

  logic [8:0] levels [16] = '{default: 9'd64};

  (* ramstyle = "no_rw_check" *) logic [19:0] space_ram [2048] = '{default: '0};
  (* ramstyle = "no_rw_check" *) logic [19:0] time_ram [2048] = '{default: '0};

  logic [10:0] address = '0, address_q = '0;
  logic [10:0] t_address = '0, t_address_q = '0;
  logic [19:0] space_q = '0, time_q = '0, space_d = '0, time_d = '0;
  logic space_we = 1'b0, time_we = 1'b0;

  // Count a block: read, add, write
  logic count_1 = 1'b0, count_2 = 1'b0, count_t1 = 1'b0, count_t2 = 1'b0;

  // Evaluation
  typedef enum logic [2:0] {
    ST_COUNT, ST_SUM, ST_TARGET, ST_FIND, ST_RESULT, ST_STORE
  } state_t;
  state_t state = ST_COUNT;
  logic [3:0] l = '0;
  logic [7:0] step = '0;                // bin that is read
  logic [6:0] step_bin;                 // bin whose data are here
  logic [19:0] s_sum = '0, t_sum = '0, s_next, t_next;
  logic [19:0] s_target = '0, t_target = '0;
  logic [6:0] s_bin = '0, t_bin = '0;
  logic s_found = 1'b0, t_found = 1'b0;
  logic [15:0] s_scaled, t_scaled;
  logic [8:0] s_value = '0, t_value = '0, smaller, result;
  logic t_usable = 1'b0;
  logic [19:0] l_total = '0, most = '0;
  logic known = 1'b0;                   // a lower level had blocks
  logic [8:0] below = '0;               // the noise of that level

  // 77 / 256, about 30 %
  function automatic logic [19:0] target(logic [19:0] total);
    logic [26:0] product;
    product = 27'(total) * 27'd77;
    return {1'b0, product[26:8]};
  endfunction

  always_ff @(posedge clk) noise <= levels[level];

  always_ff @(posedge clk) begin
    space_q <= space_ram[address];
    if (space_we) space_ram[address_q] <= space_d;
  end

  always_ff @(posedge clk) begin
    time_q <= time_ram[t_address];
    if (time_we) time_ram[t_address_q] <= time_d;
  end

  assign step_bin = 7'(step - 8'd2);
  assign s_next   = s_sum + space_q;
  assign t_next   = t_sum + time_q;

  // The middle of the bin, 2 k + 1 steps, over 0.9
  assign s_scaled = {8'd0, s_bin, 1'b1} * 16'd107;  // 1.5 / 0.9 * 64
  assign t_scaled = {8'd0, t_bin, 1'b1} * 16'd71;   // 1 / 0.9 * 64
  assign smaller  = t_usable && t_value < s_value ? t_value : s_value;
  assign result   = smaller < FLOOR ? FLOOR : smaller;

  always_ff @(posedge clk) begin
    space_we <= 1'b0;
    time_we  <= 1'b0;
    count_1  <= 1'b0;
    count_t1 <= 1'b0;
    count_2  <= count_1;
    count_t2 <= count_t1;

    case (state)
      ST_COUNT: begin
        if (block_valid) begin
          address   <= {block_level, space_bin};
          t_address <= {block_level, time_bin};
          count_1   <= 1'b1;
          count_t1  <= time_valid;
        end
        if (count_2) begin
          space_we    <= 1'b1;
          space_d     <= space_q + 20'd1;
          address_q   <= address;
          time_we     <= count_t2;
          time_d      <= time_q + 20'd1;
          t_address_q <= t_address;
        end
        if (finish) begin
          l     <= '0;
          step  <= '0;
          s_sum <= '0;
          t_sum <= '0;
          most  <= '0;
          known <= 1'b0;
          state <= ST_SUM;
        end
      end

      // How many blocks have this level. The data come 2 cycles after `step`.
      ST_SUM: begin
        address   <= {l, step[6:0]};
        t_address <= {l, step[6:0]};
        if (step >= 8'd2) begin
          s_sum <= s_next;
          t_sum <= t_next;
        end
        step <= step + 8'd1;
        if (step == 8'd129) state <= ST_TARGET;
      end

      ST_TARGET: begin
        s_target <= target(s_sum);
        t_target <= target(t_sum);
        l_total  <= s_sum;
        t_usable <= t_sum >= 20'd32;
        s_sum    <= '0;
        t_sum    <= '0;
        s_found  <= 1'b0;
        t_found  <= 1'b0;
        s_bin    <= '1;
        t_bin    <= '1;
        step     <= '0;
        state    <= ST_FIND;
      end

      // The bin that has 30 % of them below or in it. Clear what was read.
      ST_FIND: begin
        address   <= {l, step[6:0]};
        t_address <= {l, step[6:0]};
        if (step >= 8'd2) begin
          s_sum <= s_next;
          t_sum <= t_next;
          if (!s_found && s_next > s_target) begin
            s_found <= 1'b1;
            s_bin   <= step_bin;
          end
          if (!t_found && t_next > t_target) begin
            t_found <= 1'b1;
            t_bin   <= step_bin;
          end
          space_we    <= 1'b1;
          space_d     <= '0;
          address_q   <= {l, step_bin};
          time_we     <= 1'b1;
          time_d      <= '0;
          t_address_q <= {l, step_bin};
        end
        step <= step + 8'd1;
        if (step == 8'd129) state <= ST_RESULT;
      end

      ST_RESULT: begin
        s_value <= s_scaled[14:6];
        t_value <= t_scaled[14:6];
        state   <= ST_STORE;
      end

      ST_STORE: begin
        // A level with too few blocks takes the noise of the one below it, and those
        // below the first one that has enough take the noise of that.
        if (l_total >= 20'd32) begin
          known <= 1'b1;
          below <= result;
          for (int i = 0; i < 16; i++)
            if (4'(i) == l || (!known && 4'(i) < l)) levels[i] <= result;
          if (l_total > most) begin
            most    <= l_total;
            typical <= result;
          end
        end else if (known) begin
          levels[l] <= below;
        end
        s_sum <= '0;
        t_sum <= '0;
        step  <= '0;
        l     <= l + 4'd1;
        state <= l == 4'd15 ? ST_COUNT : ST_SUM;
      end

      default: state <= ST_COUNT;
    endcase
  end
endmodule : denoise_noise
