////////////////////////////////////////////////////////////////////////////////
// image_enhance_core: the SystemVerilog variant of
// ip/image_enhance/rtl/image_enhance_core.vhd.
//
//   rgb ---> sharpen ---> x mesh_gain ---> color_lut ---> graded      pix_clk
//      |                       |
//   histograms             tile_means  --> registers                  clk
//
// Every pixel passes, also when all steps are off: 2 lines and some cycles later.
// `graded_done` follows the last pixel of a frame.
//
// Settings cross to pix_clk with a toggle (COMMIT) and are used from the next frame on.
// Results cross with a toggle once per frame, and stand still until the next.
////////////////////////////////////////////////////////////////////////////////

module image_enhance_core import image_enhance_pkg::*, mesh_gain_pkg::*; (
  input  logic        clk,
  input  logic        rst,
  input  logic        pix_clk,

  input  regs_sw2hw_t regs_in,
  output regs_hw2sw_t regs_out,

  input  logic [11:0] rgb_width,
  input  logic [11:0] rgb_lines,
  input  logic        rgb_valid,
  input  logic        rgb_sof,
  input  logic        rgb_eol,
  input  logic [11:0] rgb_r,
  input  logic [11:0] rgb_g,
  input  logic [11:0] rgb_b,
  input  logic        rgb_done,

  output logic        graded_valid,
  output logic        graded_sof,
  output logic        graded_eol,
  output logic [11:0] graded_r,
  output logic [11:0] graded_g,
  output logic [11:0] graded_b,
  output logic        graded_done
);
  localparam logic [5:0] QUIET = 6'd63;     // longer than all pipelines here
  localparam int LAST = MESH_LATENCY + 2;   // the end of the pipeline of the mesh

  typedef struct packed {
    logic tone, tone_bank, lut;
    logic [7:0] amount, limit, slope;
    logic [11:0] offset;
    logic [15:0] step_x, step_y;
    logic [11:0] x_first, x_last, y_first, y_last;
  } config_t;

  typedef struct packed {
    logic valid, sof, eol;
    logic [2:0][11:0] rgb;              // B, G, R
  } px_t;

  // ── clk ───────────────────────────────────────────────────────────────────
  logic commit_tgl = 1'b0;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic [2:0] done_s = '0;
  logic [31:0] frames = '0;
  logic rd_bank = 1'b0;
  logic [22:0] bins_image, bins_window, bin_pixels = '0;
  logic [27:0] tile_sum;
  logic [15:0] tile_pixels;

  // ── pix_clk ───────────────────────────────────────────────────────────────
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic [2:0] commit_s = '0;
  config_t shadow = '0, cfg = '0;
  logic [11:0] width = 12'd4, lines = 12'd4;
  px_t i = '0;                          // the input
  logic i2_valid = 1'b0, i2_sof = 1'b0, i2_eol = 1'b0;
  logic [11:0] luma;

  px_t s;                               // sharpened
  logic [13:0] s_sum;
  logic [11:0] s_luma = '0;
  logic busy;
  logic [3:0] cell_x, cell_y;
  logic [15:0] gain;
  px_t [LAST:1] p = '0;
  logic [2:0][27:0] product = '0, rounded;
  px_t l;                               // after the table

  logic pending = 1'b0, done = 1'b0, done_tgl = 1'b0;
  logic [5:0] idle = '0;
  logic bank, last_bank = 1'b0;

  // ── Registers ─────────────────────────────────────────────────────────────
  // These bits are 1 for one cycle: cleared later, the clear would meet the next write.
  assign regs_out.ctrl_clear.commit_clear    = regs_in.ctrl.commit;
  assign regs_out.mesh_clear.write_clear     = regs_in.mesh.write;
  assign regs_out.shaper_clear.write_clear   = regs_in.shaper.write;
  assign regs_out.lut_node_clear.write_clear = regs_in.lut_node.write;
  assign regs_out.frames.count               = frames;
  assign regs_out.bin_pixels.count           = bin_pixels;
  assign regs_out.tile_sum.value             = tile_sum;
  assign regs_out.tile_pixels.count          = tile_pixels;

  always_ff @(posedge clk) begin
    if (regs_in.ctrl.commit) commit_tgl <= !commit_tgl;

    done_s <= {done_s[1:0], done_tgl};
    if (done_s[2] != done_s[1]) begin
      frames  <= frames + 32'd1;
      rd_bank <= last_bank;
    end

    bin_pixels <= regs_in.result_select.window ? bins_window : bins_image;

    if (rst) frames <= '0;
  end

  // ── Settings ──────────────────────────────────────────────────────────────
  always_ff @(posedge pix_clk) begin
    commit_s <= {commit_s[1:0], commit_tgl};
    if (commit_s[2] != commit_s[1]) begin
      shadow.tone      <= regs_in.ctrl.tone;
      shadow.tone_bank <= regs_in.ctrl.tone_bank;
      shadow.lut       <= regs_in.ctrl.lut;
      shadow.amount    <= regs_in.ctrl.sharpen ? regs_in.sharpen.amount : 8'd0;
      shadow.limit     <= regs_in.sharpen.limit;
      shadow.slope     <= regs_in.coring.slope;
      shadow.offset    <= regs_in.coring.offset;
      shadow.step_x    <= regs_in.grid.step_x;
      shadow.step_y    <= regs_in.grid.step_y;
      shadow.x_first   <= regs_in.meter_x.first_reg;
      shadow.x_last    <= regs_in.meter_x.last_reg;
      shadow.y_first   <= regs_in.meter_y.first_reg;
      shadow.y_last    <= regs_in.meter_y.last_reg;
    end

    // The pixels of the frame before have left, so everything can change here.
    i <= {rgb_valid, rgb_sof, rgb_eol, rgb_b, rgb_g, rgb_r};
    if (rgb_valid && rgb_sof) begin
      cfg   <= shadow;
      width <= rgb_width;
      lines <= rgb_lines;
    end
    i2_valid <= i.valid;                // together with luma
    i2_sof   <= i.sof;
    i2_eol   <= i.eol;
  end

  histograms histograms_inst (
    .clk(pix_clk), .x_first(cfg.x_first), .x_last(cfg.x_last),
    .y_first(cfg.y_first), .y_last(cfg.y_last),
    .in_valid(i2_valid), .in_sof(i2_sof), .in_eol(i2_eol), .in_luma(luma),
    .frame_done(done), .rd_clk(clk), .rd_bank, .rd_bin(regs_in.result_select.bin),
    .rd_image(bins_image), .rd_window(bins_window), .bank
  );

  // ── Sharpening ────────────────────────────────────────────────────────────
  sharpen sharpen_inst (
    .clk(pix_clk), .amount(cfg.amount), .limit(cfg.limit), .offset(cfg.offset),
    .slope(cfg.slope), .width, .lines,
    .in_valid(i.valid), .in_sof(i.sof), .in_rgb(i.rgb),
    .out_valid(s.valid), .out_sof(s.sof), .out_eol(s.eol), .out_rgb(s.rgb), .luma, .busy
  );

  // ── Local tone mapping: a factor per pixel ────────────────────────────────
  mesh_gain mesh_inst (
    .clk(pix_clk), .step_x(cfg.step_x), .step_y(cfg.step_y), .bank(cfg.tone_bank),
    .tab_clk(clk), .tab_we(regs_in.mesh.write), .tab_bank(regs_in.mesh.bank),
    .tab_plane(2'd0), .tab_x(regs_in.mesh.node_x), .tab_y(regs_in.mesh.node_y),
    .tab_data(regs_in.mesh.gain),
    .in_valid(s.valid), .in_sof(s.sof), .in_eol(s.eol), .in_plane(2'd0),
    .cell_x, .cell_y, .gain
  );

  assign s_sum = 14'(s.rgb[0]) + {1'b0, s.rgb[1], 1'b0} + 14'(s.rgb[2]);
  always_comb for (int c = 0; c < 3; c++) rounded[c] = product[c] + 28'd4096;

  always_ff @(posedge pix_clk) begin
    s_luma <= s_sum[13:2];

    p <= {p[LAST-1:1], s};
    for (int c = 0; c < 3; c++) begin
      product[c] <= 28'(p[MESH_LATENCY].rgb[c]) * 28'(gain);
      if (cfg.tone)
        p[LAST].rgb[c] <= rounded[c][27:25] != 0 ? 12'hFFF : rounded[c][24:13];
    end

    // ── End of the frame, after the last pixel ──────────────────────────────
    done <= 1'b0;
    if (rgb_done) begin
      pending <= 1'b1;
      idle    <= '0;
    end else if (busy || i.valid || s.valid) begin
      idle <= '0;
    end else if (pending && idle != QUIET) begin
      idle <= idle + 6'd1;
    end else if (pending) begin
      pending   <= 1'b0;
      done      <= 1'b1;
      done_tgl  <= !done_tgl;
      last_bank <= bank;
    end
  end

  tile_means tiles_inst (
    .clk(pix_clk), .in_valid(p[1].valid), .in_eol(p[1].eol), .in_luma(s_luma),
    .in_tile({cell_y, cell_x}),         // belongs to p[1], as s_luma does
    .frame_done(done), .rd_clk(clk), .rd_bank,
    .rd_tile({regs_in.result_select.tile_y, regs_in.result_select.tile_x}),
    .rd_sum(tile_sum), .rd_pixels(tile_pixels),
    .bank()                             // the same as that of the histograms
  );

  // ── 3D table ──────────────────────────────────────────────────────────────
  color_lut lut_inst (
    .clk(pix_clk), .enable(cfg.lut),
    .tab_clk(clk), .shaper_we(regs_in.shaper.write),
    .shaper_addr(regs_in.shaper.input_reg), .shaper_data(regs_in.shaper.output_reg),
    .node_we(regs_in.lut_node.write), .node_r(regs_in.lut_node.node_r),
    .node_g(regs_in.lut_node.node_g), .node_b(regs_in.lut_node.node_b),
    .node_data({regs_in.lut_node.blue, regs_in.lut_color.green, regs_in.lut_color.red}),
    .in_valid(p[LAST].valid), .in_sof(p[LAST].sof), .in_eol(p[LAST].eol),
    .in_rgb(p[LAST].rgb),
    .out_valid(l.valid), .out_sof(l.sof), .out_eol(l.eol), .out_rgb(l.rgb)
  );

  assign graded_valid = l.valid;
  assign graded_sof   = l.sof;
  assign graded_eol   = l.eol;
  assign {graded_b, graded_g, graded_r} = l.rgb;
  assign graded_done  = done;
endmodule : image_enhance_core
