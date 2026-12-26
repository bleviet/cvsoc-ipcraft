--------------------------------------------------------------------------------
-- denoise_noise: measures how much a pixel changes by noise alone.
--
-- Noise depends on brightness, so there is one result for each of 16 levels. For
-- every block two values are counted in histograms (bins of 2 steps of the 12-bit
-- sensor value, per pixel):
--
--   time   the change since the average, without the average's own noise
--   space  the difference to the next pixel of the same colour
--
-- Motion raises the first and texture the second, but only in some blocks. So
-- the noise is taken where 30 % of the blocks have less. That is a little below
-- the mean of blocks that have only noise, which the factors correct. The smaller
-- of the two counts, `space` with half as much again, as it is less exact.
--
-- `finish` after the last block of a frame starts the evaluation, 4200 cycles.
-- The histograms are cleared on the way. Blocks that come meanwhile do not count.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity denoise_noise is
  port (
    clk         : in  std_logic;

    block_valid : in  std_logic;                         -- at most every 4th cycle
    block_level : in  unsigned(3 downto 0);
    space_bin   : in  unsigned(6 downto 0);
    time_valid  : in  std_logic;                         -- there is an average
    time_bin    : in  unsigned(6 downto 0);
    finish      : in  std_logic;

    level       : in  unsigned(3 downto 0);
    noise       : out unsigned(8 downto 0);              -- of `level`, one cycle later
    typical     : out unsigned(8 downto 0)               -- of the most frequent level
  );
end entity denoise_noise;

architecture rtl of denoise_noise is

  constant C_FLOOR : natural := 6;                       -- 0.4 of an 8-bit step

  type t_noise is array (0 to 15) of unsigned(8 downto 0);
  signal levels : t_noise := (others => to_unsigned(64, 9));

  type t_ram is array (0 to 2047) of unsigned(19 downto 0);
  signal space_ram, time_ram : t_ram := (others => (others => '0'));
  attribute ramstyle : string;
  attribute ramstyle of space_ram, time_ram : signal is "no_rw_check";

  signal address, address_q     : unsigned(10 downto 0) := (others => '0');
  signal t_address, t_address_q : unsigned(10 downto 0) := (others => '0');
  signal space_q, time_q        : unsigned(19 downto 0) := (others => '0');
  signal space_d, time_d        : unsigned(19 downto 0) := (others => '0');
  signal space_we, time_we      : std_logic := '0';

  -- Count a block: read, add, write
  signal count_1, count_2     : std_logic := '0';
  signal count_t1, count_t2   : std_logic := '0';

  -- Evaluation
  type t_state is (ST_COUNT, ST_SUM, ST_TARGET, ST_FIND, ST_RESULT, ST_STORE);
  signal state     : t_state := ST_COUNT;
  signal l         : unsigned(3 downto 0) := (others => '0');
  signal step      : unsigned(7 downto 0) := (others => '0');       -- bin that is read
  signal s_sum, t_sum       : unsigned(19 downto 0) := (others => '0');
  signal s_target, t_target : unsigned(19 downto 0) := (others => '0');
  signal s_bin, t_bin       : unsigned(6 downto 0) := (others => '0');
  signal s_found, t_found   : std_logic := '0';
  signal s_value, t_value   : unsigned(8 downto 0) := (others => '0');
  signal t_usable           : std_logic := '0';
  signal l_total, most      : unsigned(19 downto 0) := (others => '0');
  signal known              : std_logic := '0';                     -- a lower level had blocks
  signal last               : unsigned(8 downto 0) := (others => '0');

