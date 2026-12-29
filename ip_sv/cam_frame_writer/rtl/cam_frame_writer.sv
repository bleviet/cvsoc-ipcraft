////////////////////////////////////////////////////////////////////////////////
// cam_frame_writer: the SystemVerilog variant of
// ip/cam_frame_writer/rtl/cam_frame_writer.vhd.
//
// Writes frames, 8 bytes per 64-bit word, into a ring of frame buffers in the DDR3
// through an Avalon-MM burst master. camd polls FRAME_COUNT and STATUS and streams the
// last completed buffer.
//
// Frame sources, selected by PATTERN:
//   0       the D5M sensor: cam_pix (pix_clk domain) -> async_fifo -> here. A frame
//           starts at a TAG_SOF word and is published only if it has exactly WIDTH x
//           HEIGHT pixels; other frames count in BAD_FRAMES.
//   1, 2    the test-pattern generator (1 byte per pixel).
//
// Clocks: `clk` is the 50 MHz fabric clock. `sample_clk` and `pix_clk` (both 96 MHz) and
// `xclk_in` (24 MHz, sent to the sensor as XCLKIN) come from one PLL. The sensor's
// PIXCLK pin is not used as a clock, see d5m_sampler.
//
// A frame is reported only after the HPS has acknowledged every burst of it. A burst
// starts only when all its data is available, so `write` stays high for every beat.
//
// The registers are documented in ip/cam_frame_writer/docs/. Their numbers are word
// addresses here. The test pattern must match tpg_pixel() in
// 18_gige_camera/software/camd/source_sim.c and ip/cam_frame_writer/tb/tpg_model.py.
////////////////////////////////////////////////////////////////////////////////

