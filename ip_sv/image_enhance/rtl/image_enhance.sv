////////////////////////////////////////////////////////////////////////////////
// Module: image_enhance
// Description: Improves the look of a camera image. Sharpening, local tone mapping and a 3D color table. Also measures histograms and tiles.
// From IPCraft's top level, which does not pass the second clock on to the core. So
// this file is `managed: false`: change it here if an interface changes.
////////////////////////////////////////////////////////////////////////////////
`timescale 1ns / 1ps


module image_enhance import image_enhance_pkg::*; (
  // Clock and reset
  input  logic clk,
  input  logic rst,
  input  logic pix_clk,

  // csr (SLAVE)
  input  logic [4:0]                        avs_address,
  input  logic                              avs_read,
  input  logic                              avs_write,
  input  logic [3:0]                        avs_byteenable,
  input  logic [31:0]                       avs_writedata,
  output logic [31:0]                       avs_readdata,

  // rgb (CONDUIT)
  input  logic [11:0]                       rgb_width,
  input  logic [11:0]                       rgb_lines,
  input  logic                              rgb_valid,
  input  logic                              rgb_sof,
  input  logic                              rgb_eol,
  input  logic [11:0]                       rgb_r,
  input  logic [11:0]                       rgb_g,
  input  logic [11:0]                       rgb_b,
  input  logic                              rgb_done,

  // graded (CONDUIT)
  output logic                              graded_valid,
  output logic                              graded_sof,
  output logic                              graded_eol,
  output logic [11:0]                       graded_r,
  output logic [11:0]                       graded_g,
  output logic [11:0]                       graded_b,
  output logic                              graded_done
);


  // Internal register signals
  regs_sw2hw_t regs_sw2hw;
  regs_hw2sw_t regs_hw2sw;

  ////////////////////////////////////////////////////////////////////////////
  // Bus Wrapper Instance
  ////////////////////////////////////////////////////////////////////////////
  image_enhance_avmm u_avmm (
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
  image_enhance_core u_core (
    .clk (clk),
    .rst (rst),
    .pix_clk (pix_clk),
    .regs_in  (regs_sw2hw),
    .regs_out (regs_hw2sw),

    // rgb
    .rgb_width     (rgb_width),
    .rgb_lines     (rgb_lines),
    .rgb_valid     (rgb_valid),
    .rgb_sof       (rgb_sof),
    .rgb_eol       (rgb_eol),
    .rgb_r         (rgb_r),
    .rgb_g         (rgb_g),
    .rgb_b         (rgb_b),
    .rgb_done      (rgb_done),

    // graded
    .graded_valid  (graded_valid),
    .graded_sof    (graded_sof),
    .graded_eol    (graded_eol),
    .graded_r      (graded_r),
    .graded_g      (graded_g),
    .graded_b      (graded_b),
    .graded_done   (graded_done)
  );

endmodule : image_enhance
