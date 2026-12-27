--------------------------------------------------------------------------------
-- sensor_correction_core: the hand-written part of sensor_correction.
--
--   linear --> defect_pixels --> x mesh_gain --> flat          pix_clk
--                                       |
--                                  white_zones --> registers   clk
--
-- Every pixel passes, also when both corrections are off: 2 lines and some cycles
-- later. `flat_done` follows the last pixel of a frame.
--
-- Settings cross to pix_clk with a toggle (COMMIT) and are used from the next frame
-- on. Results cross with a toggle once per frame, and stand still until the next.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.sensor_correction_pkg.all;
use work.cam_pkg.all;
use work.mesh_gain_pkg.all;

entity sensor_correction_core is
  port (
    -- Clock and reset
    clk     : in std_logic;
    rst     : in std_logic;
    pix_clk : in std_logic;

    -- Register interface (record-based)
    regs_in  : in  t_regs_sw2hw; -- SW-writable registers (from bus wrapper)
    regs_out : out t_regs_hw2sw; -- HW status and event pulses (to bus wrapper)

    -- linear (CONDUIT)
    linear_width : in  std_logic_vector(11 downto 0);
    linear_lines : in  std_logic_vector(11 downto 0);
    linear_valid : in  std_logic;
    linear_sof   : in  std_logic;
    linear_sat   : in  std_logic;
    linear_data  : in  std_logic_vector(11 downto 0);
    linear_done  : in  std_logic;

    -- flat (CONDUIT)
    flat_valid   : out std_logic;
    flat_sof     : out std_logic;
    flat_sat     : out std_logic;
    flat_xodd    : out std_logic;
    flat_yodd    : out std_logic;
    flat_data    : out std_logic_vector(11 downto 0);
    flat_done    : out std_logic
  );
end entity sensor_correction_core;

architecture rtl of sensor_correction_core is

  constant QUIET : positive := 31;                   -- longer than all pipelines here

  type config_t is record
    defects, vignetting, bank, detail : std_logic;
    offset  : unsigned(11 downto 0);
    factor  : unsigned(3 downto 0);
    step_x, step_y : unsigned(15 downto 0);
    red_min, red_max, blue_min, blue_max, level : unsigned(11 downto 0);
  end record;
  constant CONFIG_OFF : config_t := (
    defects | vignetting | bank | detail => '0', offset => (others => '1'), factor => (others => '0'),
    step_x | step_y => (others => '0'), others => (others => '0'));

  type px_t is record
    valid, sof, eol, xodd, yodd : std_logic;
    data : isp_px_t;
    zone : unsigned(5 downto 0);
  end record;
  constant PX_NONE : px_t :=
    (data => (others => '0'), zone => (others => '0'), others => '0');
  type px_array_t is array (natural range <>) of px_t;

  -- ── clk ───────────────────────────────────────────────────────────────
  signal commit_tgl : std_logic := '0';
  signal done_s     : std_logic_vector(2 downto 0) := "000";
  signal frames     : unsigned(31 downto 0) := (others => '0');
  signal defects    : std_logic_vector(22 downto 0) := (others => '0');
  signal rd_bank    : std_logic := '0';
  signal zone_words : std_logic_vector(127 downto 0);

  -- ── pix_clk ───────────────────────────────────────────────────────────
  signal commit_s   : std_logic_vector(2 downto 0) := "000";
  signal shadow, cfg : config_t := CONFIG_OFF;
  signal width, lines : unsigned(11 downto 0) := to_unsigned(4, 12);
  signal in_valid, in_sof : std_logic := '0';
  signal in_data    : isp_px_t := (others => '0');

  signal d_valid, d_sof, d_eol, d_xodd, d_yodd, d_defect, busy : std_logic;
  signal d_data     : isp_px_t;
  signal d_plane    : std_logic_vector(1 downto 0);
  signal cell_x, cell_y : unsigned(3 downto 0);
  signal gain       : unsigned(15 downto 0);
  signal p          : px_array_t(1 to MESH_LATENCY + 2) := (others => PX_NONE);
  signal product    : unsigned(27 downto 0) := (others => '0');

  signal pending    : std_logic := '0';
  signal idle       : natural range 0 to QUIET := 0;
  signal done       : std_logic := '0';
  signal done_tgl   : std_logic := '0';
  signal count, last_count : unsigned(22 downto 0) := (others => '0');
  signal zone_bank  : std_logic;
  signal last_bank  : std_logic := '0';

  attribute altera_attribute : string;
  attribute altera_attribute of done_s : signal is
    "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS";
  attribute altera_attribute of commit_s : signal is
    "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS";