module cam_frame_writer import cam_pkg::*; #(
  parameter int SENSOR_WIDTH = 2592
) (
  input  logic        clk,
  input  logic        reset_n,

  // ── Avalon-MM slave: control and status registers ───────────────────────
  input  logic [5:0]  avs_address,
  input  logic        avs_read,
  output logic [31:0] avs_readdata,
  input  logic        avs_write,
  input  logic [31:0] avs_writedata,

  // ── Avalon-MM master: writes the frames to the DDR3 ─────────────────────
  output logic [31:0] avm_address,
  output logic [4:0]  avm_burstcount,
  output logic        avm_write,
  output logic [63:0] avm_writedata,
  output logic [7:0]  avm_byteenable,
  input  logic        avm_waitrequest,
  input  logic        avm_writeresponsevalid,
  input  logic [1:0]  avm_response,

  // ── Pixel clocks, and the phase shift port of the PLL (clocked by clk) ──
  input  logic        pix_clk,
  input  logic        sample_clk,
  input  logic        xclk_in,          // 24 MHz for the sensor's XCLKIN
  output logic        pll_phase_en,
  output logic        pll_updn,
  output logic [4:0]  pll_cntsel,
  input  logic        pll_phase_done,
  input  logic        pll_locked,

  // ── Pins of the camera ──────────────────────────────────────────────────
  input  logic        d5m_pixclk,
  input  logic [11:0] d5m_d,
  input  logic        d5m_fval,
  input  logic        d5m_lval,
  input  logic        d5m_strobe,
  output logic        d5m_xclkin,
  output logic        d5m_reset_n,
  output logic        d5m_trigger,
  output logic        d5m_scl_oe,       // 1: pull SCLK low (open drain)
  output logic        d5m_sda_oe,       // 1: pull SDATA low (open drain)
  input  logic        d5m_scl_in,
  input  logic        d5m_sda_in,

  // ── The pixels to temporal_denoise, sensor_correction and image_enhance,
  //    and back (pix_clk) ──────────────────────────────────────────────────
  output logic        raw_start,
  output logic [11:0] raw_width,
  output logic [11:0] raw_lines,
  output logic        raw_valid,
  output logic [11:0] raw_data,
  output logic        raw_done,
  input  logic        clean_valid,
  input  logic [11:0] clean_data,
  input  logic        clean_sof,
  input  logic        clean_eol,
  input  logic        clean_done,
  output logic [11:0] linear_width,
  output logic [11:0] linear_lines,
  output logic        linear_valid,
  output logic        linear_sof,
  output logic        linear_sat,
  output logic [11:0] linear_data,
  output logic        linear_done,
  input  logic        flat_valid,
  input  logic        flat_sof,
  input  logic        flat_sat,
  input  logic        flat_xodd,
  input  logic        flat_yodd,
  input  logic [11:0] flat_data,
  input  logic        flat_done,
  output logic [11:0] rgb_width,
  output logic [11:0] rgb_lines,
  output logic        rgb_valid,
  output logic        rgb_sof,
  output logic        rgb_eol,
  output logic [11:0] rgb_r,
  output logic [11:0] rgb_g,
  output logic [11:0] rgb_b,
  output logic        rgb_done,
  input  logic        graded_valid,
  input  logic        graded_sof,
  input  logic        graded_eol,
  input  logic [11:0] graded_r,
  input  logic [11:0] graded_g,
  input  logic [11:0] graded_b,
  input  logic        graded_done,

  // ── The last completed frame, for hdmi_preview ──────────────────────────
  output logic [31:0] frame_addr,
  output logic [15:0] frame_width,
  output logic [15:0] frame_height,
  output logic [1:0]  frame_format,     // cam_pkg FMT_*
  output logic        frame_valid
);
  localparam logic [31:0] ID_VALUE = 32'h43564335;  // "CVC5"
  localparam int BURST_WORDS = 16;                  // 16 x 8 bytes = 128 bytes

  localparam logic [1:0] PAT_SENSOR   = 2'd0;
  localparam logic [1:0] PAT_RAMP     = 2'd1;
  localparam logic [1:0] PAT_COLORBAR = 2'd2;

  // ── Color bars: white, yellow, cyan, green, magenta, red, blue, black ─────
  // Bit k is bar k. A channel is 0 or 255.
  localparam logic [7:0] BAR_R = 8'b0011_0011;
  localparam logic [7:0] BAR_G = 8'b0000_1111;
  localparam logic [7:0] BAR_B = 8'b0101_0101;

  function automatic logic [7:0] bar_luma(logic [2:0] bar);
    return 8'((16'd77 * {8'd0, {8{BAR_R[bar]}}} + 16'd150 * {8'd0, {8{BAR_G[bar]}}} +
               16'd29 * {8'd0, {8{BAR_B[bar]}}}) >> 8);
  endfunction

  // floor(x * 8 / SENSOR_WIDTH), at most 7
  function automatic logic [2:0] bar_of(logic [15:0] x);
    logic [2:0] bar;
    bar = '0;
    for (int k = 1; k < 8; k++)
      if (int'(x) >= (k * SENSOR_WIDTH + 7) / 8) bar = 3'(k);
    return bar;
  endfunction

  typedef enum logic [2:0] {S_IDLE, S_START, S_BURST, S_WAIT_RESP, S_CHECK} state_t;
  state_t state = S_IDLE;

  // Control registers
  logic reg_enable = 1'b0;
  logic [15:0] reg_width = 16'(SENSOR_WIDTH), reg_height = '0;
  logic [15:0] reg_offset_x = '0, reg_offset_y = '0;
  logic [1:0] reg_pattern = PAT_RAMP;
  logic reg_mono = 1'b0;
  logic [31:0] reg_interval = '0, reg_buf_base = '0, reg_stride = '0;
  logic [4:0] reg_buf_count = 5'd1;
  logic [4:0] reg_sensor = '0;
  logic [1:0] reg_i2c = '0, reg_fmt = FMT_RAW, reg_bin = '0;
  logic [11:0] reg_black = '0;
  logic [2:0][11:0] reg_gain = {3{12'd256}};        // [0] R, [1] G, [2] B
  logic [2:0][11:0] reg_col_scale = '0;
  logic [8:0][12:0] reg_matrix = '0;
  logic reg_commit = 1'b0;
  logic [1:0] reg_div = '0;
  logic [55:0] reg_taps = TAPS_RESET;
  logic [3:0] reg_period = 4'd2;
  logic gam_we = 1'b0, col_we = 1'b0;
  logic [11:0] gam_addr = '0;
  logic [7:0] gam_data = '0;
  logic [12:0] col_addr = '0;                       // odd row, column
  logic [9:0] col_data = '0;

  // Phase stepping of the sampling clock
  logic [15:0] ph_left = '0, ph_pos = '0;
  logic ph_up = 1'b0, ph_en = 1'b0;
  logic [5:0] ph_timer = '0;
  logic locked_s1 = 1'b0, locked_s2 = 1'b0;

  // Sizes the sensor must send, and the words of an image line
  logic [1:0] bin_eff;
  logic [11:0] cap_width, cap_height;
  logic [12:0] row_words;

  // The last frame, and what STATUS shows
  logic [31:0] frame_count = '0, last_addr = '0, frame_cycles = '0;
  logic [15:0] last_width = '0, last_height = '0;
  logic [1:0] last_format = FMT_RAW;
  logic have_frame = 1'b0, resp_error = 1'b0;
  logic [3:0] last_buf = '0;
  logic enable_d = 1'b0, enable_rise;
  logic restart = 1'b0;                 // enable rose; reset the ring when idle

  // Configuration of a frame, sampled at its start
  logic [12:0] cfg_words_per_row = '0;
  logic [15:0] cfg_width = '0, cfg_height = '0, cfg_offset_x = '0, cfg_offset_y = '0;
  logic [1:0] cfg_pattern = '0, cfg_format = FMT_RAW;
  logic cfg_mono = 1'b0, cfg_sensor = 1'b0;
  logic [7:0] cfg_n = '0;

  // Position in the frame
  logic [3:0] buf_idx = '0;
  logic [31:0] buf_addr = '0, burst_addr = '0;
  logic [25:0] words_left = '0;
  logic first_word = 1'b0, frame_bad = 1'b0;
  logic [4:0] beats_left = '0, burst;
  logic [15:0] bursts_out = '0;         // issued - acknowledged
  logic [31:0] interval_cnt = '0, cycle_cnt = '0;
  logic start, issue, all_acked, publish;

  // Test-pattern generator: one registered word ahead of the writer
  logic gen_restart = 1'b0, gen_valid = 1'b0;
  logic [12:0] gen_col = '0;
  logic [15:0] gen_row = '0;
  logic [63:0] gen_data = '0, gen_word;

  // Sensor path
  logic cap_wr_en, cap_wr_full, fifo_rd_en, fifo_empty;
  logic [CAP_WORD_WIDTH-1:0] cap_wr_data, fifo_data;
  logic [11:0] fifo_count;
  logic [1:0] head_tag;
  logic head_pixels;                    // the first word may be written as frame data
  logic start_sensor;                   // IDLE: start a sensor frame at this SOF
  logic drain;                          // drop the first word
  logic beat;                           // a beat of a burst is accepted

  // Sensor statistics (from trailers)
  logic [31:0] cap_frames = '0, cap_overflows = '0;
  logic [31:0] frame_period = '0, period_cnt = '0, bad_frames = '0;
  logic [11:0] cap_lines = '0, cap_last_px = '0, cap_or = '0, cap_and = '0;
  logic [15:0] cap_line_period = '0;
  logic [1:0] cap_flags = '0;
  stat_array_t cap_stats = '0;
  logic [3:0] fill_idx = '0;

  // Pins
  logic scl_s1 = 1'b1, scl_s2 = 1'b1, sda_s1 = 1'b1, sda_s2 = 1'b1;
  logic strobe_s1 = 1'b1, strobe_s2 = 1'b1;

  assign avm_byteenable = '1;
  assign avm_address    = burst_addr;

  assign frame_addr   = last_addr;
  assign frame_width  = last_width;
  assign frame_height = last_height;
  assign frame_format = last_format;
  assign frame_valid  = have_frame;

  // ── D5M pins ──────────────────────────────────────────────────────────────
  assign d5m_reset_n = reg_sensor[0];
  assign d5m_trigger = reg_sensor[2];
  assign d5m_xclkin  = xclk_in & reg_sensor[1];
  assign d5m_scl_oe  = reg_i2c[0];
  assign d5m_sda_oe  = reg_i2c[1];

  always_ff @(posedge clk) begin
    scl_s1    <= d5m_scl_in;
    scl_s2    <= scl_s1;
    sda_s1    <= d5m_sda_in;
    sda_s2    <= sda_s1;
    strobe_s1 <= d5m_strobe;
    strobe_s2 <= strobe_s1;
  end

  // ── Pixel domain: capture and ISP, then the clock-domain crossing ─────────
  // The ISP bins only what it processes: raw Bayer frames pass unchanged.
  assign bin_eff    = reg_fmt != FMT_RAW ? reg_bin : 2'd0;
  assign cap_width  = reg_width[11:0] << bin_eff;
  assign cap_height = reg_height[11:0] << bin_eff;
  // 64-bit words per image line: RGB8 has three bytes per pixel.
  assign row_words  = reg_pattern == PAT_SENSOR && reg_fmt == FMT_RGB ?
                      reg_width[15:3] * 13'd3 : reg_width[15:3];

  cam_pix pix_inst (
    .clk(pix_clk), .sample_clk,
    .d(d5m_d), .fval(d5m_fval), .lval(d5m_lval), .pixclk(d5m_pixclk),
    .enable(reg_sensor[3]), .div(reg_div), .taps(reg_taps), .period(reg_period),
    .trim(reg_sensor[4]), .max_width(cap_width), .max_lines(cap_height),
    .fmt(reg_fmt), .bin(bin_eff), .black(reg_black),
    .gain_r(reg_gain[0]), .gain_g(reg_gain[1]), .gain_b(reg_gain[2]),
    .col_scale_r(reg_col_scale[0]), .col_scale_g(reg_col_scale[1]),
    .col_scale_b(reg_col_scale[2]), .matrix(reg_matrix), .commit(reg_commit),
    .tab_clk(clk), .gam_we, .gam_addr, .gam_data, .col_we, .col_addr, .col_data,
    .raw_start, .raw_width, .raw_lines, .raw_valid, .raw_data, .raw_done,
    .clean_valid, .clean_data, .clean_sof, .clean_eol, .clean_done,
    .linear_width, .linear_lines, .linear_valid, .linear_sof, .linear_sat,
    .linear_data, .linear_done,
    .flat_valid, .flat_sof, .flat_sat, .flat_xodd, .flat_yodd, .flat_data, .flat_done,
    .rgb_width, .rgb_lines, .rgb_valid, .rgb_sof, .rgb_eol, .rgb_r, .rgb_g, .rgb_b,
    .rgb_done,
    .graded_valid, .graded_sof, .graded_eol, .graded_r, .graded_g, .graded_b,
    .graded_done,
    .wr_en(cap_wr_en), .wr_data(cap_wr_data), .wr_full(cap_wr_full)
  );

  async_fifo #(.WIDTH(CAP_WORD_WIDTH), .ADDR_WIDTH(11)) fifo_inst (
    .wr_clk(pix_clk), .wr_en(cap_wr_en), .wr_data(cap_wr_data), .wr_full(cap_wr_full),
    .rd_clk(clk), .rd_en(fifo_rd_en), .rd_data(fifo_data), .rd_empty(fifo_empty),
    .rd_count(fifo_count)
  );

  assign head_tag = fifo_data[CAP_WORD_WIDTH-1 -: 2];

  // Pixel words belong to the frame; a SOF only as its first word. Anything else at the
  // head during a frame means the sensor frame was too short.
  assign head_pixels = !fifo_empty &&
                       (head_tag == TAG_PIXELS || (head_tag == TAG_SOF && first_word));

  assign enable_rise = reg_enable && !enable_d;

  // What every frame needs to start
  assign start = state == S_IDLE && !restart && !enable_rise && reg_enable &&
                 interval_cnt >= reg_interval && reg_height != 0 && reg_width != 0;
  assign start_sensor = start && reg_pattern == PAT_SENSOR &&
                        !fifo_empty && head_tag == TAG_SOF;

  assign beat = state == S_BURST && beats_left != 0 && !avm_waitrequest;

  // The FIFO is drained whenever no sensor frame is being written: while idle (except
  // the SOF a frame starts at) and during test-pattern frames. Trailers are always
  // consumed here, never as frame data.
  assign drain = !fifo_empty && (state == S_IDLE ? !start_sensor : !cfg_sensor);

  assign fifo_rd_en = drain || (beat && cfg_sensor && head_pixels);

  // A frame that is too short: pad the burst with zeros.
  assign avm_writedata = !cfg_sensor ? gen_data : head_pixels ? fifo_data[63:0] : 64'd0;

  // ── Test-pattern generator: 8 pixels at (gen_col, gen_row) ────────────────
  always_comb begin
    logic [15:0] x, y;
    logic [2:0] bar;
    y = cfg_offset_y + gen_row;
    for (int k = 0; k < 8; k++) begin
      x   = cfg_offset_x + {gen_col, 3'(k)};
      bar = bar_of(x);
      gen_word[8*k +: 8] = '0;
      if (cfg_pattern == PAT_RAMP) begin
        gen_word[8*k +: 8] = x[7:0] + cfg_n;
      end else if (cfg_pattern == PAT_COLORBAR) begin
        if (cfg_mono)
          gen_word[8*k +: 8] = bar_luma(bar);
        else
          case ({y[0], x[0]})           // G R / B G
            2'b01:   gen_word[8*k +: 8] = {8{BAR_R[bar]}};
            2'b10:   gen_word[8*k +: 8] = {8{BAR_B[bar]}};
            default: gen_word[8*k +: 8] = {8{BAR_G[bar]}};
          endcase
      end
    end
  end

  // The generator keeps one word ready; a beat consumes it and the next one is
  // registered in the same cycle, so bursts never wait for data.
  always_ff @(posedge clk) begin
    if (gen_restart) begin
      gen_col   <= '0;
      gen_row   <= '0;
      gen_valid <= 1'b0;
    end else if (!gen_valid || (beat && !cfg_sensor)) begin
      gen_data  <= gen_word;
      gen_valid <= 1'b1;
      if (gen_col == cfg_words_per_row - 13'd1) begin
        gen_col <= '0;
        gen_row <= gen_row + 16'd1;
      end else begin
        gen_col <= gen_col + 13'd1;
      end
    end
  end

  // ── Slave read logic ──────────────────────────────────────────────────────
  always_comb begin
    avs_readdata = '0;
    case (avs_address)
      6'd0:  avs_readdata = ID_VALUE;
      6'd1:  avs_readdata[0] = reg_enable;
      6'd2: begin
        avs_readdata[0]    = state != S_IDLE;
        avs_readdata[1]    = resp_error;
        avs_readdata[11:8] = last_buf;
      end
      6'd3:  avs_readdata = frame_count;
      6'd4:  avs_readdata[15:0] = reg_width;
      6'd5:  avs_readdata[15:0] = reg_height;
      6'd6:  avs_readdata[15:0] = reg_offset_x;
      6'd7:  avs_readdata[15:0] = reg_offset_y;
      6'd8:  avs_readdata[1:0] = reg_pattern;
      6'd9:  avs_readdata[0] = reg_mono;
      6'd10: avs_readdata = reg_interval;
      6'd11: avs_readdata = reg_buf_base;
      6'd12: avs_readdata = reg_stride;
      6'd13: avs_readdata[4:0] = reg_buf_count;
      6'd14: avs_readdata = 32'(SENSOR_WIDTH);
      6'd15: avs_readdata = frame_cycles;
      6'd16: avs_readdata[4:0] = reg_sensor;
      6'd17: begin
        avs_readdata[1:0] = reg_i2c;
        avs_readdata[8]   = scl_s2;
        avs_readdata[9]   = sda_s2;
        avs_readdata[10]  = strobe_s2;
      end
      6'd18: avs_readdata = cap_frames;
      6'd19: avs_readdata = {4'd0, cap_last_px, 4'd0, cap_lines};
      6'd20: avs_readdata[15:0] = cap_line_period;
      6'd21: avs_readdata = {4'd0, cap_and, 4'd0, cap_or};
      6'd22: avs_readdata[1:0] = cap_flags;
      6'd23: avs_readdata = cap_overflows;
      6'd24: avs_readdata = frame_period;
      6'd25: avs_readdata = bad_frames;
      6'd26: begin
        avs_readdata[1:0] = reg_fmt;
        avs_readdata[5:4] = reg_bin;
      end
      6'd27: avs_readdata[11:0] = reg_black;
      6'd42: avs_readdata = {ph_left != 0, locked_s2, 14'd0, ph_pos};
      6'd43: begin
        avs_readdata[1:0] = reg_div;
        avs_readdata[7:4] = reg_period;
      end
      6'd44: avs_readdata = {4'd0, cap_stats[0][23:12], 4'd0, cap_stats[0][11:0]};
      6'd45: avs_readdata = {4'd0, cap_stats[0][47:36], 4'd0, cap_stats[0][35:24]};
      6'd46: avs_readdata = {4'd0, cap_stats[1][23:12], 4'd0, cap_stats[1][11:0]};
      6'd47: avs_readdata = {4'd0, cap_stats[1][47:36], 4'd0, cap_stats[1][35:24]};
      6'd60: avs_readdata[1:0] = cap_stats[0][49:48];
      6'd61: avs_readdata = reg_taps[31:0];
      6'd62: avs_readdata[23:0] = reg_taps[55:32];
      default: begin
        for (int i = 0; i < 3; i++)
          if (avs_address == 6'(28 + i))
            avs_readdata = {4'd0, reg_col_scale[i], 4'd0, reg_gain[i]};
        for (int k = 0; k < 9; k++)
          if (avs_address == 6'(31 + k))
            avs_readdata = {{19{reg_matrix[k][12]}}, reg_matrix[k]};
        for (int n = 0; n < 6; n++) begin
          if (avs_address == 6'(48 + 2 * n)) avs_readdata = cap_stats[2+n][31:0];
          if (avs_address == 6'(49 + 2 * n)) avs_readdata = cap_stats[2+n][63:32];
        end
      end
    endcase
  end

  // ── Slave write logic ─────────────────────────────────────────────────────
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      reg_enable    <= 1'b0;
      reg_width     <= 16'(SENSOR_WIDTH);
      reg_height    <= '0;
      reg_offset_x  <= '0;
      reg_offset_y  <= '0;
      reg_pattern   <= PAT_RAMP;
      reg_mono      <= 1'b0;
      reg_interval  <= '0;
      reg_buf_base  <= '0;
      reg_stride    <= '0;
      reg_buf_count <= 5'd1;
      reg_sensor    <= '0;
      reg_i2c       <= '0;
      reg_fmt       <= FMT_RAW;
      reg_bin       <= '0;
      reg_black     <= '0;
      reg_gain      <= {3{12'd256}};
      reg_col_scale <= '0;
      reg_matrix    <= '0;
      reg_commit    <= 1'b0;
      reg_div       <= '0;
      reg_taps      <= TAPS_RESET;
      reg_period    <= 4'd2;
      gam_we        <= 1'b0;
      col_we        <= 1'b0;
      ph_left       <= '0;
      ph_pos        <= '0;
      ph_en         <= 1'b0;
    end else begin
      gam_we    <= 1'b0;
      col_we    <= 1'b0;
      locked_s1 <= pll_locked;
      locked_s2 <= locked_s1;

      // One phase step: phase_en high for 2 cycles of the PLL's scanclk (this clock),
      // then 62 cycles for the PLL to finish (it reports phase_done long before). Not
      // longer than 2: a phase_en that is still high when the PLL has finished a step
      // starts another one, and the clock moves further than PHASE says.
      if (ph_left != 0) begin
        ph_timer <= ph_timer + 6'd1;
        case (ph_timer)
          6'd0: ph_en <= 1'b1;
          6'd2: ph_en <= 1'b0;
          6'd63: begin
            ph_left <= ph_left - 16'd1;
            ph_pos  <= ph_up ? ph_pos + 16'd1 : ph_pos - 16'd1;
          end
          default: ;
        endcase
      end else begin
        ph_timer <= '0;
        ph_en    <= 1'b0;
      end

      if (avs_write) begin
        case (avs_address)
          6'd1:  reg_enable   <= avs_writedata[0];
          6'd4:  reg_width    <= {avs_writedata[15:3], 3'd0};
          6'd5:  reg_height   <= avs_writedata[15:0];
          6'd6:  reg_offset_x <= {avs_writedata[15:3], 3'd0};
          6'd7:  reg_offset_y <= avs_writedata[15:0];
          6'd8:  reg_pattern  <= avs_writedata[1:0];
          6'd9:  reg_mono     <= avs_writedata[0];
          6'd10: reg_interval <= avs_writedata;
          6'd11: reg_buf_base <= {avs_writedata[31:7], 7'd0};
          6'd12: reg_stride   <= {avs_writedata[31:7], 7'd0};
          6'd13:                        // 1..16
            if (avs_writedata[4:0] == 0)
              reg_buf_count <= 5'd1;
            else if (avs_writedata[4:0] > 5'd16)
              reg_buf_count <= 5'd16;
            else
              reg_buf_count <= avs_writedata[4:0];
          6'd16: reg_sensor <= avs_writedata[4:0];
          6'd17: reg_i2c    <= avs_writedata[1:0];
          6'd26: begin
            reg_fmt <= avs_writedata[1:0];
            reg_bin <= avs_writedata[5:4];
          end
          6'd27: reg_black  <= avs_writedata[11:0];
          6'd40: reg_commit <= !reg_commit;
          6'd41: begin
            gam_we   <= 1'b1;
            gam_addr <= avs_writedata[27:16];
            gam_data <= avs_writedata[7:0];
          end
          6'd42:
            if (ph_left == 0) begin
              ph_left <= avs_writedata[15:0];
              ph_up   <= avs_writedata[16];
            end
          6'd43: begin
            reg_div    <= avs_writedata[1:0];
            reg_period <= avs_writedata[7:4];
          end
          6'd61: reg_taps[31:0]  <= avs_writedata;
          6'd62: reg_taps[55:32] <= avs_writedata[23:0];
          6'd63: begin
            col_we   <= 1'b1;
            col_addr <= avs_writedata[28:16];
            col_data <= avs_writedata[9:0];
          end
          default: begin
            for (int i = 0; i < 3; i++)
              if (avs_address == 6'(28 + i)) begin
                reg_gain[i]      <= avs_writedata[11:0];
                reg_col_scale[i] <= avs_writedata[27:16];
              end
            for (int k = 0; k < 9; k++)
              if (avs_address == 6'(31 + k)) reg_matrix[k] <= avs_writedata[12:0];
          end
        endcase
      end
    end
  end

  assign pll_phase_en = ph_en;
  assign pll_updn     = ph_up;
  assign pll_cntsel   = 5'd0;           // the PLL's counter C0: sample_clk

  // ── Sensor statistics: one trailer per captured frame ─────────────────────
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      cap_frames      <= '0;
      cap_lines       <= '0;
      cap_last_px     <= '0;
      cap_line_period <= '0;
      cap_or          <= '0;
      cap_and         <= '0;
      cap_flags       <= '0;
      cap_overflows   <= '0;
      frame_period    <= '0;
      period_cnt      <= '0;
    end else begin
      if (period_cnt != '1) period_cnt <= period_cnt + 32'd1;
      // The fill words behind the trailer bring the statistics; the frame counts once
      // they are all here, so a reader that sees CAP_FRAMES change finds every
      // register of that frame.
      if (drain && head_tag == TAG_FILL) begin
        if (int'(fill_idx) < STAT_WORDS) cap_stats[fill_idx[2:0]] <= fifo_data[63:0];
        if (int'(fill_idx) == STAT_WORDS - 1) cap_frames <= cap_frames + 32'd1;
        if (fill_idx != '1) fill_idx <= fill_idx + 4'd1;
      end
      if (drain && head_tag == TAG_TRAILER) begin
        fill_idx <= '0;
        {cap_and, cap_or, cap_line_period, cap_last_px, cap_lines} <= fifo_data[63:0];
        cap_flags <= {fifo_data[FLAG_IRREGULAR], fifo_data[FLAG_OVERFLOW]};
        if (fifo_data[FLAG_OVERFLOW]) cap_overflows <= cap_overflows + 32'd1;
        frame_period <= period_cnt;
        period_cnt   <= '0;
      end
    end
  end

  // ── Master FSM ────────────────────────────────────────────────────────────
  // The next burst: up to 16 beats, started only once all its data is available
  // (sensor: in the FIFO; test pattern: always one cycle away).
  assign burst = words_left >= 26'(BURST_WORDS) ? 5'(BURST_WORDS) : words_left[4:0];
  assign issue = state == S_BURST && beats_left == 0 && words_left != 0 && !frame_bad &&
                 (cfg_sensor ? reg_enable && fifo_count >= 12'(burst) : gen_valid);

  // The frame is in the DDR3: report it and move to the next buffer. A sensor frame must
  // end exactly here, with a trailer.
  assign all_acked = bursts_out == 0 || (bursts_out == 16'd1 && avm_writeresponsevalid);
  assign publish   = (state == S_WAIT_RESP && all_acked && !cfg_sensor) ||
                     (state == S_CHECK && !fifo_empty && head_tag == TAG_TRAILER);

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      state          <= S_IDLE;
      enable_d       <= 1'b0;
      restart        <= 1'b0;
      frame_count    <= '0;
      last_buf       <= '0;
      have_frame     <= 1'b0;
      resp_error     <= 1'b0;
      frame_cycles   <= '0;
      buf_idx        <= '0;
      buf_addr       <= '0;
      burst_addr     <= '0;
      words_left     <= '0;
      first_word     <= 1'b0;
      frame_bad      <= 1'b0;
      beats_left     <= '0;
      bursts_out     <= '0;
      interval_cnt   <= '0;
      cycle_cnt      <= '0;
      cfg_sensor     <= 1'b0;
      gen_restart    <= 1'b0;
      bad_frames     <= '0;
      avm_write      <= 1'b0;
      avm_burstcount <= '0;
    end else begin
      enable_d <= reg_enable;
      if (enable_rise) restart <= 1'b1;
      if (interval_cnt != '1) interval_cnt <= interval_cnt + 32'd1;
      cycle_cnt   <= cycle_cnt + 32'd1;
      gen_restart <= 1'b0;

      // Write responses can arrive in any state: one per burst.
      if (avm_writeresponsevalid && avm_response != 0) resp_error <= 1'b1;

      case (state)
        // ── IDLE: wait for enable, the frame interval and (sensor) a SOF ────
        S_IDLE:
          if (restart || enable_rise) begin
            // Enable rose (now, or while a frame was in flight): restart the ring and
            // the frame count before the next frame starts.
            restart      <= 1'b0;
            frame_count  <= '0;
            buf_idx      <= '0;
            buf_addr     <= reg_buf_base;
            resp_error   <= 1'b0;
            interval_cnt <= '1;
          end else if (start_sensor || (start && reg_pattern != PAT_SENSOR)) begin
            cfg_words_per_row <= row_words;
            cfg_width         <= reg_width;
            cfg_format        <= start_sensor ? reg_fmt : reg_mono ? FMT_MONO : FMT_RAW;
            cfg_height        <= reg_height;
            cfg_offset_x      <= reg_offset_x;
            cfg_offset_y      <= reg_offset_y;
            cfg_pattern       <= reg_pattern;
            cfg_mono          <= reg_mono;
            cfg_n             <= frame_count[7:0];
            cfg_sensor        <= start_sensor;
            gen_restart       <= 1'b1;
            interval_cnt      <= '0;
            cycle_cnt         <= '0;
            state             <= S_START;
          end

        // ── START: size the frame (one multiply) and point at the buffer ────
        S_START: begin
          words_left <= 26'(cfg_words_per_row) * 26'(cfg_height);
          burst_addr <= buf_addr;
          beats_left <= '0;
          first_word <= 1'b1;
          frame_bad  <= 1'b0;
          state      <= S_BURST;
        end

        // ── BURST: issue 16-beat bursts until the frame is written ──────────
        S_BURST: begin
          if (beats_left == 0) begin
            // Address and burstcount hold for all the beats of a burst.
            if (words_left == 0 || frame_bad) begin
              avm_write <= 1'b0;
              state     <= S_WAIT_RESP;
            end else if (!reg_enable && cfg_sensor) begin
              frame_bad <= 1'b1;        // stopped in the middle of a frame: drop it
              avm_write <= 1'b0;
              state     <= S_WAIT_RESP;
            end else if (issue) begin
              avm_burstcount <= burst;
              beats_left     <= burst;
              avm_write      <= 1'b1;
            end
          end else if (beat) begin
            // Beat accepted: advance to the next pixel word.
            words_left <= words_left - 26'd1;
            beats_left <= beats_left - 5'd1;
            first_word <= 1'b0;
            if (cfg_sensor && !head_pixels) frame_bad <= 1'b1;  // it ended early
            if (beats_left == 5'd1) begin
              avm_write  <= 1'b0;
              burst_addr <= burst_addr + 32'(BURST_WORDS * 8);
            end
          end
          case ({issue, avm_writeresponsevalid})
            2'b10:   bursts_out <= bursts_out + 16'd1;
            2'b01:   bursts_out <= bursts_out - 16'd1;
            default: ;
          endcase
        end

        // ── WAIT_RESP: every burst acknowledged -> frame is in the DDR3 ─────
        S_WAIT_RESP: begin
          if (avm_writeresponsevalid) bursts_out <= bursts_out - 16'd1;
          if (all_acked) begin
            if (cfg_sensor && !frame_bad) begin
              state <= S_CHECK;
            end else begin
              // A test pattern is always complete. A sensor frame was too short, or
              // stopped in the middle.
              if (cfg_sensor) bad_frames <= bad_frames + 32'd1;
              state <= S_IDLE;
            end
          end
        end

        // ── CHECK: a sensor frame must end exactly here (trailer next) ──────
        S_CHECK:
          if (!fifo_empty) begin
            if (head_tag != TAG_TRAILER) bad_frames <= bad_frames + 32'd1;  // too long
            state <= S_IDLE;
          end else if (!reg_enable) begin
            state <= S_IDLE;
          end

        default: state <= S_IDLE;
      endcase

      if (publish) begin
        frame_count  <= frame_count + 32'd1;
        last_buf     <= buf_idx;
        frame_cycles <= cycle_cnt;
        last_addr    <= buf_addr;
        last_width   <= cfg_width;
        last_format  <= cfg_format;
        last_height  <= cfg_height;
        have_frame   <= 1'b1;
        // 5 bits: with 16 buffers, index 15 + 1 must not wrap to 0 here.
        if ({1'b0, buf_idx} + 5'd1 >= reg_buf_count) begin
          buf_idx  <= '0;
          buf_addr <= reg_buf_base;
        end else begin
          buf_idx  <= buf_idx + 4'd1;
          buf_addr <= buf_addr + reg_stride;
        end
      end
    end
  end
endmodule : cam_frame_writer
