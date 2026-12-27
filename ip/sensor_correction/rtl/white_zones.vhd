library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.cam_pkg.all;

--------------------------------------------------------------------------------
-- white_zones: colors of 8 x 6 zones of the image, for the white balance.
--
-- Works on 2 x 2 Bayer cells (G1 R / B G2). A cell counts if none of its pixels is
-- saturated, its green (the mean of G1 and G2) is at least `level`, and red and blue
-- lie within their limits, in 1/256 of green. A zone has four words of 32 bits:
--
--   0, 1, 2   sums of red, green and blue over the cells that count
--   3         [15:0] their number, [31:16] number of cells with a saturated pixel
--
-- The cells of a zone in one row are summed up in registers and then added to the
-- memory. There are two banks: one is written while the other one can be read.
-- `frame_done` exchanges them.
--------------------------------------------------------------------------------
entity white_zones is
  port (
    clk        : in  std_logic;

    -- stable during a frame
    level      : in  unsigned(11 downto 0);
    red_min    : in  unsigned(11 downto 0);
    red_max    : in  unsigned(11 downto 0);
    blue_min   : in  unsigned(11 downto 0);
    blue_max   : in  unsigned(11 downto 0);

    in_valid   : in  std_logic;
    in_sof     : in  std_logic;
    in_eol     : in  std_logic;
    in_xodd    : in  std_logic;
    in_yodd    : in  std_logic;
    in_data    : in  isp_px_t;
    in_zone    : in  unsigned(5 downto 0);           -- row, column
    frame_done : in  std_logic;

    rd_clk     : in  std_logic;
    rd_bank    : in  std_logic;
    rd_zone    : in  unsigned(5 downto 0);
    rd_data    : out std_logic_vector(127 downto 0);
    bank       : out std_logic                       -- being written
  );
end entity white_zones;

architecture rtl of white_zones is

  subtype value_t is unsigned(11 downto 0);

  -- What travels with a cell
  type cell_t is record
    valid, eol, sat : std_logic;
    zone    : unsigned(5 downto 0);
    r, g, b : value_t;
  end record;
  constant CELL_NONE : cell_t :=
    (zone => (others => '0'), r | g | b => (others => '0'), others => '0');
  type cells_t is array (natural range <>) of cell_t;

  -- Sums of a piece of a row
  type sums_t is record
    r, g, b : unsigned(22 downto 0);
    n, sat  : unsigned(10 downto 0);
  end record;
  constant SUMS_NONE : sums_t := (n | sat => (others => '0'), others => (others => '0'));

  signal column    : unsigned(10 downto 0) := (others => '0');
  signal rd_column : unsigned(10 downto 0);
  signal before    : isp_px_t := (others => '0');    -- the pixel left of this one
  signal store_we  : std_logic;
  signal store_d, store_q : std_logic_vector(25 downto 0);

  signal s1 : cell_t := CELL_NONE;                   -- the lower half of the cell
  signal b1, g1 : isp_px_t := (others => '0');
  signal c  : cells_t(2 to 4) := (others => CELL_NONE);
  signal r_lo, r_hi, b_lo, b_hi : unsigned(23 downto 0) := (others => '0');
  signal counts : std_logic := '0';

  signal zone      : unsigned(5 downto 0) := (others => '0');
  signal open_sum  : std_logic := '0';               -- `sums` has something
  signal sums      : sums_t := SUMS_NONE;

  signal last_pending : std_logic := '0';
  signal add_valid : std_logic_vector(1 to 2) := "00";
  signal add_zone, add_zone2 : unsigned(5 downto 0) := (others => '0');
  signal add_sums, add_sums2 : sums_t := SUMS_NONE;
  signal add_first : std_logic := '0';
  signal seen      : std_logic_vector(63 downto 0) := (others => '0');
  signal w_bank    : std_logic := '0';

  signal ram_we    : std_logic := '0';
  signal ram_d     : std_logic_vector(127 downto 0) := (others => '0');
  signal ram_q     : std_logic_vector(127 downto 0);
  signal ram_wr, ram_rd, ram_out : unsigned(6 downto 0) := (others => '0');

