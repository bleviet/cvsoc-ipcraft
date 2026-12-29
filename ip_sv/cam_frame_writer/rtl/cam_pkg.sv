////////////////////////////////////////////////////////////////////////////////
// cam_pkg: the SystemVerilog variant of ip/cam_frame_writer/rtl/cam_pkg.vhd.
//
// Shared by the blocks of the pixel clock domain and cam_frame_writer: the words that
// isp_pack sends through async_fifo, and the 5x5 neighbourhood of isp_window. The
// VHDL file describes each bit.
////////////////////////////////////////////////////////////////////////////////

package cam_pkg;
  localparam int CAP_WORD_WIDTH = 68;

  // [67:66] of a word
  localparam logic [1:0] TAG_PIXELS  = 2'b00;  // 8 bytes of image data
  localparam logic [1:0] TAG_SOF     = 2'b01;  // the same, the first word of a frame
  localparam logic [1:0] TAG_TRAILER = 2'b10;  // end of the frame
  localparam logic [1:0] TAG_FILL    = 2'b11;  // behind a trailer, with the statistics
  localparam int FILL_WORDS = 15;

  // Flags of a trailer
  localparam int FLAG_OVERFLOW  = 64;
  localparam int FLAG_IRREGULAR = 65;

  localparam int STAT_WORDS = 8;  // fill words that carry statistics
  typedef logic [STAT_WORDS-1:0][63:0] stat_array_t;

  // A pixel inside the ISP: bit 12 = the sensor value was saturated,
  // [11:0] = the value after black level and white balance.
  typedef logic [12:0] isp_px_t;

  // 5x5 neighbourhood: taps[5 * row + column], row 0 on top, column 0 on the left,
  // the centre pixel at (2, 2).
  typedef logic [24:0][12:0] taps_t;

  // Output formats (ISP_CTRL[1:0])
  localparam logic [1:0] FMT_RAW  = 2'b00;  // sensor Bayer, 8 bit
  localparam logic [1:0] FMT_RGB  = 2'b01;  // RGB8
  localparam logic [1:0] FMT_MONO = 2'b10;  // Mono8 (luma)

  // The taps of d5m_sampler after reset: every line uses the same sample, in the
  // middle of the range.
  localparam logic [55:0] TAPS_RESET = 56'h55555555555555;
endpackage : cam_pkg
