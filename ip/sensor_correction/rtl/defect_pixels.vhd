library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cam_pkg.all;

--------------------------------------------------------------------------------
-- defect_pixels: replaces single pixels that shine or stay dark.
--
-- A pixel is compared with its 8 neighbors of the same color, two pixels away:
--
--   too bright   value > high + offset + high * factor / 16
--   too dark     value < low  - offset - low  * factor / 16
--
-- `high` is the second largest neighbor and `low` the second smallest, so a pair of
-- defects is found, too. An edge or a line of the picture has at least two such
-- neighbors and stays. The new value is the mean of the two opposite neighbors that
-- differ least: it follows an edge instead of blurring it.
--
-- The latency is 2 lines (isp_window) and 9 cycles. `out_defect` marks a defect also
-- if `enable` is 0 and the pixel stays as it is.
--------------------------------------------------------------------------------
entity defect_pixels is
  port (
    clk        : in  std_logic;

    -- stable during a frame
    enable     : in  std_logic;
    offset     : in  unsigned(11 downto 0);
    factor     : in  unsigned(3 downto 0);
    width      : in  unsigned(11 downto 0);
    lines      : in  unsigned(11 downto 0);

    in_valid   : in  std_logic;
    in_sof     : in  std_logic;
    in_data    : in  isp_px_t;

    out_valid  : out std_logic;
    out_sof    : out std_logic;
    out_eol    : out std_logic;
    out_xodd   : out std_logic;
    out_yodd   : out std_logic;
    out_data   : out isp_px_t;
    out_defect : out std_logic;
    busy       : out std_logic
  );
end entity defect_pixels;

architecture rtl of defect_pixels is

  subtype value_t is unsigned(11 downto 0);
  type values_t is array (natural range <>) of value_t;
  type sums_t is array (natural range <>) of unsigned(12 downto 0);

  -- The largest and the second largest of some values, or the smallest two
  type top_t is record
    first, second : value_t;
  end record;
  type tops_t is array (natural range <>) of top_t;

  type px_t is record
    valid, sof, eol, xodd, yodd : std_logic;
    data : isp_px_t;
  end record;
  constant PX_NONE : px_t := (data => (others => '0'), others => '0');
  type px_array_t is array (natural range <>) of px_t;

  -- The opposite neighbors: across, down, and the two diagonals
  type pair_t is array (0 to 3) of natural;
  constant TAP_A : pair_t := (10, 2, 0, 4);
  constant TAP_B : pair_t := (14, 22, 24, 20);

  signal w_valid, w_sof, w_eol, w_xodd, w_yodd : std_logic;
  signal taps : taps_t;

  signal p      : px_array_t(1 to 6) := (others => PX_NONE);
  signal pair_hi, pair_lo : values_t(0 to 3) := (others => (others => '0'));  -- 1
  signal sum1   : sums_t(0 to 3) := (others => (others => '0'));
  signal hi2, lo2 : tops_t(0 to 1) := (others => (others => (others => '0'))); -- 2
  signal sum2   : sums_t(0 to 3) := (others => (others => '0'));
  signal diff2  : values_t(0 to 3) := (others => (others => '0'));
  signal hi3, lo3 : value_t := (others => '0');                               -- 3
  signal sum3   : sums_t(0 to 1) := (others => (others => '0'));
  signal diff3  : values_t(0 to 1) := (others => (others => '0'));
  signal hi_part, lo_part : unsigned(11 downto 0) := (others => '0');         -- 4
  signal hi4, lo4 : value_t := (others => '0');
  signal mean4, mean5 : value_t := (others => '0');
  signal most, least : signed(14 downto 0) := (others => '0');                -- 5
  signal defect : std_logic := '0';                                           -- 6

  function highest(a, b : top_t) return top_t is
  begin
    if a.first >= b.first then
      if b.first >= a.second then return (a.first, b.first); else return a; end if;
    end if;
    if a.first >= b.second then return (b.first, a.first); else return b; end if;
  end function;

  function lowest(a, b : top_t) return top_t is
  begin
    if a.first <= b.first then
      if b.first <= a.second then return (a.first, b.first); else return a; end if;
    end if;
    if a.first <= b.second then return (b.first, a.first); else return b; end if;
  end function;

