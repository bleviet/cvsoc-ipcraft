////////////////////////////////////////////////////////////////////////////////
// sensor_correction_core: the SystemVerilog variant of
// ip/sensor_correction/rtl/sensor_correction_core.vhd.
//
//   linear --> defect_pixels --> x mesh_gain --> flat          pix_clk
//                                       |
//                                  white_zones --> registers   clk
//
// Every pixel passes, also when both corrections are off: 2 lines and some cycles later.
// `flat_done` follows the last pixel of a frame.
//
// Settings cross to pix_clk with a toggle (COMMIT) and are used from the next frame on.
// Results cross with a toggle once per frame, and stand still until the next.
////////////////////////////////////////////////////////////////////////////////

module sensor_correction_core
  import sensor_correction_pkg::*, cam_pkg::*, mesh_gain_pkg::*;
(
  input  logic        clk,
  input  logic        rst,
  input  logic        pix_clk,

  input  regs_sw2hw_t regs_in,
  output regs_hw2sw_t regs_out,

  input  logic [11:0] linear_width,
  input  logic [11:0] linear_lines,
  input  logic        linear_valid,
  input  logic        linear_sof,
  input  logic        linear_sat,
  input  logic [11:0] linear_data,
  input  logic        linear_done,

  output logic        flat_valid,
  output logic        flat_sof,
  output logic        flat_sat,
  output logic        flat_xodd,
  output logic        flat_yodd,
  output logic [11:0] flat_data,
  output logic        flat_done
);
  localparam logic [4:0] QUIET = 5'd31;     // longer than all pipelines here
  localparam int LAST = MESH_LATENCY + 2;   // the end of the pipeline

  typedef struct packed {
    logic defects, vignetting, bank, detail;
    logic [3:0] factor;
    logic [15:0] step_x, step_y;
    logic [11:0] red_min, red_max, blue_min, blue_max, level;
    logic [11:0] offset;
  } config_t;
  localparam config_t CONFIG_OFF = config_t'(12'hFFF);  // offset

  typedef struct packed {
    logic valid, sof, eol, xodd, yodd;
    isp_px_t data;
    logic [5:0] zone;
  } px_t;

  // ── clk ───────────────────────────────────────────────────────────────────
  logic commit_tgl = 1'b0;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic [2:0] done_s = '0;
  logic [31:0] frames = '0;
  logic [22:0] defects = '0;
  logic rd_bank = 1'b0;
  logic [3:0][31:0] zone_words;
  logic [31:0] zone_data = '0;

  // ── pix_clk ───────────────────────────────────────────────────────────────
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic [2:0] commit_s = '0;
  config_t shadow = CONFIG_OFF, cfg = CONFIG_OFF;
  logic [11:0] width = 12'd4, lines = 12'd4;
  logic in_valid = 1'b0, in_sof = 1'b0;
  isp_px_t in_data = '0;

  logic d_valid, d_sof, d_eol, d_xodd, d_yodd, d_defect, busy;
  isp_px_t d_data;
  logic [1:0] d_plane;
  logic [3:0] cell_x, cell_y;
  logic [15:0] gain;
  px_t [LAST:1] p = '0;
  logic [27:0] product = '0, rounded;

  logic pending = 1'b0, done = 1'b0, done_tgl = 1'b0;
  logic [4:0] idle = '0;
  logic [22:0] count = '0, last_count = '0;
  logic zone_bank, last_bank = 1'b0;

  // ── Registers ─────────────────────────────────────────────────────────────
  // These bits are 1 for one cycle: cleared later, the clear would meet the next write.
  assign regs_out.ctrl_clear.commit_clear = regs_in.ctrl.commit;
  assign regs_out.mesh_clear.write_clear  = regs_in.mesh.write;
  assign regs_out.frames.count            = frames;
  assign regs_out.defects.pixels          = defects;
  assign regs_out.zone_data.value         = zone_data;

  always_ff @(posedge clk) begin
    if (regs_in.ctrl.commit) commit_tgl <= !commit_tgl;

    done_s <= {done_s[1:0], done_tgl};
    if (done_s[2] != done_s[1]) begin
      frames  <= frames + 32'd1;
      defects <= last_count;
      rd_bank <= last_bank;
    end

    zone_data <= zone_words[regs_in.zone_select.value];

    if (rst) begin
      frames  <= '0;
      defects <= '0;
    end
  end

  // ── Settings ──────────────────────────────────────────────────────────────
  always_ff @(posedge pix_clk) begin
    commit_s <= {commit_s[1:0], commit_tgl};
    if (commit_s[2] != commit_s[1]) begin
      shadow.defects    <= regs_in.ctrl.defects;
      shadow.vignetting <= regs_in.ctrl.vignetting;
      shadow.bank       <= regs_in.ctrl.bank;
      shadow.offset     <= regs_in.defect_limit.offset;
      shadow.factor     <= regs_in.defect_limit.factor;
      shadow.detail     <= regs_in.defect_limit.keep_detail;
      shadow.step_x     <= regs_in.grid.step_x;
      shadow.step_y     <= regs_in.grid.step_y;
      shadow.red_min    <= regs_in.white_red.min;
      shadow.red_max    <= regs_in.white_red.max;
      shadow.blue_min   <= regs_in.white_blue.min;
      shadow.blue_max   <= regs_in.white_blue.max;
      shadow.level      <= regs_in.white_level.min;
    end

    // The pixels of the frame before have left, so everything can change here.
    in_valid <= linear_valid;
    in_sof   <= linear_sof;
    in_data  <= {linear_sat, linear_data};
    if (linear_valid && linear_sof) begin
      cfg   <= shadow;
      width <= linear_width;
      lines <= linear_lines;
    end
  end

  // ── Defect pixels ─────────────────────────────────────────────────────────
  defect_pixels defects_inst (
    .clk(pix_clk), .enable(cfg.defects), .offset(cfg.offset), .factor(cfg.factor),
    .keep_detail(cfg.detail), .width, .lines, .in_valid, .in_sof, .in_data,
    .out_valid(d_valid), .out_sof(d_sof), .out_eol(d_eol),
    .out_xodd(d_xodd), .out_yodd(d_yodd), .out_data(d_data), .out_defect(d_defect), .busy
  );

  // ── Vignetting: a factor per pixel ────────────────────────────────────────
  // red 0, green 1, blue 2
  assign d_plane = d_xodd == d_yodd ? 2'd1 : d_yodd ? 2'd2 : 2'd0;

  mesh_gain mesh_inst (
    .clk(pix_clk), .step_x(cfg.step_x), .step_y(cfg.step_y), .bank(cfg.bank),
    .tab_clk(clk), .tab_we(regs_in.mesh.write), .tab_bank(regs_in.mesh.bank),
    .tab_plane(regs_in.mesh.color), .tab_x(regs_in.mesh.node_x),
    .tab_y(regs_in.mesh.node_y), .tab_data(regs_in.mesh.gain),
    .in_valid(d_valid), .in_sof(d_sof), .in_eol(d_eol), .in_plane(d_plane),
    .cell_x, .cell_y, .gain
  );

  assign rounded = product + 28'd4096;

  always_ff @(posedge pix_clk) begin
    p[LAST:2] <= p[LAST-1:1];
    p[1]      <= {d_valid, d_sof, d_eol, d_xodd, d_yodd, d_data, 6'd0};
    p[2].zone <= {cell_y[3:1], cell_x[3:1]};

    product <= 28'(p[MESH_LATENCY].data[11:0]) * 28'(gain);
    if (cfg.vignetting)
      p[LAST].data[11:0] <= rounded[27:25] != 0 ? 12'hFFF : rounded[24:13];

    // ── End of the frame, after the last pixel ──────────────────────────────
    done <= 1'b0;
    if (d_valid && d_sof)
      count <= 23'(d_defect);
    else if (d_defect)
      count <= count + 23'd1;

    if (linear_done) begin
      pending <= 1'b1;
      idle    <= '0;
    end else if (busy || in_valid || d_valid) begin
      idle <= '0;
    end else if (pending && idle != QUIET) begin
      idle <= idle + 5'd1;
    end else if (pending) begin
      pending    <= 1'b0;
      done       <= 1'b1;
      done_tgl   <= !done_tgl;
      last_count <= count;
      last_bank  <= zone_bank;
    end
  end

  // ── Statistics ────────────────────────────────────────────────────────────
  white_zones zones_inst (
    .clk(pix_clk), .level(cfg.level), .red_min(cfg.red_min), .red_max(cfg.red_max),
    .blue_min(cfg.blue_min), .blue_max(cfg.blue_max),
    .in_valid(p[LAST].valid), .in_sof(p[LAST].sof), .in_eol(p[LAST].eol),
    .in_xodd(p[LAST].xodd), .in_yodd(p[LAST].yodd), .in_data(p[LAST].data),
    .in_zone(p[LAST].zone), .frame_done(done),
    .rd_clk(clk), .rd_bank,
    .rd_zone({regs_in.zone_select.zone_y, regs_in.zone_select.zone_x}),
    .rd_data(zone_words), .bank(zone_bank)
  );

  assign flat_valid = p[LAST].valid;
  assign flat_sof   = p[LAST].sof;
  assign flat_sat   = p[LAST].data[12];
  assign flat_xodd  = p[LAST].xodd;
  assign flat_yodd  = p[LAST].yodd;
  assign flat_data  = p[LAST].data[11:0];
  assign flat_done  = done;
endmodule : sensor_correction_core
