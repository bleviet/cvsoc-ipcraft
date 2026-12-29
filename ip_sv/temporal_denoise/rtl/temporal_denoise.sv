////////////////////////////////////////////////////////////////////////////////
// Module: temporal_denoise
// Description: Averages the frames of a camera over time, and starts again where something moves. The average is in the DDR3.
// From IPCraft's top level, which does not pass the second clock on to the core. So
// this file is `managed: false`: change it here if an interface changes.
////////////////////////////////////////////////////////////////////////////////
`timescale 1ns / 1ps


module temporal_denoise import temporal_denoise_pkg::*; #(
  parameter int G_MAX_WIDTH = 2592
) (
  // Clock and reset
  input  logic clk,
  input  logic rst,
  input  logic pix_clk,

  // csr (SLAVE)
  input  logic [3:0]                        avs_address,
  input  logic                              avs_read,
  input  logic                              avs_write,
  input  logic [3:0]                        avs_byteenable,
  input  logic [31:0]                       avs_writedata,
  output logic [31:0]                       avs_readdata,

  // average_in (MASTER)
  output logic [31:0]                       avr_address,
  output logic                              avr_read,
  input  logic [63:0]                       avr_readdata,
  input  logic                              avr_readdatavalid,
  input  logic                              avr_waitrequest,
  output logic [4:0]                        avr_burstcount,

  // average_out (MASTER)
  output logic [31:0]                       avw_address,
  output logic                              avw_write,
  output logic [7:0]                        avw_byteenable,
  output logic [63:0]                       avw_writedata,
  input  logic                              avw_writeresponsevalid,
  input  logic                              avw_waitrequest,
  input  logic [1:0]                        avw_response,
  output logic [4:0]                        avw_burstcount,

  // raw (CONDUIT)
  input  logic                              raw_start,
  input  logic [11:0]                       raw_width,
  input  logic [11:0]                       raw_lines,
  input  logic                              raw_valid,
  input  logic [11:0]                       raw_data,
  input  logic                              raw_done,

  // clean (CONDUIT)
  output logic                              clean_valid,
  output logic [11:0]                       clean_data,
  output logic                              clean_sof,
  output logic                              clean_eol,
  output logic                              clean_done
);


  // Internal register signals
  regs_sw2hw_t regs_sw2hw;
  regs_hw2sw_t regs_hw2sw;

  ////////////////////////////////////////////////////////////////////////////
  // Bus Wrapper Instance
  ////////////////////////////////////////////////////////////////////////////
  temporal_denoise_avmm u_avmm (
    .clk (clk),
    .rst (rst),
    .avs_address   (avs_address),
    .avs_read      (avs_read),
    .avs_write     (avs_write),
    .avs_byteenable(avs_byteenable),
    .avs_writedata (avs_writedata),
    .avs_readdata  (avs_readdata),
    .regs_out (regs_sw2hw),
    .regs_in  (regs_hw2sw)
  );

  ////////////////////////////////////////////////////////////////////////////
  // Core Logic Instance
  ////////////////////////////////////////////////////////////////////////////
  temporal_denoise_core #(
    .G_MAX_WIDTH(G_MAX_WIDTH)
  ) u_core (
    .clk (clk),
    .rst (rst),
    .pix_clk (pix_clk),
    .regs_in  (regs_sw2hw),
    .regs_out (regs_hw2sw),

    // average_in
    .avr_address   (avr_address),
    .avr_read      (avr_read),
    .avr_readdata  (avr_readdata),
    .avr_readdatavalid(avr_readdatavalid),
    .avr_waitrequest(avr_waitrequest),
    .avr_burstcount(avr_burstcount),

    // average_out
    .avw_address   (avw_address),
    .avw_write     (avw_write),
    .avw_byteenable(avw_byteenable),
    .avw_writedata (avw_writedata),
    .avw_writeresponsevalid(avw_writeresponsevalid),
    .avw_waitrequest(avw_waitrequest),
    .avw_response  (avw_response),
    .avw_burstcount(avw_burstcount),

    // raw
    .raw_start     (raw_start),
    .raw_width     (raw_width),
    .raw_lines     (raw_lines),
    .raw_valid     (raw_valid),
    .raw_data      (raw_data),
    .raw_done      (raw_done),

    // clean
    .clean_valid   (clean_valid),
    .clean_data    (clean_data),
    .clean_sof     (clean_sof),
    .clean_eol     (clean_eol),
    .clean_done    (clean_done)
  );

endmodule : temporal_denoise
