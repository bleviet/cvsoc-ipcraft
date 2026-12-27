library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

--------------------------------------------------------------------------------
-- tile_means: the brightness of 16 x 12 tiles of the image, for the local tone mapping.
--
-- Each tile has the sum of its pixels and their number. The pixels of a tile in one
-- row are summed up in registers and then added to the memory. After the last pixel
-- of a row one cycle must be free: isp_window gives at least two.
--
-- There are two banks: one is written while the other one can be read. `frame_done`
-- exchanges them and clears the new one in the next 256 cycles. No pixel may come
-- then: a camera pauses for several lines between two frames.
--------------------------------------------------------------------------------
entity tile_means is
  port (
    clk        : in  std_logic;

    in_valid   : in  std_logic;
    in_eol     : in  std_logic;
    in_luma    : in  unsigned(11 downto 0);
    in_tile    : in  unsigned(7 downto 0);           -- row, column
    frame_done : in  std_logic;

    rd_clk     : in  std_logic;
    rd_bank    : in  std_logic;
    rd_tile    : in  unsigned(7 downto 0);
    rd_sum     : out std_logic_vector(27 downto 0);
    rd_pixels  : out std_logic_vector(15 downto 0);
    bank       : out std_logic                       -- being written
  );
end entity tile_means;

architecture rtl of tile_means is

  subtype tile_t is unsigned(7 downto 0);
  subtype sum_t is unsigned(23 downto 0);
  subtype number_t is unsigned(11 downto 0);

  signal tile      : tile_t := (others => '0');
  signal sum       : sum_t := (others => '0');
  signal number    : number_t := (others => '0');
  signal open_sum  : std_logic := '0';
  signal last_pending : std_logic := '0';

  signal add_valid : std_logic_vector(1 to 3) := "000";
  signal tile1, tile2, tile3 : tile_t := (others => '0');
  signal sum1, sum2 : sum_t := (others => '0');
  signal number1, number2 : number_t := (others => '0');
  signal total     : std_logic_vector(43 downto 0) := (others => '0');

  signal w_bank    : std_logic := '0';
  signal clearing  : std_logic := '0';
  signal clear_tile : tile_t := (others => '0');

  signal ram_we    : std_logic;
  signal ram_wr, ram_rd, ram_out : unsigned(8 downto 0);
  signal ram_d, ram_q, read_q : std_logic_vector(43 downto 0);

begin

  process (clk)
  begin
    if rising_edge(clk) then
      -- 1: a piece of a row is complete
      add_valid(1) <= '0';
      last_pending <= '0';
      if in_valid = '1' then
        if open_sum = '1' and in_tile = tile then
          sum    <= sum + in_luma;
          number <= number + 1;
        else
          add_valid(1) <= open_sum;
          tile1   <= tile;
          sum1    <= sum;
          number1 <= number;
          tile    <= in_tile;
          sum     <= resize(in_luma, 24);
          number  <= to_unsigned(1, 12);
        end if;
        open_sum     <= not in_eol;
        last_pending <= in_eol;
      elsif last_pending = '1' then
        add_valid(1) <= '1';
        tile1   <= tile;
        sum1    <= sum;
        number1 <= number;
      end if;

      -- 2: the memory reads; 3: add
      add_valid(2 to 3) <= add_valid(1 to 2);
      tile2   <= tile1;
      sum2    <= sum1;
      number2 <= number1;
      tile3   <= tile2;
      total   <= std_logic_vector(unsigned(ram_q(43 downto 28)) + number2) &
                 std_logic_vector(unsigned(ram_q(27 downto 0)) + sum2);

      if clearing = '1' then
        clear_tile <= clear_tile + 1;
        if clear_tile = 255 then
          clearing <= '0';
        end if;
      end if;
      if frame_done = '1' then
        w_bank     <= not w_bank;
        clearing   <= '1';
        clear_tile <= (others => '0');
      end if;
    end if;
  end process;

  ram_we <= clearing or add_valid(3);
  ram_wr <= w_bank & clear_tile when clearing = '1' else w_bank & tile3;
  ram_d  <= (others => '0') when clearing = '1' else total;
  ram_rd  <= w_bank & tile1;
  ram_out <= rd_bank & rd_tile;

  sums : entity work.isp_ram
    generic map (WIDTH => 44, ADDR_WIDTH => 9)
    port map (clk, ram_we, ram_wr, ram_d, clk, ram_rd, ram_q);
  reading : entity work.isp_ram                      -- a copy with a reading port for camd
    generic map (WIDTH => 44, ADDR_WIDTH => 9)
    port map (clk, ram_we, ram_wr, ram_d, rd_clk, ram_out, read_q);

  rd_sum    <= read_q(27 downto 0);
  rd_pixels <= read_q(43 downto 28);
  bank      <= w_bank;

end architecture rtl;
