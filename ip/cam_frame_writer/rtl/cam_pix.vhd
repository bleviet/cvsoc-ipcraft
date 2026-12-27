library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cam_pkg.all;

--------------------------------------------------------------------------------
-- cam_pix — everything in the 96 MHz pixel clock domain: sensor capture and
-- the image signal processor (ISP).
--
--   d5m_sampler   samples the sensor bus (sample_clk)       14 lines
--   d5m_capture   frames, lines, trim                       12-bit Bayer
--        |
--   raw_* --> temporal_denoise (a core of its own) --> clean_*
--        |
--        +--------------------------------------------+     (FMT_RAW: the top
--        |                                            |      8 bits, untouched)
--   isp_columns   subtract the column correction and  |
--                 `black`, clamp at 0                 |
--   linear_* --> sensor_correction --> flat_*         |
--   white balance x gain_r / gain_g / gain_b (/256)   |
--        |                                            |
--   isp_window    5x5 neighbourhood ---- isp_stats    |
--        |                               (AE/AWB sums)|
--   isp_demosaic  Malvar-He-Cutler       RGB, 12 bit  |
--   isp_ccm       3x3 colour matrix                   |
--   isp_bin       1x1, 2x2 or 4x4 average             |
--   rgb_* --> image_enhance --> graded_*              |
--   gamma         table 12 -> 8 bit per channel       |
--   luma          Y = (77 R + 150 G + 29 B) / 256     |
--        |                                            |
--   isp_pack  <---------------------------------------+
--        |        RGB8 (3 bytes), Mono8 or raw Bayer8 -> 64-bit words,
--        v        trailer and statistics
--   async_fifo (in cam_frame_writer)
--
-- Every stage is a fixed pipeline without back-pressure: one pixel per clock
-- at most, flags `valid`, `sof` (first pixel of the frame) and `eol` (last
-- pixel of a line) travelling with the data.
--
-- Configuration comes from the fabric clock domain:
--   quasi-static (sampled at each frame start): enable, div, trim, max_width,
--     max_lines (the size the sensor sends, before binning), fmt, bin
--   black, gains, col_scale, matrix: taken over together when `commit` toggles, and used
--     from the next frame start, so a frame never mixes two settings. They
--     must be stable when `commit` toggles and for 4 cycles after. The last lines of a
--     frame can still be on their way when the next one starts. So gains and matrix
--     change when the first pixel of the frame reaches them.
--   gamma table, column correction: written through their own ports in the
--     fabric clock domain (dual-clock RAMs); a change is visible at once.
--------------------------------------------------------------------------------
entity cam_pix is
  port (
    clk       : in  std_logic;                       -- 96 MHz
    sample_clk : in std_logic;                       -- 96 MHz, phase set by camd

    -- sensor pins
    d         : in  std_logic_vector(11 downto 0);
    fval      : in  std_logic;
    lval      : in  std_logic;
    pixclk    : in  std_logic;

    -- configuration (fabric clock domain)
    enable    : in  std_logic;
    div       : in  std_logic_vector(1 downto 0);
    taps      : in  std_logic_vector(55 downto 0);
    period    : in  std_logic_vector(3 downto 0);
    trim      : in  std_logic;
    max_width : in  unsigned(11 downto 0);
    max_lines : in  unsigned(11 downto 0);
    fmt       : in  std_logic_vector(1 downto 0);
    bin       : in  std_logic_vector(1 downto 0);
    black     : in  unsigned(11 downto 0);
    gain_r    : in  unsigned(11 downto 0);
    gain_g    : in  unsigned(11 downto 0);
    gain_b    : in  unsigned(11 downto 0);
    col_scale_r : in unsigned(11 downto 0);
    col_scale_g : in unsigned(11 downto 0);
    col_scale_b : in unsigned(11 downto 0);
    matrix    : in  std_logic_vector(116 downto 0);
    commit    : in  std_logic;

    tab_clk   : in  std_logic;
    gam_we    : in  std_logic;
    gam_addr  : in  unsigned(11 downto 0);
    gam_data  : in  std_logic_vector(7 downto 0);
    col_we    : in  std_logic;
    col_addr  : in  unsigned(12 downto 0);
    col_data  : in  std_logic_vector(9 downto 0);

    -- The noise reduction between capture and ISP: a frame starts with raw_start,
    -- the pixels come back some lines later, clean_done after the last one
    raw_start   : out std_logic;
    raw_width   : out std_logic_vector(11 downto 0);
    raw_lines   : out std_logic_vector(11 downto 0);
    raw_valid   : out std_logic;
    raw_data    : out std_logic_vector(11 downto 0);
    raw_done    : out std_logic;
    clean_valid : in  std_logic;
    clean_data  : in  std_logic_vector(11 downto 0);
    clean_sof   : in  std_logic;
    clean_eol   : in  std_logic;
    clean_done  : in  std_logic;

    -- The corrections between black level and white balance
    linear_width : out std_logic_vector(11 downto 0);
    linear_lines : out std_logic_vector(11 downto 0);
    linear_valid : out std_logic;
    linear_sof   : out std_logic;
    linear_sat   : out std_logic;
    linear_data  : out std_logic_vector(11 downto 0);
    linear_done  : out std_logic;
    flat_valid   : in  std_logic;
    flat_sof     : in  std_logic;
    flat_sat     : in  std_logic;
    flat_xodd    : in  std_logic;
    flat_yodd    : in  std_logic;
    flat_data    : in  std_logic_vector(11 downto 0);
    flat_done    : in  std_logic;

    -- Sharpening, tone mapping and colors between binning and gamma table
    rgb_width    : out std_logic_vector(11 downto 0);
    rgb_lines    : out std_logic_vector(11 downto 0);
    rgb_valid    : out std_logic;
    rgb_sof      : out std_logic;
    rgb_eol      : out std_logic;
    rgb_r        : out std_logic_vector(11 downto 0);
    rgb_g        : out std_logic_vector(11 downto 0);
    rgb_b        : out std_logic_vector(11 downto 0);
    rgb_done     : out std_logic;
    graded_valid : in  std_logic;
    graded_sof   : in  std_logic;
    graded_eol   : in  std_logic;
    graded_r     : in  std_logic_vector(11 downto 0);
    graded_g     : in  std_logic_vector(11 downto 0);
    graded_b     : in  std_logic_vector(11 downto 0);
    graded_done  : in  std_logic;

    -- to async_fifo
    wr_en     : out std_logic;
    wr_data   : out std_logic_vector(CAP_WORD_WIDTH - 1 downto 0);
    wr_full   : in  std_logic
  );