begin

  -- ── The upper half of the cells waits for the lower one ──────────────
  rd_column <= (others => '0') when in_sof = '1' and in_valid = '1' else column;
  store_we  <= in_valid and in_xodd and not in_yodd;
  store_d   <= in_data & before;                     -- R, G1
  store : entity work.isp_ram
    generic map (WIDTH => 26, ADDR_WIDTH => 11)
    port map (clk, store_we, column, store_d, clk, rd_column, store_q);

  process (clk)
    variable g   : unsigned(12 downto 0);
    variable sum : sums_t;
    variable old : unsigned(127 downto 0);
    variable flush : boolean;
  begin
    if rising_edge(clk) then
      s1 <= CELL_NONE;
      if in_valid = '1' then
        before <= in_data;
        column <= rd_column;
        if in_eol = '1' then
          column <= (others => '0');
        elsif in_xodd = '1' then
          column <= rd_column + 1;
        end if;
        if in_xodd = '1' and in_yodd = '1' then
          s1.valid <= '1';
          s1.eol   <= in_eol;
          s1.zone  <= in_zone;
          b1       <= before;
          g1       <= in_data;
        end if;
      end if;

      -- 2: the whole cell. 3, 4: does it count?
      c(3 to 4) <= c(2 to 3);
      c(2)      <= s1;
      g := ('0' & unsigned(store_q(11 downto 0))) + unsigned(g1(11 downto 0));
      c(2).g   <= g(12 downto 1);
      c(2).r   <= unsigned(store_q(24 downto 13));
      c(2).b   <= unsigned(b1(11 downto 0));
      c(2).sat <= store_q(12) or store_q(25) or b1(12) or g1(12);

      r_lo <= c(2).g * red_min;
      r_hi <= c(2).g * red_max;
      b_lo <= c(2).g * blue_min;
      b_hi <= c(2).g * blue_max;

      counts <= '0';
      if c(3).sat = '0' and c(3).g >= level and
         c(3).r & x"00" >= r_lo and c(3).r & x"00" <= r_hi and
         c(3).b & x"00" >= b_lo and c(3).b & x"00" <= b_hi then
        counts <= '1';
      end if;

      -- 5: sum up the cells of a zone in this row
      add_valid <= '0' & add_valid(1);
      if c(4).valid = '1' then
        sum := sums;
        if open_sum = '1' and c(4).zone /= zone then
          add_valid(1) <= '1';
          add_zone     <= zone;
          add_sums     <= sums;
          sum := SUMS_NONE;
        elsif open_sum = '0' then
          sum := SUMS_NONE;
        end if;
        if counts = '1' then
          sum.r := sum.r + c(4).r;
          sum.g := sum.g + c(4).g;
          sum.b := sum.b + c(4).b;
          sum.n := sum.n + 1;
        end if;
        if c(4).sat = '1' then
          sum.sat := sum.sat + 1;
        end if;
        sums     <= sum;
        zone     <= c(4).zone;
        open_sum <= '1';
      end if;
      -- The last zone of the row, one cycle later: the cycle after a cell is free.
      flush := c(4).valid = '1' and c(4).eol = '1';
      if flush then
        open_sum <= '0';
        last_pending <= '1';
      elsif last_pending = '1' then
        last_pending <= '0';
        add_valid(1) <= '1';
        add_zone     <= zone;
        add_sums     <= sums;
      end if;

      -- 6: the memory reads; 7: add and write
      add_zone2 <= add_zone;
      add_sums2 <= add_sums;
      add_first <= not seen(to_integer(add_zone));
      if add_valid(1) = '1' then
        seen(to_integer(add_zone)) <= '1';
      end if;

      old := unsigned(ram_q);
      if add_first = '1' then
        old := (others => '0');
      end if;
      ram_we <= add_valid(2);
      ram_wr <= w_bank & add_zone2;
      ram_d  <= std_logic_vector(old(127 downto 112) + add_sums2.sat) &
                std_logic_vector(old(111 downto 96) + add_sums2.n) &
                std_logic_vector(old(95 downto 64) + add_sums2.b) &
                std_logic_vector(old(63 downto 32) + add_sums2.g) &
                std_logic_vector(old(31 downto 0) + add_sums2.r);

      if frame_done = '1' then
        w_bank <= not w_bank;
        seen   <= (others => '0');
      end if;
    end if;
  end process;

  ram_rd  <= w_bank & add_zone;
  ram_out <= rd_bank & rd_zone;
  sums_ram : entity work.isp_ram
    generic map (WIDTH => 128, ADDR_WIDTH => 7)
    port map (clk, ram_we, ram_wr, ram_d, clk, ram_rd, ram_q);
  read_ram : entity work.isp_ram                     -- a copy with a reading port for camd
    generic map (WIDTH => 128, ADDR_WIDTH => 7)
    port map (clk, ram_we, ram_wr, ram_d, rd_clk, ram_out, rd_data);

  bank <= w_bank;

end architecture rtl;
