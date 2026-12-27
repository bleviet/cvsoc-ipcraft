library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

--------------------------------------------------------------------------------
-- mesh_gain: a factor for every pixel, from a mesh over the image.
--
-- The mesh has 16 x 12 cells of equal size, so 17 x 13 nodes, for up to four
-- planes (colors), and two banks. Between the nodes the factor is interpolated
-- along both axes, so there are no steps in the image.
--
-- The four nodes around a pixel are needed at once: of two neighboring columns
-- one is even and one is odd, and the same is true for the rows. So the nodes are
-- in four memories, by the parity of row and column.
--
-- step_x = 16 * 65536 / width and step_y = 12 * 65536 / lines, rounded down,
-- are the parts of a cell from one pixel to the next.
--
-- One pixel per clock at most. `cell_x`, `cell_y` belong to the pixel of the cycle
-- before, `gain` comes LATENCY cycles after its pixel.
--------------------------------------------------------------------------------
package mesh_gain_pkg is
  constant MESH_LATENCY : positive := 7;
end package mesh_gain_pkg;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity mesh_gain is
  port (
    clk      : in  std_logic;

    -- stable during a frame
    step_x   : in  unsigned(15 downto 0);
    step_y   : in  unsigned(15 downto 0);
    bank     : in  std_logic;

    -- nodes, written in another clock domain. Factors in 1/512
    tab_clk  : in  std_logic;
    tab_we   : in  std_logic;
    tab_bank : in  std_logic;
    tab_plane : in std_logic_vector(1 downto 0);
    tab_x    : in  unsigned(4 downto 0);
    tab_y    : in  unsigned(3 downto 0);
    tab_data : in  std_logic_vector(11 downto 0);

    in_valid : in  std_logic;
    in_sof   : in  std_logic;
    in_eol   : in  std_logic;
    in_plane : in  std_logic_vector(1 downto 0);

    cell_x   : out unsigned(3 downto 0);
    cell_y   : out unsigned(3 downto 0);
    gain     : out unsigned(15 downto 0)             -- in 1/8192
  );
end entity mesh_gain;

architecture rtl of mesh_gain is

  subtype pos_t is unsigned(19 downto 0);            -- cell, 1/65536 of a cell
  subtype node_t is std_logic_vector(11 downto 0);
  subtype addr_t is unsigned(9 downto 0);
  subtype frac_t is unsigned(8 downto 0);            -- 0..255
  type frac_array_t is array (natural range <>) of frac_t;

  -- Position of the next pixel
  signal px, py : pos_t := (others => '0');

  signal x1, y1 : pos_t := (others => '0');                           -- 1
  signal plane1 : std_logic_vector(1 downto 0) := "00";
  signal x_even, x_odd : unsigned(3 downto 0) := (others => '0');     -- 2: half node numbers
  signal y_even, y_odd : unsigned(2 downto 0) := (others => '0');
  signal plane2 : std_logic_vector(1 downto 0) := "00";
  signal q_ee, q_oe, q_eo, q_oo : node_t;                             -- 3: column, row
  signal xodd, yodd : std_logic_vector(2 to 3) := "00";
  signal fx : frac_array_t(2 to 5) := (others => (others => '0'));
  signal fy : frac_array_t(2 to 4) := (others => (others => '0'));
  signal n_lt, n_rt, n_lb, n_rb : unsigned(11 downto 0) := (others => '0');   -- 4
  signal left, right : unsigned(17 downto 0) := (others => '0');      -- 5
  signal sum : unsigned(26 downto 0) := (others => '0');              -- 6
  signal g   : unsigned(15 downto 0) := (others => '0');              -- 7

  signal we : std_logic_vector(0 to 3);              -- odd row * 2 + odd column
  signal wr_addr, a_ee, a_oe, a_eo, a_oo : addr_t;

  -- a at frac = 0, b at frac = 256; in 1/256
  function mix(a, b : unsigned; frac : frac_t) return unsigned is
  begin
    return a * (256 - frac) + b * frac;
  end function;

