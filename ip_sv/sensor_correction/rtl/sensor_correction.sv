////////////////////////////////////////////////////////////////////////////////
// Module: sensor_correction
// Description: Corrects defect pixels and the vignetting of the lens in the raw image of a camera, and measures zones for the white balance.
// From IPCraft's top level, which does not pass the second clock on to the core. So
// this file is `managed: false`: change it here if an interface changes.
////////////////////////////////////////////////////////////////////////////////
`timescale 1ns / 1ps


module sensor_correction import sensor_correction_pkg::*; (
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

  // linear (CONDUIT)
  input  logic [11:0]                       linear_width,
  input  logic [11:0]                       linear_lines,
  input  logic                              linear_valid,
  input  logic                              linear_sof,
  input  logic                              linear_sat,
  input  logic [11:0]                       linear_data,
  input  logic                              linear_done,

  // flat (CONDUIT)
  output logic                              flat_valid,
  output logic                              flat_sof,
  output logic                              flat_sat,
  output logic                              flat_xodd,
  output logic                              flat_yodd,
  output logic [11:0]                       flat_data,
  output logic                              flat_done
);


  // Internal register signals
  regs_sw2hw_t regs_sw2hw;
  regs_hw2sw_t regs_hw2sw;

  ////////////////////////////////////////////////////////////////////////////
  // Bus Wrapper Instance
  ////////////////////////////////////////////////////////////////////////////
  sensor_correction_avmm u_avmm (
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
  sensor_correction_core u_core (
    .clk (clk),
    .rst (rst),
    .pix_clk (pix_clk),
    .regs_in  (regs_sw2hw),
    .regs_out (regs_hw2sw),

    // linear
    .linear_width  (linear_width),
    .linear_lines  (linear_lines),
    .linear_valid  (linear_valid),
    .linear_sof    (linear_sof),
    .linear_sat    (linear_sat),
    .linear_data   (linear_data),
    .linear_done   (linear_done),

    // flat
    .flat_valid    (flat_valid),
    .flat_sof      (flat_sof),
    .flat_sat      (flat_sat),
    .flat_xodd     (flat_xodd),
    .flat_yodd     (flat_yodd),
    .flat_data     (flat_data),
    .flat_done     (flat_done)
  );

endmodule : sensor_correction
