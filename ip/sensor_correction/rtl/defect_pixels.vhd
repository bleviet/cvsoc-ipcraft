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
-- A dot or a thin line of the picture may look like a defect to these 8 pixels. But light
-- comes through the lens, which spreads it to the 4 direct neighbors, of other colors. With
-- `keep_detail` a pixel stays if they stand out from their own surroundings in the same
-- direction, by more than 1/4 as much as the pixel differs from its new value. For a green
-- pixel 1/8 is enough: its neighbors are red and blue, where the sensor gives only about half.
--
--   mean(4 direct neighbors) - mean(8 pixels of their colors around) > (value - new) / 4
--
-- The latency is 2 lines (isp_window) and 10 cycles. `out_defect` marks a defect also
-- if `enable` is 0 and the pixel stays as it is.
--------------------------------------------------------------------------------
entity defect_pixels is
  port (
    clk        : in  std_logic;

    -- stable during a frame
    enable     : in  std_logic;
    offset     : in  unsigned(11 downto 0);
    factor     : in  unsigned(3 downto 0);
    keep_detail : in std_logic;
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
  -- The direct neighbors, and the pixels of the same colors around them
  constant INNER_A : pair_t := (7, 11, 0, 0);
  constant INNER_B : pair_t := (17, 13, 0, 0);
  constant OUTER_A : pair_t := (1, 3, 5, 9);
  constant OUTER_B : pair_t := (23, 21, 19, 15);

  signal w_valid, w_sof, w_eol, w_xodd, w_yodd : std_logic;
  signal taps : taps_t;

  signal p      : px_array_t(1 to 7) := (others => PX_NONE);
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
  signal mean4, mean5, mean6 : value_t := (others => '0');
  signal most, least : signed(14 downto 0) := (others => '0');                -- 5
  signal bright, dark, above, below : std_logic := '0';                       -- 6
  signal defect : std_logic := '0';                                           -- 7

  signal inner1 : sums_t(0 to 1) := (others => (others => '0'));              -- 1
  signal outer1 : sums_t(0 to 3) := (others => (others => '0'));
  signal inner2, inner3   : unsigned(13 downto 0) := (others => '0');         -- 2, 3
  signal outer2a, outer2b : unsigned(13 downto 0) := (others => '0');
  signal outer3 : unsigned(14 downto 0) := (others => '0');
  -- 8 times how far the direct neighbors stand out, and 2 times (green: once) how far the
  -- pixel does
  signal rise4, rise5, excess5 : signed(16 downto 0) := (others => '0');      -- 4, 5

  function highest(a, b : top_t) return top_t is
  begin
    if a.first >= b.first then
      if b.first >= a.second then return (a.first, b.first); else return a; end if;
    end if;
    if a.first >= b.second then return (b.first, a.first); else return b; end if;
  end function;

  function to_std_logic(b : boolean) return std_logic is
  begin
    if b then return '1'; else return '0'; end if;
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
      p(2 to 7) <= p(1 to 6);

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

      -- 1 to 5: the direct neighbors
      for i in 0 to 1 loop
        inner1(i) <= unsigned('0' & taps(INNER_A(i))(11 downto 0)) + unsigned(taps(INNER_B(i))(11 downto 0));
      end loop;
      for i in 0 to 3 loop
        outer1(i) <= unsigned('0' & taps(OUTER_A(i))(11 downto 0)) + unsigned(taps(OUTER_B(i))(11 downto 0));
      end loop;
      inner2  <= ('0' & inner1(0)) + inner1(1);
      outer2a <= ('0' & outer1(0)) + outer1(1);
      outer2b <= ('0' & outer1(2)) + outer1(3);
      inner3  <= inner2;
      outer3  <= ('0' & outer2a) + outer2b;
      rise4   <= signed(resize(inner3 & '0', 17)) - signed(resize(outer3, 17));
      rise5   <= rise4;
      if p(4).xodd = p(4).yodd then
        excess5 <= signed(resize(unsigned(p(4).data(11 downto 0)), 17)) - signed(resize(mean4, 17));
      else
        excess5 <= signed(resize(unsigned(p(4).data(11 downto 0)) & '0', 17)) - signed(resize(mean4 & '0', 17));
      end if;

      -- 6: compare
      value  := signed(resize(unsigned(p(5).data(11 downto 0)), 15));
      bright <= to_std_logic(value > most);
      dark   <= to_std_logic(value < least);
      above  <= keep_detail and to_std_logic(rise5 > excess5);
      below  <= keep_detail and to_std_logic(rise5 < excess5);
      mean6  <= mean5;

      -- 7: replace
      defect <= '0';
      if (bright = '1' and above = '0') or (dark = '1' and below = '0') then
        defect <= p(6).valid;
        if enable = '1' then
          p(7).data <= '0' & std_logic_vector(mean6);
        end if;
      end if;
    end if;
  end process;

  out_valid  <= p(7).valid;
  out_sof    <= p(7).sof;
  out_eol    <= p(7).eol;
  out_xodd   <= p(7).xodd;
  out_yodd   <= p(7).yodd;
  out_data   <= p(7).data;
  out_defect <= defect;

end architecture rtl;