begin

  -- ── Registers ─────────────────────────────────────────────────────────
  -- These bits are 1 for one cycle: cleared later, the clear would meet the next write.
  regs_out.ctrl_clear.commit_clear <= regs_in.ctrl.commit;
  regs_out.mesh_clear.write_clear  <= regs_in.mesh.write;
  regs_out.frames.count            <= std_logic_vector(frames);
  regs_out.defects.pixels          <= defects;

  p_registers : process (clk)
  begin
    if rising_edge(clk) then
      if regs_in.ctrl.commit = '1' then
        commit_tgl <= not commit_tgl;
      end if;

      done_s <= done_s(1 downto 0) & done_tgl;
      if done_s(2) /= done_s(1) then
        frames  <= frames + 1;
        defects <= std_logic_vector(last_count);
        rd_bank <= last_bank;
      end if;

      -- VALUE of ZONE_SELECT
      case regs_in.zone_select.value is
        when "00"   => regs_out.zone_data.value <= zone_words(31 downto 0);
        when "01"   => regs_out.zone_data.value <= zone_words(63 downto 32);
        when "10"   => regs_out.zone_data.value <= zone_words(95 downto 64);
        when others => regs_out.zone_data.value <= zone_words(127 downto 96);
      end case;

      if rst = '1' then
        frames  <= (others => '0');
        defects <= (others => '0');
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
          defects    => regs_in.ctrl.defects,
          vignetting => regs_in.ctrl.vignetting,
          bank       => regs_in.ctrl.bank,
          offset     => unsigned(regs_in.defect_limit.offset),
          factor     => unsigned(regs_in.defect_limit.factor),
          detail     => regs_in.defect_limit.keep_detail,
          step_x     => unsigned(regs_in.grid.step_x),
          step_y     => unsigned(regs_in.grid.step_y),
          red_min    => unsigned(regs_in.white_red.min),
          red_max    => unsigned(regs_in.white_red.max),
          blue_min   => unsigned(regs_in.white_blue.min),
          blue_max   => unsigned(regs_in.white_blue.max),
          level      => unsigned(regs_in.white_level.min));
      end if;

      -- The pixels of the frame before have left, so everything can change here.
      in_valid <= linear_valid;
      in_sof   <= linear_sof;
      in_data  <= linear_sat & linear_data;
      if linear_valid = '1' and linear_sof = '1' then
        cfg   <= shadow;
        width <= unsigned(linear_width);
        lines <= unsigned(linear_lines);
      end if;
    end if;
  end process;

  -- ── Defect pixels ─────────────────────────────────────────────────────
  defects_inst : entity work.defect_pixels
    port map (
      clk => pix_clk, enable => cfg.defects, offset => cfg.offset, factor => cfg.factor,
      keep_detail => cfg.detail, width => width, lines => lines,
      in_valid => in_valid, in_sof => in_sof, in_data => in_data,
      out_valid => d_valid, out_sof => d_sof, out_eol => d_eol,
      out_xodd => d_xodd, out_yodd => d_yodd, out_data => d_data,
      out_defect => d_defect, busy => busy
    );

  -- ── Vignetting: a factor per pixel ────────────────────────────────────
  d_plane <= "01" when d_xodd = d_yodd else          -- green
             "00" when d_yodd = '0' else "10";       -- red, blue

  mesh_inst : entity work.mesh_gain
    port map (
      clk => pix_clk, step_x => cfg.step_x, step_y => cfg.step_y, bank => cfg.bank,
      tab_clk => clk, tab_we => regs_in.mesh.write, tab_bank => regs_in.mesh.bank,
      tab_plane => regs_in.mesh.color, tab_x => unsigned(regs_in.mesh.node_x),
      tab_y => unsigned(regs_in.mesh.node_y), tab_data => regs_in.mesh.gain,
      in_valid => d_valid, in_sof => d_sof, in_eol => d_eol, in_plane => d_plane,
      cell_x => cell_x, cell_y => cell_y, gain => gain
    );

  p_pixels : process (pix_clk)
    variable rounded : unsigned(27 downto 0);
  begin
    if rising_edge(pix_clk) then
      p(1) <= (d_valid, d_sof, d_eol, d_xodd, d_yodd, d_data, (others => '0'));
      p(2 to p'high) <= p(1 to p'high - 1);
      p(2).zone <= cell_y(3 downto 1) & cell_x(3 downto 1);

      product <= unsigned(p(MESH_LATENCY).data(11 downto 0)) * gain;
      rounded := product + 4096;
      if cfg.vignetting = '1' then
        if rounded(27 downto 25) /= 0 then
          p(p'high).data(11 downto 0) <= (others => '1');
        else
          p(p'high).data(11 downto 0) <= std_logic_vector(rounded(24 downto 13));
        end if;
      end if;

      -- ── End of the frame, after the last pixel ────────────────────────
      done <= '0';
      if d_valid = '1' and d_sof = '1' then
        count <= (0 => d_defect, others => '0');
      elsif d_defect = '1' then
        count <= count + 1;
      end if;
      if linear_done = '1' then
        pending <= '1';
        idle    <= 0;
      elsif busy = '1' or in_valid = '1' or d_valid = '1' then
        idle    <= 0;
      elsif pending = '1' and idle /= QUIET then
        idle    <= idle + 1;
      elsif pending = '1' then
        pending    <= '0';
        done       <= '1';
        done_tgl   <= not done_tgl;
        last_count <= count;
        last_bank  <= zone_bank;
      end if;
    end if;
  end process;

  -- ── Statistics ────────────────────────────────────────────────────────
  zones_inst : entity work.white_zones
    port map (
      clk => pix_clk, level => cfg.level, red_min => cfg.red_min, red_max => cfg.red_max,
      blue_min => cfg.blue_min, blue_max => cfg.blue_max,
      in_valid => p(p'high).valid, in_sof => p(p'high).sof, in_eol => p(p'high).eol,
      in_xodd => p(p'high).xodd, in_yodd => p(p'high).yodd, in_data => p(p'high).data,
      in_zone => p(p'high).zone, frame_done => done,
      rd_clk => clk, rd_bank => rd_bank,
      rd_zone => unsigned(regs_in.zone_select.zone_y) & unsigned(regs_in.zone_select.zone_x),
      rd_data => zone_words, bank => zone_bank
    );

  flat_valid <= p(p'high).valid;
  flat_sof   <= p(p'high).sof;
  flat_sat   <= p(p'high).data(12);
  flat_xodd  <= p(p'high).xodd;
  flat_yodd  <= p(p'high).yodd;
  flat_data  <= p(p'high).data(11 downto 0);
  flat_done  <= done;

end architecture rtl;