begin

  process (clk)
  begin
    if rising_edge(clk) then
      noise <= levels(to_integer(level));
    end if;
  end process;

  p_ram : process (clk)
  begin
    if rising_edge(clk) then
      space_q <= space_ram(to_integer(address));
      time_q  <= time_ram(to_integer(t_address));
      if space_we = '1' then
        space_ram(to_integer(address_q)) <= space_d;
      end if;
      if time_we = '1' then
        time_ram(to_integer(t_address_q)) <= time_d;
      end if;
    end if;
  end process;

  p_main : process (clk)
    variable value : unsigned(15 downto 0);
    variable v     : unsigned(8 downto 0);
  begin
    if rising_edge(clk) then
      space_we <= '0';
      time_we  <= '0';
      count_1  <= '0';
      count_t1 <= '0';
      count_2  <= count_1;
      count_t2 <= count_t1;

      case state is
        when ST_COUNT =>
          if block_valid = '1' then
            address   <= block_level & space_bin;
            t_address <= block_level & time_bin;
            count_1   <= '1';
            count_t1  <= time_valid;
          end if;
          if count_2 = '1' then
            space_we    <= '1';
            space_d     <= space_q + 1;
            address_q   <= address;
            time_we     <= count_t2;
            time_d      <= time_q + 1;
            t_address_q <= t_address;
          end if;
          if finish = '1' then
            l     <= (others => '0');
            step  <= (others => '0');
            s_sum <= (others => '0');
            t_sum <= (others => '0');
            most  <= (others => '0');
            known <= '0';
            state <= ST_SUM;
          end if;

        -- How many blocks have this level. The data come 2 cycles after `step`.
        when ST_SUM =>
          address   <= l & step(6 downto 0);
          t_address <= l & step(6 downto 0);
          if step >= 2 then
            s_sum <= s_sum + space_q;
            t_sum <= t_sum + time_q;
          end if;
          step <= step + 1;
          if step = 129 then
            state <= ST_TARGET;
          end if;

        when ST_TARGET =>
          s_target <= resize(shift_right(s_sum * to_unsigned(77, 7), 8), 20);
          t_target <= resize(shift_right(t_sum * to_unsigned(77, 7), 8), 20);
          l_total  <= s_sum;
          t_usable <= '0';
          if t_sum >= 32 then
            t_usable <= '1';
          end if;
          s_sum   <= (others => '0');
          t_sum   <= (others => '0');
          s_found <= '0';
          t_found <= '0';
          s_bin   <= (others => '1');
          t_bin   <= (others => '1');
          step    <= (others => '0');
          state   <= ST_FIND;

        -- The bin that has 30 % of them below or in it. Clear what was read.
        when ST_FIND =>
          address   <= l & step(6 downto 0);
          t_address <= l & step(6 downto 0);
          if step >= 2 then
            s_sum <= s_sum + space_q;
            t_sum <= t_sum + time_q;
            if s_found = '0' and s_sum + space_q > s_target then
              s_found <= '1';
              s_bin   <= resize(step - 2, 7);
            end if;
            if t_found = '0' and t_sum + time_q > t_target then
              t_found <= '1';
              t_bin   <= resize(step - 2, 7);
            end if;
            space_we    <= '1';
            space_d     <= (others => '0');
            address_q   <= l & resize(step - 2, 7);
            time_we     <= '1';
            time_d      <= (others => '0');
            t_address_q <= l & resize(step - 2, 7);
          end if;
          step <= step + 1;
          if step = 129 then
            state <= ST_RESULT;
          end if;

        -- The middle of the bin, 2 k + 1 steps, over 0.9
        when ST_RESULT =>
          value   := (s_bin & '1') * to_unsigned(107, 8);           -- 1.5 / 0.9 * 64
          s_value <= value(14 downto 6);
          value   := (t_bin & '1') * to_unsigned(71, 8);            -- 1 / 0.9 * 64
          t_value <= value(14 downto 6);
          state   <= ST_STORE;

        when ST_STORE =>
          v := s_value;
          if t_usable = '1' and t_value < s_value then
            v := t_value;
          end if;
          if v < C_FLOOR then
            v := to_unsigned(C_FLOOR, 9);
          end if;
          -- A level with too few blocks takes the noise of the one below it, and
          -- those below the first one that has enough take the noise of that.
          if l_total >= 32 then
            known <= '1';
            last  <= v;
            for i in 0 to 15 loop
              if i = l or (known = '0' and i < l) then
                levels(i) <= v;
              end if;
            end loop;
            if l_total > most then
              most    <= l_total;
              typical <= v;
            end if;
          elsif known = '1' then
            levels(to_integer(l)) <= last;
          end if;
          s_sum <= (others => '0');
          t_sum <= (others => '0');
          step  <= (others => '0');
          l     <= l + 1;
          state <= ST_SUM;
          if l = 15 then
            state <= ST_COUNT;
          end if;
      end case;
    end if;
  end process;

end architecture rtl;