begin

  wr_addr <= tab_bank & unsigned(tab_plane) & tab_y(3 downto 1) & tab_x(4 downto 1);
  select_memory : for i in 0 to 3 generate
    we(i) <= '1' when tab_we = '1' and tab_y(0) & tab_x(0) = to_unsigned(i, 2) else '0';
  end generate;

  a_ee <= bank & unsigned(plane2) & y_even & x_even;
  a_oe <= bank & unsigned(plane2) & y_even & x_odd;
  a_eo <= bank & unsigned(plane2) & y_odd & x_even;
  a_oo <= bank & unsigned(plane2) & y_odd & x_odd;

  ram_ee : entity work.isp_ram generic map (WIDTH => 12, ADDR_WIDTH => 10)
    port map (tab_clk, we(0), wr_addr, tab_data, clk, a_ee, q_ee);
  ram_oe : entity work.isp_ram generic map (WIDTH => 12, ADDR_WIDTH => 10)
    port map (tab_clk, we(1), wr_addr, tab_data, clk, a_oe, q_oe);
  ram_eo : entity work.isp_ram generic map (WIDTH => 12, ADDR_WIDTH => 10)
    port map (tab_clk, we(2), wr_addr, tab_data, clk, a_eo, q_eo);
  ram_oo : entity work.isp_ram generic map (WIDTH => 12, ADDR_WIDTH => 10)
    port map (tab_clk, we(3), wr_addr, tab_data, clk, a_oo, q_oo);

  process (clk)
    variable x, y : pos_t;
    variable s    : unsigned(26 downto 0);
    variable l, r : unsigned(20 downto 0);
  begin
    if rising_edge(clk) then
      -- 1: position. The centre of the first pixel is half a step inside.
      if in_valid = '1' then
        x := px;
        y := py;
        if in_sof = '1' then
          x := resize(shift_right(step_x, 1), 20);
          y := resize(shift_right(step_y, 1), 20);
        end if;
        x1     <= x;
        y1     <= y;
        plane1 <= in_plane;
        if in_eol = '1' then
          x := resize(shift_right(step_x, 1), 20);
          y := y + step_y;
        else
          x := x + step_x;
        end if;
        px <= x;
        py <= y;
      end if;

      -- 2: the nodes left and right, above and below, as numbers in their memories
      x_even <= resize(shift_right(('0' & x1(19 downto 16)) + 1, 1), 4);
      x_odd  <= resize(x1(19 downto 17), 4);
      y_even <= resize(shift_right(('0' & y1(19 downto 16)) + 1, 1), 3);
      y_odd  <= y1(19 downto 17);
      plane2 <= plane1;
      xodd   <= x1(16) & xodd(2);
      yodd   <= y1(16) & yodd(2);
      fx(2)      <= '0' & x1(15 downto 8);
      fx(3 to 5) <= fx(2 to 4);
      fy(2)      <= '0' & y1(15 downto 8);
      fy(3 to 4) <= fy(2 to 3);

      -- 3: the memories read; 4: sort
      if xodd(3) = '0' and yodd(3) = '0' then
        n_lt <= unsigned(q_ee); n_rt <= unsigned(q_oe);
        n_lb <= unsigned(q_eo); n_rb <= unsigned(q_oo);
      elsif yodd(3) = '0' then
        n_lt <= unsigned(q_oe); n_rt <= unsigned(q_ee);
        n_lb <= unsigned(q_oo); n_rb <= unsigned(q_eo);
      elsif xodd(3) = '0' then
        n_lt <= unsigned(q_eo); n_rt <= unsigned(q_oo);
        n_lb <= unsigned(q_ee); n_rb <= unsigned(q_oe);
      else
        n_lt <= unsigned(q_oo); n_rt <= unsigned(q_eo);
        n_lb <= unsigned(q_oe); n_rb <= unsigned(q_ee);
      end if;

      -- 5: down, in 1/64 of a step; 6: across; 7: rounded
      l := resize(mix(n_lt, n_lb, fy(4)), 21);
      r := resize(mix(n_rt, n_rb, fy(4)), 21);
      left  <= l(19 downto 2);
      right <= r(19 downto 2);
      sum   <= resize(mix(left, right, fx(5)), 27);
      s     := sum + 512;
      g     <= s(25 downto 10);
    end if;
  end process;

  cell_x <= x1(19 downto 16);
  cell_y <= y1(19 downto 16);
  gain   <= g;

end architecture rtl;
