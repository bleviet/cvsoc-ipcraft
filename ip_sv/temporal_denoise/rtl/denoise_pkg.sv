////////////////////////////////////////////////////////////////////////////////
// denoise_pkg: the SystemVerilog variant of ip/temporal_denoise/rtl/denoise_pkg.vhd.
//
// What the blocks of temporal_denoise share: sizes and tables. The picture is divided
// into blocks of 5 x 4 pixels. A word of the memory holds one line of a block:
//
//   [59:0]   5 pixels of the average, 12 bits each, the left one in [11:0]
//   [63:60]  how many frames are in this average, 1 to 15
//
// A line starts with a new word, so its last word may have unused pixels.
////////////////////////////////////////////////////////////////////////////////

package denoise_pkg;
  localparam int BLOCK = 5;             // pixels of a line in a block
  localparam int ROWS  = 4;             // lines in a block
  localparam int BURST = 16;            // words per burst, 128 bytes

  typedef logic [31:0][6:0] spread_t;
  typedef logic [31:0][10:0] unspread_t;
  typedef logic [255:0][12:0] shares_t;

  // Rounded: the smallest r with r * (r + 1) >= value, as (r + 1/2)**2 = r * (r + 1) + 1/4
  function automatic int sqrt_of(int value);
    int r;
    r = 0;
    for (int k = 0; k < 128; k++) if ((k + 1) * k < value) r = k + 1;
    return r;
  endfunction

  // How much larger a change is than the noise of one frame, in 1/64, because the
  // average of n frames has noise too: sqrt(1 + 1/n). An average that is full forgets,
  // which makes it worth 2 * strength - 1 frames.
  function automatic spread_t spread_table();
    spread_t t;
    for (int n = 0; n < 32; n++) t[n] = 7'(sqrt_of(4096 + (n == 0 ? 4096 : 4096 / n)));
    return t;
  endfunction

  // 2**16 / (40 * spread) for the sum of 20 changes: bins of 2 steps per pixel
  function automatic unspread_t unspread_table();
    spread_t s;
    unspread_t t;
    s = spread_table();
    for (int n = 0; n < 32; n++)
      t[n] = 11'((65536 * 64 / 40 + int'(s[n]) / 2) / int'(s[n]));
    return t;
  endfunction

  // [8:0]   the part of the new frame in 1/256
  // [12:9]  the frames that the result is worth
  // for {frames, motion}. frames: in the average with the new one, 1 to 15. motion: 0
  // (still) to 8.
  function automatic shares_t share_table();
    shares_t t;
    int f, part;
    t = '0;
    for (int n = 0; n < 16; n++) begin
      for (int m = 0; m < 9; m++) begin
        // share = 1/f + (1 - 1/f) * m/8 = (8 + (f - 1) * m) / (8 * f)
        f    = n > 1 ? n : 1;
        part = 8 + (f - 1) * m;
        t[16*n+m] = {4'((16 * f + part) / (2 * part)),          // 1 / share, rounded
                     9'((256 * part + 4 * f) / (8 * f))};
      end
    end
    return t;
  endfunction

  // A change is motion from 1.5 times the noise on, and nothing but motion from 2.3
  // times on. These are the 8 steps between the two, in 1/16.
  localparam logic [7:0][5:0] MOTION =
    {6'd36, 6'd34, 6'd33, 6'd31, 6'd29, 6'd28, 6'd26, 6'd25};
endpackage : denoise_pkg