begin

  -- At the end of the frame the window gives its last two lines at half speed: the
  -- frame writer has to follow with three bytes per pixel.
  window_inst : entity work.isp_window
    generic map (FLUSH_EVERY => 2)
    port map (
      clk => clk, width => width, height => lines,
      in_valid => in_valid, in_sof => in_sof, in_data => in_data,
      out_valid => w_valid, out_sof => w_sof, out_eol => w_eol,
      out_xodd => w_xodd, out_yodd => w_yodd, out_taps => taps, busy => busy
    );

  process (clk)
    variable a, b : value_t;
    variable part : unsigned(15 downto 0);
    variable value : signed(14 downto 0);
    variable top  : top_t;
    variable mean : unsigned(12 downto 0);
  begin
    if rising_edge(clk) then
      p(1) <= (w_valid, w_sof, w_eol, w_xodd, w_yodd, taps(12));
      p(2 to 6) <= p(1 to 5);

      -- 1: the larger and the smaller one of each pair
      for i in 0 to 3 loop
        a := unsigned(taps(TAP_A(i))(11 downto 0));
        b := unsigned(taps(TAP_B(i))(11 downto 0));
        if a >= b then
          pair_hi(i) <= a;
          pair_lo(i) <= b;
        else
          pair_hi(i) <= b;
          pair_lo(i) <= a;
        end if;
        sum1(i) <= ('0' & a) + b;
      end loop;

      -- 2, 3: the second largest and the second smallest of all; the pair with the
      -- least difference
      for i in 0 to 1 loop
        hi2(i) <= highest((pair_hi(2 * i), pair_lo(2 * i)), (pair_hi(2 * i + 1), pair_lo(2 * i + 1)));
        lo2(i) <= lowest((pair_lo(2 * i), pair_hi(2 * i)), (pair_lo(2 * i + 1), pair_hi(2 * i + 1)));
      end loop;
      for i in 0 to 3 loop
        diff2(i) <= pair_hi(i) - pair_lo(i);
      end loop;
      sum2 <= sum1;

      top := highest(hi2(0), hi2(1));
      hi3 <= top.second;
      top := lowest(lo2(0), lo2(1));
      lo3 <= top.second;
      for i in 0 to 1 loop
        if diff2(2 * i) <= diff2(2 * i + 1) then
          diff3(i) <= diff2(2 * i);
          sum3(i)  <= sum2(2 * i);
        else
          diff3(i) <= diff2(2 * i + 1);
          sum3(i)  <= sum2(2 * i + 1);
        end if;
      end loop;

      -- 4, 5: the limits
      part    := hi3 * factor;
      hi_part <= part(15 downto 4);
      part    := lo3 * factor;
      lo_part <= part(15 downto 4);
      hi4     <= hi3;
      lo4     <= lo3;
      if diff3(0) <= diff3(1) then
        mean := sum3(0);
      else
        mean := sum3(1);
      end if;
      mean4 <= mean(12 downto 1);

      most  <= signed(resize(hi4, 15) + hi_part + offset);
      least <= signed(resize(lo4, 15)) - signed(resize(lo_part, 15) + offset);
      mean5 <= mean4;

      -- 6: replace
      value := signed(resize(unsigned(p(5).data(11 downto 0)), 15));
      defect <= '0';
      if value > most or value < least then
        defect <= p(5).valid;
        if enable = '1' then
          p(6).data <= '0' & std_logic_vector(mean5);
        end if;
      end if;
    end if;
  end process;

  out_valid  <= p(6).valid;
  out_sof    <= p(6).sof;
  out_eol    <= p(6).eol;
  out_xodd   <= p(6).xodd;
  out_yodd   <= p(6).yodd;
  out_data   <= p(6).data;
  out_defect <= defect;

end architecture rtl;