end entity cam_pix;

architecture rtl of cam_pix is

  constant UNIT_MATRIX : std_logic_vector(116 downto 0) :=
    std_logic_vector(to_signed(1024, 13)) & x"000000000" & "000" &
    std_logic_vector(to_signed(1024, 13)) & x"000000000" & "000" &
    std_logic_vector(to_signed(1024, 13));

  -- Capture
  signal frame_start : std_logic;
  signal f_width     : unsigned(11 downto 0);
  signal f_lines     : unsigned(11 downto 0);
  signal st_lines, st_last_px : std_logic_vector(11 downto 0);
  signal st_line_period       : std_logic_vector(15 downto 0);
  signal st_irregular         : std_logic;
  signal st_bits              : std_logic_vector(95 downto 0);
  signal st_pixclk            : std_logic_vector(1 downto 0);

  -- Configuration in this domain
  signal c_s1, c_s2, c_s3 : std_logic := '0';
  signal sh_black, w_black   : unsigned(11 downto 0) := (others => '0');
  signal sh_gain_r, w_gain_r : unsigned(11 downto 0) := to_unsigned(256, 12);
  signal sh_gain_g, w_gain_g : unsigned(11 downto 0) := to_unsigned(256, 12);
  signal sh_gain_b, w_gain_b : unsigned(11 downto 0) := to_unsigned(256, 12);
  signal sh_scale_r, w_scale_r : unsigned(11 downto 0) := (others => '0');
  signal sh_scale_g, w_scale_g : unsigned(11 downto 0) := (others => '0');
  signal sh_scale_b, w_scale_b : unsigned(11 downto 0) := (others => '0');
  signal sh_matrix, w_matrix : std_logic_vector(116 downto 0) := UNIT_MATRIX;
  -- The same where they are used
  signal u_gain_r, u_gain_g, u_gain_b : unsigned(11 downto 0) := to_unsigned(256, 12);
  signal u_matrix : std_logic_vector(116 downto 0) := UNIT_MATRIX;
  signal fmt_f : std_logic_vector(1 downto 0) := (others => '0');
  signal bin_f : std_logic_vector(1 downto 0) := (others => '0');

  attribute altera_attribute : string;
  attribute altera_attribute of c_s1 : signal is
    "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS";

  -- White balance, after isp_columns has subtracted the black level
  signal co_valid, co_sof, co_sat : std_logic;
  signal co_data : unsigned(11 downto 0);
  signal fl_valid, fl_sof, fl_sat, fl_xodd, fl_yodd : std_logic := '0';
  signal fl_data : unsigned(11 downto 0) := (others => '0');
  signal b1_valid, b1_sof, b1_sat : std_logic := '0';
  signal b1_v, b1_gain : unsigned(11 downto 0) := (others => '0');
  signal b2_valid, b2_sof, b2_sat : std_logic := '0';
  signal b2_prod : unsigned(23 downto 0) := (others => '0');
  signal b3_valid, b3_sof : std_logic := '0';
  signal b3_data : isp_px_t := (others => '0');

  -- Stages
  signal win_valid, win_sof, win_eol, win_xodd, win_yodd, win_busy : std_logic;
  signal win_taps : taps_t;
  signal dm_valid, dm_sof, dm_eol : std_logic;
  signal dm_r, dm_g, dm_b : unsigned(11 downto 0);
  signal cc_valid, cc_sof, cc_eol : std_logic;
  signal cc_r, cc_g, cc_b : unsigned(11 downto 0);
  signal bn_valid, bn_sof, bn_eol : std_logic;
  signal bn_r, bn_g, bn_b : unsigned(11 downto 0);
  signal bd_valid, bd_sof, bd_eol : std_logic := '0';
  signal bd_r, bd_g, bd_b : unsigned(11 downto 0) := (others => '0');
  signal g1_valid, g1_sof, g1_eol : std_logic := '0';
  signal gq_r, gq_g, gq_b : std_logic_vector(7 downto 0);
  signal g2_valid, g2_sof, g2_eol : std_logic := '0';
  signal g2_rgb : std_logic_vector(23 downto 0) := (others => '0');
  signal g2_y   : std_logic_vector(7 downto 0) := (others => '0');

  -- The statistics are complete and the last RGB pixel has left
  signal flat_pend : std_logic := '0';
  signal idle      : unsigned(4 downto 0) := (others => '0');
  signal rgb_end   : std_logic := '0';
  signal pk_done   : std_logic;

  signal pk_valid, pk_sof, pk_eol, pk_three : std_logic := '0';
  signal pk_bytes : std_logic_vector(23 downto 0) := (others => '0');

  signal s_valid, s_lval, s_fval : std_logic;
  signal s_d                     : std_logic_vector(11 downto 0);

  signal stats       : stat_array_t;

