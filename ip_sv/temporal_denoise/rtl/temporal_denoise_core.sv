////////////////////////////////////////////////////////////////////////////////
// temporal_denoise_core: the SystemVerilog variant of
// ip/temporal_denoise/rtl/temporal_denoise_core.vhd.
//
//   raw pixels --> denoise_filter --> clean pixels      pix_clk
//                      |    ^
//                  two FIFOs (denoise_memory)
//                      v    |
//                      DDR3                             clk
//
// This file connects the two with the registers. Results of the filter cross to clk with
// a toggle once per frame; they are stable from one toggle to the next.
////////////////////////////////////////////////////////////////////////////////

module temporal_denoise_core import temporal_denoise_pkg::*; #(
  parameter int G_MAX_WIDTH = 2592
) (
  input  logic        clk,
  input  logic        rst,
  input  logic        pix_clk,

  input  regs_sw2hw_t regs_in,
  output regs_hw2sw_t regs_out,

  output logic [31:0] avr_address,
  output logic        avr_read,
  input  logic [63:0] avr_readdata,
  input  logic        avr_readdatavalid,
  input  logic        avr_waitrequest,
  output logic [4:0]  avr_burstcount,
  output logic [31:0] avw_address,
  output logic        avw_write,
  output logic [7:0]  avw_byteenable,
  output logic [63:0] avw_writedata,
  input  logic        avw_writeresponsevalid,
  input  logic        avw_waitrequest,
  input  logic [1:0]  avw_response,
  output logic [4:0]  avw_burstcount,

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
  output logic        clean_done
);
  logic hold, start, done, error, read_avg;
  logic [19:0] words;
  logic rd_empty, rd_en, wr_full, wr_en;
  logic [63:0] rd_data, wr_data;

  logic restart_clear = 1'b0, restart_tgl = 1'b0;

  logic st_toggle, st_averaged, st_read_late, st_write_late;
  logic [19:0] st_motion;
  logic [8:0] st_noise;
  (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
  logic [2:0] st_s = '0;

  logic averaged = 1'b0;
  logic [8:0] noise = '0;
  logic [19:0] motion = '0;
  logic [31:0] frames = '0;
  logic [15:0] read_late = '0, write_late = '0;

  assign regs_out.ctrl_clear.restart_clear = restart_clear;
  assign regs_out.status.averaged          = averaged;
  assign regs_out.noise.value              = noise;
  assign regs_out.frames.count             = frames;
  assign regs_out.motion.blocks            = motion;
  assign regs_out.faults.read_late         = read_late;
  assign regs_out.faults.write_late        = write_late;

  always_ff @(posedge clk) begin
    // RESTART falls one cycle after restart_clear, so do not see it twice.
    restart_clear <= 1'b0;
    if (regs_in.ctrl.restart && !restart_clear) begin
      restart_clear <= 1'b1;
      restart_tgl   <= !restart_tgl;
    end

    st_s <= {st_s[1:0], st_toggle};
    if (st_s[2] != st_s[1]) begin
      averaged   <= st_averaged;
      noise      <= st_noise;
      motion     <= st_motion;
      frames     <= frames + 32'(st_averaged);
      read_late  <= read_late + 16'(st_read_late);
      write_late <= write_late + 16'(st_write_late);
    end

    if (rst) begin
      restart_clear <= 1'b0;
      averaged      <= 1'b0;
      noise         <= '0;
      motion        <= '0;
      frames        <= '0;
      read_late     <= '0;
      write_late    <= '0;
    end
  end

  denoise_filter #(.G_MAX_WIDTH(G_MAX_WIDTH)) filter_inst (
    .clk(pix_clk), .hold,
    .enable(regs_in.ctrl.enable), .strength(regs_in.strength.frames), .restart_tgl,
    .raw_start, .raw_width, .raw_lines, .raw_valid, .raw_data, .raw_done,
    .clean_valid, .clean_data, .clean_sof, .clean_eol, .clean_done,
    .mem_start(start), .mem_words(words), .mem_read(read_avg),
    .mem_done(done), .mem_error(error),
    .rd_empty, .rd_data, .rd_en, .wr_full, .wr_data, .wr_en,
    .st_toggle, .st_averaged, .st_motion, .st_noise, .st_read_late, .st_write_late
  );

  denoise_memory memory_inst (
    .clk, .rst, .base(regs_in.base_addr.value), .hold,
    .avr_address, .avr_burstcount, .avr_read, .avr_readdata, .avr_readdatavalid,
    .avr_waitrequest, .avw_address, .avw_burstcount, .avw_write, .avw_writedata,
    .avw_byteenable, .avw_waitrequest, .avw_writeresponsevalid, .avw_response,
    .pix_clk, .start, .words, .read_avg, .done, .error,
    .rd_empty, .rd_data, .rd_en, .wr_full, .wr_data, .wr_en
  );
endmodule : temporal_denoise_core
