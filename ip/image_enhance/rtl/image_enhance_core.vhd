--------------------------------------------------------------------------------
-- image_enhance_core: the hand-written part of image_enhance.
--
--   rgb ---> sharpen ---> x mesh_gain ---> color_lut ---> graded      pix_clk
--      |                       |
--   histograms             tile_means  --> registers                  clk
--
-- Every pixel passes, also when all steps are off: 2 lines and some cycles later.
-- `graded_done` follows the last pixel of a frame.
--
-- Settings cross to pix_clk with a toggle (COMMIT) and are used from the next frame
-- on. Results cross with a toggle once per frame, and stand still until the next.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.image_enhance_pkg.all;
use work.mesh_gain_pkg.all;

entity image_enhance_core is
  port (
    -- Clock and reset
    clk     : in std_logic;
    rst     : in std_logic;
    pix_clk : in std_logic;

    -- Register interface (record-based)
    regs_in  : in  t_regs_sw2hw; -- SW-writable registers (from bus wrapper)
    regs_out : out t_regs_hw2sw; -- HW status and event pulses (to bus wrapper)

    -- rgb (CONDUIT)
    rgb_width : in  std_logic_vector(11 downto 0);
    rgb_lines : in  std_logic_vector(11 downto 0);
    rgb_valid : in  std_logic;
    rgb_sof   : in  std_logic;
    rgb_eol   : in  std_logic;
    rgb_r     : in  std_logic_vector(11 downto 0);
    rgb_g     : in  std_logic_vector(11 downto 0);
    rgb_b     : in  std_logic_vector(11 downto 0);
    rgb_done  : in  std_logic;

    -- graded (CONDUIT)
    graded_valid : out std_logic;
    graded_sof   : out std_logic;
    graded_eol   : out std_logic;
    graded_r     : out std_logic_vector(11 downto 0);
    graded_g     : out std_logic_vector(11 downto 0);
    graded_b     : out std_logic_vector(11 downto 0);
    graded_done  : out std_logic
  );
end entity image_enhance_core;

architecture rtl of image_enhance_core is

  constant QUIET : positive := 63;                   -- longer than all pipelines here

  type config_t is record
    tone, tone_bank, lut  : std_logic;
    amount, limit, slope  : unsigned(7 downto 0);
    offset                : unsigned(11 downto 0);
    step_x, step_y        : unsigned(15 downto 0);
    x_first, x_last, y_first, y_last : unsigned(11 downto 0);
  end record;
  constant CONFIG_OFF : config_t := (
    tone | tone_bank | lut => '0', step_x | step_y => (others => '0'),
    others => (others => '0'));

  subtype rgb_t is std_logic_vector(35 downto 0);    -- B, G, R
  type px_t is record
    valid, sof, eol : std_logic;
    rgb  : rgb_t;
  end record;
  constant PX_NONE : px_t := (rgb => (others => '0'), others => '0');
  type px_array_t is array (natural range <>) of px_t;
  type products_t is array (0 to 2) of unsigned(27 downto 0);

  -- ── clk ───────────────────────────────────────────────────────────────
  signal commit_tgl : std_logic := '0';
  signal done_s     : std_logic_vector(2 downto 0) := "000";
  signal frames     : unsigned(31 downto 0) := (others => '0');
  signal rd_bank    : std_logic := '0';
  signal bins_image, bins_window : std_logic_vector(22 downto 0);
  signal rd_tile    : unsigned(7 downto 0);
  signal node_data  : rgb_t;

  -- ── pix_clk ───────────────────────────────────────────────────────────
  signal commit_s   : std_logic_vector(2 downto 0) := "000";
  signal shadow, cfg : config_t := CONFIG_OFF;
  signal width, lines : unsigned(11 downto 0) := to_unsigned(4, 12);
  signal i          : px_t := PX_NONE;               -- the input
  signal i2_valid, i2_sof, i2_eol : std_logic := '0';
  signal luma       : unsigned(11 downto 0);

  signal s          : px_t;                          -- sharpened
  signal s_luma     : unsigned(11 downto 0) := (others => '0');
  signal busy       : std_logic;
  signal cell_x, cell_y : unsigned(3 downto 0);
  signal tile       : unsigned(7 downto 0);
  signal gain       : unsigned(15 downto 0);
  signal p          : px_array_t(1 to MESH_LATENCY + 2) := (others => PX_NONE);
  signal product    : products_t := (others => (others => '0'));
  signal l          : px_t;                          -- after the table

  signal pending    : std_logic := '0';
  signal idle       : natural range 0 to QUIET := 0;
  signal done       : std_logic := '0';
  signal done_tgl   : std_logic := '0';
  signal bank       : std_logic;
  signal last_bank  : std_logic := '0';

  attribute altera_attribute : string;
  attribute altera_attribute of done_s : signal is
    "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS";
  attribute altera_attribute of commit_s : signal is
    "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS";

