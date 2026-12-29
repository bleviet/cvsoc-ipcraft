////////////////////////////////////////////////////////////////////////////////
// hdmi_preview: the SystemVerilog variant of ip/hdmi_preview/rtl/hdmi_preview.vhd.
//
// Shows a window of the last frame of cam_frame_writer on HDMI, 1280 x 720 at 60 Hz.
//
// The display shows rows in pairs (a GR row and a BG row). While pair k is on screen,
// the fetcher reads pair k + 1 into the other half of two dual-clock line buffers (one
// for the GR row, one for the BG row). Requests and completions cross the domains as
// toggles; the request's pair number is stable for two lines when the toggle arrives. A
// row of RGB8 is three times as many words (8 pixels = 3 words), fetched in the same two
// lines.
//
// The registers are documented in ip/hdmi_preview/docs/. Their numbers are word
// addresses here.
////////////////////////////////////////////////////////////////////////////////

module hdmi_preview #(
  parameter int H_ACTIVE = 1280,        // multiple of 8
  parameter int H_FP     = 110,
  parameter int H_SYNC   = 40,
  parameter int H_BP     = 220,
  parameter int V_ACTIVE = 720,         // even
  parameter int V_FP     = 5,
  parameter int V_SYNC   = 5,
  parameter int V_BP     = 20
) (
  input  logic        clk,
  input  logic        reset_n,
  input  logic        pclk,

  // ── Avalon-MM slave: control and status registers ───────────────────────
  input  logic [3:0]  avs_address,
  input  logic        avs_read,
  output logic [31:0] avs_readdata,
  input  logic        avs_write,
  input  logic [31:0] avs_writedata,

  // ── Avalon-MM master: reads the frame from the DDR3 ─────────────────────
  output logic [31:0] avm_address,
  output logic [4:0]  avm_burstcount,
  output logic        avm_read,
  input  logic [63:0] avm_readdata,
  input  logic        avm_readdatavalid,
  input  logic        avm_waitrequest,

  // ── The last completed frame, from cam_frame_writer ─────────────────────
  input  logic [31:0] frame_addr,
  input  logic [15:0] frame_width,
  input  logic [15:0] frame_height,
  input  logic [1:0]  frame_format,
  input  logic        frame_valid,

  // ── ADV7513 ─────────────────────────────────────────────────────────────
  output logic        hdmi_tx_clk,
  output logic [23:0] hdmi_tx_d,        // R[23:16] G[15:8] B[7:0]
  output logic        hdmi_tx_de,
  output logic        hdmi_tx_hs,
  output logic        hdmi_tx_vs,
  input  logic        hdmi_tx_int,
  output logic        hdmi_scl_oe,
  output logic        hdmi_sda_oe,
  input  logic        hdmi_scl_in,
  input  logic        hdmi_sda_in
);
  localparam logic [31:0] ID_VALUE = 32'h48444D31;  // "HDM1"
  localparam int WORDS   = H_ACTIVE / 8;            // 64-bit words per row
  localparam int WORDS3  = 3 * WORDS;               // the same for RGB8
  localparam int PAIRS   = V_ACTIVE / 2;
  localparam int H_START = H_SYNC + H_BP;           // first active column
  localparam int H_TOTAL = H_SYNC + H_BP + H_ACTIVE + H_FP;
  localparam int V_START = V_SYNC + V_BP;           // first active line
  localparam int V_TOTAL = V_SYNC + V_BP + V_ACTIVE + V_FP;

  typedef logic [11:0] pos_t;                       // a column or a line

  // Line buffers: [bank][word], one for the GR row and one for the BG row
  logic [63:0] ram_a [1024] = '{default: '0};
  logic [63:0] ram_b [1024] = '{default: '0};

  // Display LUT, one copy per channel (three reads per pixel)
  logic [7:0] lut_r [256];
  logic [7:0] lut_g [256];
  logic [7:0] lut_b [256];
  initial begin
    for (int i = 0; i < 256; i++) begin
      lut_r[i] = 8'(i);
      lut_g[i] = 8'(i);
      lut_b[i] = 8'(i);
    end
  end

  // ── clk domain ────────────────────────────────────────────────────────────
  logic [4:0] reg_ctrl = '0;
  logic signed [15:0] reg_src_x = '0, reg_src_y = '0;
  logic [1:0] reg_i2c = '0;
  logic [31:0] frames = '0, underflows = '0;
  logic scl_s1 = 1'b1, scl_s2 = 1'b1, sda_s1 = 1'b1, sda_s2 = 1'b1;
  logic int_s1 = 1'b1, int_s2 = 1'b1;

  // Toggles from pclk (request, frame, underflow), through 3 registers
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic [2:0] req_s = '0, frame_s = '0, under_s = '0;

  // Fetcher
  typedef enum logic [2:0] {
    F_IDLE, F_ROW, F_ORIGIN, F_ZERO_LEFT, F_READ, F_ZERO_RIGHT, F_DONE
  } fetch_t;
  fetch_t fstate = F_IDLE;
  logic [31:0] f_base = '0;
  logic [15:0] f_width = '0, f_height = '0;
  logic f_valid = 1'b0;
  logic f_mono = 1'b0;                  // the frame is Mono8: show it in grey
  logic f_rgb = 1'b0;                   // the frame is RGB8
  logic [31:0] f_prod = '0;             // row * width
  logic signed [15:0] f_first = '0;     // first word read, in the row
  logic signed [15:0] f_src_x = '0, f_src_y = '0;
  logic [9:0] f_pair = '0;
  logic f_row_b = 1'b0;                 // fetching the BG row
  logic [8:0] f_j0 = '0, f_j1 = '0;     // valid words [j0, j1)
  logic [31:0] f_addr = '0;             // next burst address
  logic [8:0] f_req_left = '0;          // words to request
  logic [8:0] f_rsp_left = '0;          // words to receive
  logic [8:0] wptr = '0;
  logic done_tgl = 1'b0;
  logic rd = 1'b0;                      // avm_read
  logic [4:0] rd_count = '0;            // avm_burstcount

  logic signed [16:0] fy;
  logic signed [15:0] sxw, fw, lo, hi;  // SRC_X, frame width, first and last word
  logic signed [15:0] rw;               // words per display row
  logic [4:0] room, burst;
  logic rsp, zero;                      // one line-buffer write per cycle
  logic [63:0] wdata;

  // ── pclk domain ───────────────────────────────────────────────────────────
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic [1:0] prst_s = '0;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic [2:0] done_ps = '0;
  pos_t hc = '0, vc = '0;
  logic req_tgl = 1'b0, frame_tgl = 1'b0, under_tgl = 1'b0;
  logic [9:0] req_pair = '0;
  logic [9:0] fetched = '0;             // pairs ready this frame
  logic [9:0] next_pair;
  logic started = 1'b0;                 // a frame start was requested since reset
  logic [3:0] ctrl_p1 = '0, ctrl_p2 = '0;
  logic valid_p1 = 1'b0, valid_p2 = 1'b0, rgb_p1 = 1'b0, rgb_p2 = 1'b0;
  logic mirror_p1 = 1'b0, mirror_p2 = 1'b0;

  // Pixel pipeline
  logic h_active, v_active;
  pos_t row, col, fcol;                 // fcol: column of the window shown
  logic [8:0] word;
  logic p1_de = 1'b0, p1_hs = 1'b0, p1_vs = 1'b0, p1_odd = 1'b0;
  logic [2:0] p1_byte = '0;
  pos_t p1_col = '0;
  logic [7:0][7:0] q_a = '0, q_b = '0, q_prev = '0, q;
  logic [15:0][7:0] two;
  logic [2:0] cell_g, bar;
  logic [8:0] gsum;
  logic [23:0] three, rgb;
  logic map_it;
  logic p2_de = 1'b0, p2_hs = 1'b0, p2_vs = 1'b0, p2_map = 1'b0;
  logic [23:0] p2_rgb = '0;
  logic [7:0] lq_r = '0, lq_g = '0, lq_b = '0;

  assign hdmi_tx_clk = pclk;
  assign hdmi_scl_oe = reg_i2c[0];
  assign hdmi_sda_oe = reg_i2c[1];

  // ════════════════════════════ clk domain ══════════════════════════════════

  // ── Slave read logic ──────────────────────────────────────────────────────
  always_comb begin
    avs_readdata = '0;
    case (avs_address)
      4'd0: avs_readdata = ID_VALUE;
      4'd1: avs_readdata[4:0] = reg_ctrl;
      4'd2: avs_readdata[0] = frame_valid;
      4'd3: avs_readdata = 32'(reg_src_x);
      4'd4: avs_readdata = 32'(reg_src_y);
      4'd5: avs_readdata = frames;
      4'd6: avs_readdata = underflows;
      4'd7: begin
        avs_readdata[1:0] = reg_i2c;
        avs_readdata[8]   = scl_s2;
        avs_readdata[9]   = sda_s2;
        avs_readdata[10]  = int_s2;
      end
      default: ;
    endcase
  end

  // ── Slave write logic, synchronizers of the pins, counters ────────────────
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      reg_ctrl   <= '0;
      reg_src_x  <= '0;
      reg_src_y  <= '0;
      reg_i2c    <= '0;
      frames     <= '0;
      underflows <= '0;
    end else begin
      if (avs_write) begin
        case (avs_address)
          4'd1: reg_ctrl  <= avs_writedata[4:0];
          4'd3: reg_src_x <= {avs_writedata[15:3], 3'd0};
          4'd4: reg_src_y <= {avs_writedata[15:1], 1'b0};
          4'd7: reg_i2c   <= avs_writedata[1:0];
          default: ;
        endcase
      end
      scl_s1  <= hdmi_scl_in;
      scl_s2  <= scl_s1;
      sda_s1  <= hdmi_sda_in;
      sda_s2  <= sda_s1;
      int_s1  <= hdmi_tx_int;
      int_s2  <= int_s1;
      frame_s <= {frame_s[1:0], frame_tgl};
      under_s <= {under_s[1:0], under_tgl};
      if (frame_s[2] != frame_s[1]) frames <= frames + 32'd1;
      if (under_s[2] != under_s[1]) underflows <= underflows + 32'd1;
    end
  end

  // ── Display LUT writes (read in the pixel pipeline, pclk) ─────────────────
  always_ff @(posedge clk) begin
    if (avs_write && avs_address == 4'd8) begin
      lut_r[avs_writedata[15:8]] <= avs_writedata[7:0];
      lut_g[avs_writedata[15:8]] <= avs_writedata[7:0];
      lut_b[avs_writedata[15:8]] <= avs_writedata[7:0];
    end
  end

  // ── Line fetcher ──────────────────────────────────────────────────────────
  // Per row: zeros left of the frame, the frame's words (burst reads that never cross a
  // 128-byte boundary, hence never 4 KB), zeros to the right. Rows outside the frame are
  // all zeros.

  // Which words of this row lie inside the frame, and where they are. 8 pixels are one
  // word, or three for RGB8.
  always_comb begin
    rw  = f_rgb ? 16'(WORDS3) : 16'(WORDS);
    fy  = 17'(f_src_y) + $signed({6'd0, f_pair, f_row_b});
    sxw = f_src_x >>> 3;
    fw  = $signed({3'd0, f_width[15:3]});
    if (f_rgb) begin
      sxw = sxw + (sxw <<< 1);
      fw  = fw + (fw <<< 1);
    end
    lo = -sxw;
    if (lo < 0) lo = '0;
    hi = fw - sxw;
    if (hi > rw) hi = rw;
  end

  assign room  = 5'd16 - {1'b0, f_addr[6:3]};
  assign burst = f_req_left < 9'(room) ? f_req_left[4:0] : room;

  // Read data returns in order: one word per readdatavalid.
  assign rsp   = avm_readdatavalid && f_rsp_left != 0;
  assign zero  = (fstate == F_ZERO_LEFT && wptr < f_j0) ||
                 (fstate == F_ZERO_RIGHT && wptr < rw[8:0]);
  assign wdata = rsp ? avm_readdata : 64'd0;

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      fstate     <= F_IDLE;
      req_s      <= '0;
      done_tgl   <= 1'b0;
      rd         <= 1'b0;
      rd_count   <= '0;
      f_req_left <= '0;
      f_rsp_left <= '0;
    end else begin
      req_s <= {req_s[1:0], req_tgl};
      if (rsp) f_rsp_left <= f_rsp_left - 9'd1;
      if (rsp || zero) wptr <= wptr + 9'd1;

      case (fstate)
        F_IDLE:
          if (req_s[2] != req_s[1]) begin
            // req_pair has been stable for two lines when the toggle arrives.
            f_pair  <= req_pair;
            f_row_b <= 1'b0;
            if (req_pair == 0) begin
              // New display frame: take the writer's latest frame.
              f_base   <= frame_addr;
              f_width  <= frame_width;
              f_height <= frame_height;
              f_valid  <= frame_valid;
              f_mono   <= frame_format[1];
              f_rgb    <= frame_format == 2'b01;
              f_src_x  <= reg_src_x;
              f_src_y  <= reg_src_y;
            end
            fstate <= F_ROW;
          end

        F_ROW: begin
          if (!f_valid || fy < 0 || fy >= $signed({1'b0, f_height}) || hi <= lo) begin
            f_j0 <= '0;
            f_j1 <= '0;
          end else begin
            f_j0 <= lo[8:0];
            f_j1 <= hi[8:0];
          end
          f_prod  <= fy[15:0] * f_width;
          f_first <= sxw + lo;
          wptr    <= '0;
          fstate  <= F_ORIGIN;
        end

        F_ORIGIN: begin
          f_addr <= f_base + f_prod + (f_rgb ? f_prod << 1 : 32'd0) +
                    {13'd0, f_first, 3'd0};
          fstate <= F_ZERO_LEFT;
        end

        F_ZERO_LEFT:
          if (!zero) begin
            f_req_left <= f_j1 - f_j0;
            f_rsp_left <= f_j1 - f_j0;
            fstate     <= F_READ;
          end

        F_READ:
          if (rd) begin
            if (!avm_waitrequest) begin
              rd     <= 1'b0;
              f_addr <= f_addr + {24'd0, rd_count, 3'd0};
            end
          end else if (f_req_left != 0) begin
            rd         <= 1'b1;
            rd_count   <= burst;
            f_req_left <= f_req_left - 9'(burst);
          end else if (f_rsp_left == 0 && !avm_readdatavalid) begin
            fstate <= F_ZERO_RIGHT;
          end

        F_ZERO_RIGHT:
          if (!zero) begin
            f_row_b <= 1'b1;
            fstate  <= f_row_b ? F_DONE : F_ROW;
          end

        F_DONE: begin
          done_tgl <= !done_tgl;
          fstate   <= F_IDLE;
        end

        default: fstate <= F_IDLE;
      endcase
    end
  end

  always_ff @(posedge clk) begin
    if ((rsp || zero) && !f_row_b) ram_a[{f_pair[0], wptr}] <= wdata;
    if ((rsp || zero) && f_row_b)  ram_b[{f_pair[0], wptr}] <= wdata;
  end

  assign avm_address    = f_addr;
  assign avm_read       = rd;
  assign avm_burstcount = rd_count;

  // ════════════════════════════ pclk domain ═════════════════════════════════

  assign h_active = hc >= pos_t'(H_START) && hc < pos_t'(H_START + H_ACTIVE);
  assign v_active = vc >= pos_t'(V_START) && vc < pos_t'(V_START + V_ACTIVE);

  // ── Video timing and fetch requests ───────────────────────────────────────
  pos_t line;                           // of the picture, if v_active
  assign line      = vc - pos_t'(V_START);
  assign next_pair = line[10:1] + 10'd1;

  always_ff @(posedge pclk) begin
    prst_s    <= {prst_s[0], reset_n};
    ctrl_p1   <= {reg_ctrl[3:2], reg_ctrl[1] | f_mono, reg_ctrl[0]};
    ctrl_p2   <= ctrl_p1;
    valid_p1  <= frame_valid;
    valid_p2  <= valid_p1;
    rgb_p1    <= f_rgb;
    rgb_p2    <= rgb_p1;
    mirror_p1 <= reg_ctrl[4];
    mirror_p2 <= mirror_p1;
    done_ps   <= {done_ps[1:0], done_tgl};
    if (done_ps[2] != done_ps[1]) fetched <= fetched + 10'd1;

    if (!prst_s[1]) begin
      hc      <= '0;
      vc      <= '0;
      started <= 1'b0;
    end else begin
      if (hc == pos_t'(H_TOTAL - 1)) begin
        hc <= '0;
        vc <= vc == pos_t'(V_TOTAL - 1) ? 12'd0 : vc + 12'd1;
      end else begin
        hc <= hc + 12'd1;
      end

      if (hc == 0) begin
        if (vc == pos_t'(V_START + V_ACTIVE)) begin
          // Vertical blank: ask for pair 0 of the next frame.
          req_pair  <= '0;
          req_tgl   <= !req_tgl;
          fetched   <= '0;
          frame_tgl <= !frame_tgl;
          started   <= 1'b1;
        end else if (started && v_active && !line[0]) begin
          // Pair k goes on screen: it must be fetched; fetch pair k + 1.
          if (fetched < next_pair) under_tgl <= !under_tgl;
          if (next_pair < 10'(PAIRS)) begin
            req_pair <= next_pair;
            req_tgl  <= !req_tgl;
          end
        end
      end
    end
  end

  // ── Pixel pipeline: counters -> RAM read -> pixel -> LUT -> pins ──────────

  // Stage 1: address the line buffers.
  // RGB8: pixel k of 8 is bytes 3k .. 3k + 2 of three words. The word read is the one
  // with the pixel's last byte; pixels 2 and 5 begin in the word before, which the pixel
  // before them read (q_prev). Mirrored, the pixels come in descending order: the word
  // read is the one with the first byte, and pixels 2 and 5 end in the word after.
  always_comb begin
    logic [4:0] offset;                 // of the byte, in the three words
    row    = h_active && v_active ? line : 12'd0;
    col    = h_active && v_active ? hc - pos_t'(H_START) : 12'd0;
    fcol   = mirror_p2 ? pos_t'(H_ACTIVE - 1) - col : col;
    offset = 5'd3 * 5'(fcol[2:0]) + (mirror_p2 ? 5'd0 : 5'd2);
    word   = fcol[11:3];
    if (rgb_p2) word = 9'd3 * fcol[11:3] + 9'(offset[4:3]);
  end

  // Stage 2: the pixel.
  assign cell_g = {p1_byte[2:1], 1'b0};             // G pixel of the 2x2 cell
  assign gsum   = {1'b0, q_a[cell_g]} + {1'b0, q_b[cell_g | 3'd1]};
  assign q      = p1_odd ? q_b : q_a;               // this row

  always_comb begin
    two = {q, q_prev};
    if (mirror_p2 && (p1_byte == 3'd2 || p1_byte == 3'd5)) two = {q_prev, q};
    case (p1_byte)
      3'd0:    three = two[10:8];
      3'd1:    three = two[13:11];
      3'd2:    three = two[8:6];
      3'd3:    three = two[11:9];
      3'd4:    three = two[14:12];
      3'd5:    three = two[9:7];
      3'd6:    three = two[12:10];
      default: three = two[15:13];
    endcase

    bar = '0;
    for (int k = 1; k < 8; k++)
      if (p1_col >= pos_t'(k * H_ACTIVE / 8)) bar = 3'(k);

    map_it = ctrl_p2[3];                            // the frame through the LUT
    if (rgb_p2) begin                               // RGB8: R, G, B bytes
      rgb    = {three[7:0], three[15:8], three[23:16]};
      if (ctrl_p2[1]) rgb = {3{three[15:8]}};       // grey: the green channel
      map_it = 1'b0;
    end else if (ctrl_p2[1]) begin                  // grey: the raw value
      rgb = {3{q[p1_byte]}};
    end else begin
      rgb = {q_a[cell_g | 3'd1], gsum[8:1], q_b[cell_g]};
    end
    if (ctrl_p2[2]) begin                           // color bars
      rgb    = {{8{!bar[1]}}, {8{!bar[2]}}, {8{!bar[0]}}};
      map_it = 1'b0;
    end else if (!ctrl_p2[0] || !valid_p2) begin
      rgb    = '0;
      map_it = 1'b0;
    end
    if (!p1_de) begin
      rgb    = '0;
      map_it = 1'b0;
    end
  end

  always_ff @(posedge pclk) begin
    q_a     <= ram_a[{row[1], word}];
    q_b     <= ram_b[{row[1], word}];
    p1_de   <= h_active && v_active;
    p1_hs   <= hc < pos_t'(H_SYNC);                 // 720p: positive syncs
    p1_vs   <= vc < pos_t'(V_SYNC);
    p1_odd  <= row[0];
    p1_byte <= fcol[2:0];
    p1_col  <= col;

    q_prev  <= q;
    lq_r    <= lut_r[rgb[23:16]];
    lq_g    <= lut_g[rgb[15:8]];
    lq_b    <= lut_b[rgb[7:0]];
    p2_rgb  <= rgb;
    p2_map  <= map_it;
    p2_de   <= p1_de;
    p2_hs   <= p1_hs;
    p2_vs   <= p1_vs;

    // Stage 3: the LUT output, or the value as it is.
    hdmi_tx_d  <= p2_map ? {lq_r, lq_g, lq_b} : p2_rgb;
    hdmi_tx_de <= p2_de;
    hdmi_tx_hs <= p2_hs;
    hdmi_tx_vs <= p2_vs;
  end
endmodule : hdmi_preview