begin

  sampler_inst : entity work.d5m_sampler
    port map (
      clk => sample_clk, d => d, lval => lval, fval => fval, taps => taps,
      period => period,
      rd_clk => clk, rd_valid => s_valid, rd_d => s_d, rd_lval => s_lval, rd_fval => s_fval
    );

  capture_inst : entity work.d5m_capture
    port map (
      clk => clk, valid => s_valid, d => s_d, fval => s_fval, lval => s_lval,
      pixclk => pixclk,
      enable => enable, div => div, trim => trim,
      max_width => max_width, max_lines => max_lines,
      px_valid => raw_valid, px_data => raw_data, px_sof => open, px_eol => open,
      frame_start => frame_start, frame_done => raw_done,
      frame_width => f_width, frame_lines => f_lines,
      st_lines => st_lines, st_last_px => st_last_px,
      st_line_period => st_line_period, st_irregular => st_irregular,
      st_bits => st_bits, st_pixclk => st_pixclk
    );

  raw_start <= frame_start;
  raw_width <= std_logic_vector(f_width);
  raw_lines <= std_logic_vector(f_lines);

  process (clk)
    variable rnd  : unsigned(24 downto 0);
    variable y16  : unsigned(15 downto 0);
  begin
    if rising_edge(clk) then
      -- ── Configuration ───────────────────────────────────────────────
      c_s1 <= commit;
      c_s2 <= c_s1;
      c_s3 <= c_s2;
      if c_s2 /= c_s3 then
        sh_black  <= black;
        sh_gain_r <= gain_r;
        sh_gain_g <= gain_g;
        sh_gain_b <= gain_b;
        sh_scale_r <= col_scale_r;
        sh_scale_g <= col_scale_g;
        sh_scale_b <= col_scale_b;
        sh_matrix <= matrix;
      end if;
      if frame_start = '1' then
        w_black  <= sh_black;
        w_gain_r <= sh_gain_r;
        w_gain_g <= sh_gain_g;
        w_gain_b <= sh_gain_b;
        w_scale_r <= sh_scale_r;
        w_scale_g <= sh_scale_g;
        w_scale_b <= sh_scale_b;
        w_matrix <= sh_matrix;
        fmt_f    <= fmt;
        bin_f    <= bin;
      end if;

      -- ── White balance ───────────────────────────────────────────────
      fl_valid <= flat_valid;
      fl_sof   <= flat_sof;
      fl_sat   <= flat_sat;
      fl_xodd  <= flat_xodd;
      fl_yodd  <= flat_yodd;
      fl_data  <= unsigned(flat_data);
      if flat_valid = '1' and flat_sof = '1' then
        u_gain_r <= w_gain_r;
        u_gain_g <= w_gain_g;
        u_gain_b <= w_gain_b;
      end if;
      if win_valid = '1' and win_sof = '1' then
        u_matrix <= w_matrix;
      end if;

      b1_valid <= fl_valid;
      b1_sof   <= fl_sof;
      b1_sat   <= fl_sat;
      b1_v     <= fl_data;
      if fl_xodd = fl_yodd then
        b1_gain <= u_gain_g;
      elsif fl_yodd = '0' then
        b1_gain <= u_gain_r;
      else
        b1_gain <= u_gain_b;
      end if;

      b2_prod  <= b1_v * b1_gain;
      b2_valid <= b1_valid;
      b2_sof   <= b1_sof;
      b2_sat   <= b1_sat;

      rnd := ('0' & b2_prod) + 128;
      if rnd(24 downto 20) /= 0 then
        b3_data <= b2_sat & x"FFF";
      else
        b3_data <= b2_sat & std_logic_vector(rnd(19 downto 8));
      end if;
      b3_valid <= b2_valid;
      b3_sof   <= b2_sof;

      -- ── End of the RGB image: 31 cycles without a pixel ─────────────
      rgb_end <= '0';
      if flat_done = '1' then
        flat_pend <= '1';
        idle      <= (others => '0');
      elsif win_busy = '1' or win_valid = '1' or bn_valid = '1' then
        idle      <= (others => '0');
      elsif flat_pend = '1' and idle = 31 then
        flat_pend <= '0';
        rgb_end   <= '1';
      else
        idle      <= idle + 1;
      end if;

      -- ── Gamma table (read in the RAMs below), then luma ─────────────
      -- One more register before the gamma tables: their address registers
      -- sit inside the RAM blocks, too far for the last stage of image_enhance.
      bd_valid <= graded_valid;
      bd_sof   <= graded_sof;
      bd_eol   <= graded_eol;
      bd_r     <= unsigned(graded_r);
      bd_g     <= unsigned(graded_g);
      bd_b     <= unsigned(graded_b);

      g1_valid <= bd_valid;
      g1_sof   <= bd_sof;
      g1_eol   <= bd_eol;

      y16 := to_unsigned(77, 8) * unsigned(gq_r) + to_unsigned(150, 8) * unsigned(gq_g) +
             to_unsigned(29, 8) * unsigned(gq_b) + 128;
      g2_y     <= std_logic_vector(y16(15 downto 8));
      g2_rgb   <= gq_b & gq_g & gq_r;
      g2_valid <= g1_valid;
      g2_sof   <= g1_sof;
      g2_eol   <= g1_eol;

      -- ── Output format ───────────────────────────────────────────────
      pk_three <= '0';
      if fmt_f = FMT_RAW then
        pk_valid <= clean_valid;
        pk_sof   <= clean_sof;
        pk_eol   <= clean_eol;
        pk_bytes <= x"0000" & clean_data(11 downto 4);
      else
        pk_valid <= g2_valid;
        pk_sof   <= g2_sof;
        pk_eol   <= g2_eol;
        if fmt_f = FMT_RGB then
          pk_three <= '1';
          pk_bytes <= g2_rgb;
        else
          pk_bytes <= x"0000" & g2_y;
        end if;
      end if;
    end if;
  end process;

  columns_inst : entity work.isp_columns
    port map (
      clk => clk, black => w_black,
      scale_r => w_scale_r, scale_g => w_scale_g, scale_b => w_scale_b,
      tab_clk => tab_clk, tab_we => col_we, tab_addr => col_addr, tab_data => col_data,
      in_valid => clean_valid, in_sof => clean_sof, in_eol => clean_eol,
      in_data => clean_data,
      out_valid => co_valid, out_sof => co_sof, out_sat => co_sat,
      out_xodd => open, out_yodd => open, out_data => co_data
    );

  linear_width <= std_logic_vector(f_width);
  linear_lines <= std_logic_vector(f_lines);
  linear_valid <= co_valid;
  linear_sof   <= co_sof;
  linear_sat   <= co_sat;
  linear_data  <= std_logic_vector(co_data);
  linear_done  <= clean_done;

  window_inst : entity work.isp_window
    port map (
      clk => clk, width => f_width, height => f_lines,
      in_valid => b3_valid, in_sof => b3_sof, in_data => b3_data,
      out_valid => win_valid, out_sof => win_sof, out_eol => win_eol,
      out_xodd => win_xodd, out_yodd => win_yodd, out_taps => win_taps,
      busy => win_busy
    );

  stats_inst : entity work.isp_stats
    port map (
      clk => clk, in_valid => win_valid, in_sof => win_sof,
      in_xodd => win_xodd, in_yodd => win_yodd, in_taps => win_taps,
      latch => rgb_end, stats => stats
    );

  demosaic_inst : entity work.isp_demosaic
    port map (
      clk => clk, in_valid => win_valid, in_sof => win_sof, in_eol => win_eol,
      in_xodd => win_xodd, in_yodd => win_yodd, in_taps => win_taps,
      out_valid => dm_valid, out_sof => dm_sof, out_eol => dm_eol,
      out_r => dm_r, out_g => dm_g, out_b => dm_b
    );

  ccm_inst : entity work.isp_ccm
    port map (
      clk => clk, matrix => u_matrix,
      in_valid => dm_valid, in_sof => dm_sof, in_eol => dm_eol,
      in_r => dm_r, in_g => dm_g, in_b => dm_b,
      out_valid => cc_valid, out_sof => cc_sof, out_eol => cc_eol,
      out_r => cc_r, out_g => cc_g, out_b => cc_b
    );

  bin_inst : entity work.isp_bin
    port map (
      clk => clk, log2 => bin_f,
      in_valid => cc_valid, in_sof => cc_sof, in_eol => cc_eol,
      in_r => cc_r, in_g => cc_g, in_b => cc_b,
      out_valid => bn_valid, out_sof => bn_sof, out_eol => bn_eol,
      out_r => bn_r, out_g => bn_g, out_b => bn_b
    );

  rgb_width <= std_logic_vector(shift_right(f_width, to_integer(unsigned(bin_f))));
  rgb_lines <= std_logic_vector(shift_right(f_lines, to_integer(unsigned(bin_f))));
  rgb_valid <= bn_valid;
  rgb_sof   <= bn_sof;
  rgb_eol   <= bn_eol;
  rgb_r     <= std_logic_vector(bn_r);
  rgb_g     <= std_logic_vector(bn_g);
  rgb_b     <= std_logic_vector(bn_b);
  rgb_done  <= rgb_end;

  gamma_r : entity work.isp_ram
    generic map (WIDTH => 8, ADDR_WIDTH => 12)
    port map (tab_clk, gam_we, gam_addr, gam_data, clk, bd_r, gq_r);
  gamma_g : entity work.isp_ram
    generic map (WIDTH => 8, ADDR_WIDTH => 12)
    port map (tab_clk, gam_we, gam_addr, gam_data, clk, bd_g, gq_g);
  gamma_b : entity work.isp_ram
    generic map (WIDTH => 8, ADDR_WIDTH => 12)
    port map (tab_clk, gam_we, gam_addr, gam_data, clk, bd_b, gq_b);

  -- Raw pixels are here long before the statistics, so the frame ends with those. The
  -- other formats end with the last pixel.
  pk_done <= rgb_end when fmt_f = FMT_RAW else graded_done;

  pack_inst : entity work.isp_pack
    port map (
      clk => clk,
      in_valid => pk_valid, in_sof => pk_sof, in_eol => pk_eol,
      in_three => pk_three, in_bytes => pk_bytes,
      frame_done => pk_done,
      st_lines => st_lines, st_last_px => st_last_px,
      st_line_period => st_line_period, st_irregular => st_irregular,
      st_bits => st_bits, st_pixclk => st_pixclk,
      stats => stats,
      wr_en => wr_en, wr_data => wr_data, wr_full => wr_full
    );

end architecture rtl;