begin

  -- ── Registers ─────────────────────────────────────────────────────────
  -- These bits are 1 for one cycle: cleared later, the clear would meet the next write.
  regs_out.ctrl_clear.commit_clear    <= regs_in.ctrl.commit;
  regs_out.mesh_clear.write_clear     <= regs_in.mesh.write;
  regs_out.shaper_clear.write_clear   <= regs_in.shaper.write;
  regs_out.lut_node_clear.write_clear <= regs_in.lut_node.write;
  regs_out.frames.count               <= std_logic_vector(frames);

  p_registers : process (clk)
  begin
    if rising_edge(clk) then
      if regs_in.ctrl.commit = '1' then
        commit_tgl <= not commit_tgl;
      end if;

      done_s <= done_s(1 downto 0) & done_tgl;
      if done_s(2) /= done_s(1) then
        frames  <= frames + 1;
        rd_bank <= last_bank;
      end if;

      if regs_in.result_select.window = '1' then
        regs_out.bin_pixels.count <= bins_window;
      else
        regs_out.bin_pixels.count <= bins_image;
      end if;

      if rst = '1' then
        frames <= (others => '0');
      end if;
    end if;
  end process;

  -- ── Settings ──────────────────────────────────────────────────────────
  p_settings : process (pix_clk)
  begin
    if rising_edge(pix_clk) then
      commit_s <= commit_s(1 downto 0) & commit_tgl;
      if commit_s(2) /= commit_s(1) then
        shadow <= (
          tone      => regs_in.ctrl.tone,
          tone_bank => regs_in.ctrl.tone_bank,
          lut       => regs_in.ctrl.lut,
          amount    => unsigned(regs_in.sharpen.amount),
          limit     => unsigned(regs_in.sharpen.limit),
          slope     => unsigned(regs_in.coring.slope),
          offset    => unsigned(regs_in.coring.offset),
          step_x    => unsigned(regs_in.grid.step_x),
          step_y    => unsigned(regs_in.grid.step_y),
          x_first   => unsigned(regs_in.meter_x.first),
          x_last    => unsigned(regs_in.meter_x.last),
          y_first   => unsigned(regs_in.meter_y.first),
          y_last    => unsigned(regs_in.meter_y.last));
        if regs_in.ctrl.sharpen = '0' then
          shadow.amount <= (others => '0');
        end if;
      end if;

      -- The pixels of the frame before have left, so everything can change here.
      i <= (rgb_valid, rgb_sof, rgb_eol, rgb_b & rgb_g & rgb_r);
      if rgb_valid = '1' and rgb_sof = '1' then
        cfg   <= shadow;
        width <= unsigned(rgb_width);
        lines <= unsigned(rgb_lines);
      end if;
      i2_valid <= i.valid;                           -- together with luma
      i2_sof   <= i.sof;
      i2_eol   <= i.eol;
    end if;
  end process;

  histograms_inst : entity work.histograms
    port map (
      clk => pix_clk, x_first => cfg.x_first, x_last => cfg.x_last,
      y_first => cfg.y_first, y_last => cfg.y_last,
      in_valid => i2_valid, in_sof => i2_sof, in_eol => i2_eol, in_luma => luma,
      frame_done => done,
      rd_clk => clk, rd_bank => rd_bank, rd_bin => unsigned(regs_in.result_select.bin),
      rd_image => bins_image, rd_window => bins_window, bank => bank
    );

  -- ── Sharpening ────────────────────────────────────────────────────────
  sharpen_inst : entity work.sharpen
    port map (
      clk => pix_clk, amount => cfg.amount, limit => cfg.limit, offset => cfg.offset,
      slope => cfg.slope, width => width, lines => lines,
      in_valid => i.valid, in_sof => i.sof, in_rgb => i.rgb,
      out_valid => s.valid, out_sof => s.sof, out_eol => s.eol, out_rgb => s.rgb,
      luma => luma, busy => busy
    );

  -- ── Local tone mapping: a factor per pixel ────────────────────────────
  mesh_inst : entity work.mesh_gain
    port map (
      clk => pix_clk, step_x => cfg.step_x, step_y => cfg.step_y, bank => cfg.tone_bank,
      tab_clk => clk, tab_we => regs_in.mesh.write, tab_bank => regs_in.mesh.bank,
      tab_plane => "00", tab_x => unsigned(regs_in.mesh.node_x),
      tab_y => unsigned(regs_in.mesh.node_y), tab_data => regs_in.mesh.gain,
      in_valid => s.valid, in_sof => s.sof, in_eol => s.eol, in_plane => "00",
      cell_x => cell_x, cell_y => cell_y, gain => gain
    );

  p_pixels : process (pix_clk)
    variable sum     : unsigned(13 downto 0);
    variable rounded : unsigned(27 downto 0);
  begin
    if rising_edge(pix_clk) then
      sum := resize(unsigned(s.rgb(11 downto 0)), 14) +
             (unsigned(s.rgb(23 downto 12)) & '0') + unsigned(s.rgb(35 downto 24));
      s_luma <= sum(13 downto 2);

      p(1) <= s;
      p(2 to p'high) <= p(1 to p'high - 1);
      for c in 0 to 2 loop
        product(c) <= unsigned(p(MESH_LATENCY).rgb(12 * c + 11 downto 12 * c)) * gain;
        rounded := product(c) + 4096;
        if cfg.tone = '1' then
          if rounded(27 downto 25) /= 0 then
            p(p'high).rgb(12 * c + 11 downto 12 * c) <= (others => '1');
          else
            p(p'high).rgb(12 * c + 11 downto 12 * c) <= std_logic_vector(rounded(24 downto 13));
          end if;
        end if;
      end loop;

      -- ── End of the frame, after the last pixel ────────────────────────
      done <= '0';
      if rgb_done = '1' then
        pending <= '1';
        idle    <= 0;
      elsif busy = '1' or i.valid = '1' or s.valid = '1' then
        idle    <= 0;
      elsif pending = '1' and idle /= QUIET then
        idle    <= idle + 1;
      elsif pending = '1' then
        pending   <= '0';
        done      <= '1';
        done_tgl  <= not done_tgl;
        last_bank <= bank;
      end if;
    end if;
  end process;

  rd_tile <= unsigned(regs_in.result_select.tile_y) & unsigned(regs_in.result_select.tile_x);
  tile    <= cell_y & cell_x;                          -- belongs to p(1), as s_luma does
  tiles_inst : entity work.tile_means
    port map (
      clk => pix_clk, in_valid => p(1).valid, in_eol => p(1).eol, in_luma => s_luma,
      in_tile => tile, frame_done => done,
      rd_clk => clk, rd_bank => rd_bank,
      rd_tile => rd_tile,
      rd_sum => regs_out.tile_sum.value, rd_pixels => regs_out.tile_pixels.count,
      bank => open                                   -- the same as that of the histograms
    );

  -- ── 3D table ──────────────────────────────────────────────────────────
  node_data <= regs_in.lut_node.blue & regs_in.lut_color.green & regs_in.lut_color.red;
  lut_inst : entity work.color_lut
    port map (
      clk => pix_clk, enable => cfg.lut,
      tab_clk => clk, shaper_we => regs_in.shaper.write,
      shaper_addr => unsigned(regs_in.shaper.input), shaper_data => regs_in.shaper.output,
      node_we => regs_in.lut_node.write, node_r => unsigned(regs_in.lut_node.node_r),
      node_g => unsigned(regs_in.lut_node.node_g), node_b => unsigned(regs_in.lut_node.node_b),
      node_data => node_data,
      in_valid => p(p'high).valid, in_sof => p(p'high).sof, in_eol => p(p'high).eol,
      in_rgb => p(p'high).rgb,
      out_valid => l.valid, out_sof => l.sof, out_eol => l.eol, out_rgb => l.rgb
    );

  graded_valid <= l.valid;
  graded_sof   <= l.sof;
  graded_eol   <= l.eol;
  graded_r     <= l.rgb(11 downto 0);
  graded_g     <= l.rgb(23 downto 12);
  graded_b     <= l.rgb(35 downto 24);
  graded_done  <= done;

end architecture rtl;
