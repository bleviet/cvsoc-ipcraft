--------------------------------------------------------------------------------
-- denoise_memory: the memory side of temporal_denoise.
--
-- For every frame (a toggle of `start`) it writes `words` words from the filter to
-- the memory at `base` and, with `read_avg`, first reads the ones that are there.
-- Both go through a FIFO between the two clocks, in bursts of 16 words:
--
--   memory --> read FIFO --> filter --> write FIFO --> memory (the same place)
--
-- A word is written only after the filter has used it, so reading is always ahead of
-- writing. Reading and writing have a port each: Platform Designer lets a single port
-- change between the two only when all its answers are there, which took so long that
-- only 69 of the 114 MB/s that the sensor needs were left. `done` toggles when the memory has
-- acknowledged the last write.
--
-- After a reset the block waits until both FIFOs are empty (`hold`), because words of
-- an interrupted frame may be in them.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.denoise_pkg.all;

entity denoise_memory is
  generic (
    G_FIFO_BITS : positive := 10                         -- 2**n words per FIFO
  );
  port (
    clk       : in  std_logic;
    rst       : in  std_logic;
    base      : in  std_logic_vector(31 downto 0);
    hold      : out std_logic;

    avr_address            : out std_logic_vector(31 downto 0);
    avr_burstcount         : out std_logic_vector(4 downto 0);
    avr_read               : out std_logic;
    avr_readdata           : in  std_logic_vector(63 downto 0);
    avr_readdatavalid      : in  std_logic;
    avr_waitrequest        : in  std_logic;
    avw_address            : out std_logic_vector(31 downto 0);
    avw_burstcount         : out std_logic_vector(4 downto 0);
    avw_write              : out std_logic;
    avw_writedata          : out std_logic_vector(63 downto 0);
    avw_byteenable         : out std_logic_vector(7 downto 0);
    avw_waitrequest        : in  std_logic;
    avw_writeresponsevalid : in  std_logic;
    avw_response           : in  std_logic_vector(1 downto 0);

    -- Filter, pix_clk
    pix_clk   : in  std_logic;
    start     : in  std_logic;                           -- toggle
    words     : in  std_logic_vector(19 downto 0);       -- stable from the toggle on
    read_avg  : in  std_logic;
    done      : out std_logic;                           -- toggle
    error     : out std_logic;                           -- stable from the toggle on
    rd_empty  : out std_logic;
    rd_data   : out std_logic_vector(63 downto 0);
    rd_en     : in  std_logic;
    wr_full   : out std_logic;
    wr_data   : in  std_logic_vector(63 downto 0);
    wr_en     : in  std_logic
  );
end entity denoise_memory;

architecture rtl of denoise_memory is

  constant C_ROOM    : natural := 2**G_FIFO_BITS / C_BURST;   -- bursts in the read FIFO
  constant C_PENDING : natural := 7 * C_BURST;               -- words asked for, at most 8 bursts

  signal hold_count : unsigned(G_FIFO_BITS downto 0) := (others => '1');
  signal holding    : std_logic := '1';

  signal start_s    : std_logic_vector(1 downto 0) := "00";
  signal start_seen : std_logic := '0';
  signal used_s     : std_logic_vector(2 downto 0) := "000";
  signal running    : std_logic := '0';
  signal done_tgl   : std_logic := '0';
  signal failed     : std_logic := '0';

  signal rd, wr     : std_logic := '0';
  signal rd_burst, wr_burst     : unsigned(4 downto 0) := (others => '0');
  signal beats      : unsigned(4 downto 0) := (others => '0');
  signal rd_address, wr_address : unsigned(31 downto 0) := (others => '0');
  signal rd_next, wr_next       : unsigned(31 downto 0) := (others => '0');
  signal rd_left, wr_left       : unsigned(19 downto 0) := (others => '0');
  signal room       : unsigned(G_FIFO_BITS downto 0) := (others => '0');
  signal pending    : unsigned(7 downto 0) := (others => '0');       -- words
  signal unanswered : unsigned(7 downto 0) := (others => '0');       -- write bursts

  signal in_valid   : std_logic;
  signal out_data   : std_logic_vector(63 downto 0);
  signal out_en     : std_logic;
  signal out_empty  : std_logic;
  signal out_count  : unsigned(G_FIFO_BITS downto 0);

  -- pix_clk: a toggle for every 16 words that the filter took
  signal used_count : unsigned(3 downto 0) := (others => '0');
  signal used_tgl   : std_logic := '0';
  signal start_p    : std_logic := '0';

  attribute altera_attribute : string;
  attribute altera_attribute of start_s, used_s : signal is
    "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS";

  function burst_of(left : unsigned(19 downto 0)) return unsigned is
  begin
    if left >= C_BURST then
      return to_unsigned(C_BURST, 5);
    end if;
    return left(4 downto 0);
  end function;

begin

  hold  <= holding;
  done  <= done_tgl;
  error <= failed;

  avr_address    <= std_logic_vector(rd_address);
  avr_burstcount <= std_logic_vector(rd_burst);
  avr_read       <= rd;

  avw_address    <= std_logic_vector(wr_address);
  avw_burstcount <= std_logic_vector(wr_burst);
  avw_write      <= wr;
  avw_writedata  <= out_data;
  avw_byteenable <= (others => '1');

  -- The room for these words was reserved with the request, so it is never full.
  in_valid <= avr_readdatavalid when pending /= 0 else '0';

  read_fifo : entity work.async_fifo
    generic map (WIDTH => 64, ADDR_WIDTH => G_FIFO_BITS)
    port map (
      wr_clk => clk, wr_en => in_valid, wr_data => avr_readdata, wr_full => open,
      rd_clk => pix_clk, rd_en => rd_en, rd_data => rd_data, rd_empty => rd_empty,
      rd_count => open
    );

  -- A burst starts only when all its words are there, so `write` stays high.
  out_en <= '1' when out_empty = '0' and (holding = '1' or (wr = '1' and avw_waitrequest = '0'))
            else '0';

  write_fifo : entity work.async_fifo
    generic map (WIDTH => 64, ADDR_WIDTH => G_FIFO_BITS)
    port map (
      wr_clk => pix_clk, wr_en => wr_en, wr_data => wr_data, wr_full => wr_full,
      rd_clk => clk, rd_en => out_en, rd_data => out_data, rd_empty => out_empty,
      rd_count => out_count
    );

  p_used : process (pix_clk)
  begin
    if rising_edge(pix_clk) then
      start_p <= start;
      if start_p /= start then                           -- the last burst may be shorter
        used_count <= (others => '0');
      elsif rd_en = '1' then
        used_count <= used_count + 1;
        if used_count = C_BURST - 1 then
          used_tgl <= not used_tgl;
        end if;
      end if;
    end if;
  end process;

  p_master : process (clk)
    variable v_room       : unsigned(room'range);
    variable v_pending    : unsigned(pending'range);
    variable v_unanswered : unsigned(unanswered'range);
    variable n            : unsigned(4 downto 0);
  begin
    if rising_edge(clk) then
      start_s <= start_s(0) & start;
      used_s  <= used_s(1 downto 0) & used_tgl;

      v_room       := room;
      v_pending    := pending;
      v_unanswered := unanswered;
      if used_s(2) /= used_s(1) then
        v_room := v_room + 1;
      end if;
      if in_valid = '1' then
        v_pending := v_pending - 1;
      end if;
      if avw_writeresponsevalid = '1' and unanswered /= 0 then
        v_unanswered := v_unanswered - 1;
        if avw_response /= "00" then
          failed <= '1';
        end if;
      end if;

      if rd = '1' then
        if avr_waitrequest = '0' then
          rd <= '0';
        end if;
      elsif rd_left /= 0 and v_room /= 0 and v_pending <= C_PENDING then
        n          := burst_of(rd_left);
        rd         <= '1';
        rd_burst   <= n;
        rd_address <= rd_next;
        rd_next    <= rd_next + 8 * C_BURST;
        rd_left    <= rd_left - n;
        v_room     := v_room - 1;
        v_pending  := v_pending + n;
      end if;

      if wr = '1' then
        if avw_waitrequest = '0' then
          beats <= beats - 1;
          if beats = 1 then
            wr <= '0';
          end if;
        end if;
      elsif wr_left /= 0 and out_count >= burst_of(wr_left) and unanswered /= 255 then
        n            := burst_of(wr_left);
        wr           <= '1';
        wr_burst     <= n;
        beats        <= n;
        wr_address   <= wr_next;
        wr_next      <= wr_next + 8 * C_BURST;
        wr_left      <= wr_left - n;
        v_unanswered := v_unanswered + 1;
      end if;

      if running = '1' and rd = '0' and wr = '0' and rd_left = 0 and wr_left = 0 and
         pending = 0 and unanswered = 0 then
        running  <= '0';
        done_tgl <= not done_tgl;
      end if;

      if running = '0' and start_s(1) /= start_seen then
        start_seen <= start_s(1);
        running    <= '1';
        failed     <= '0';
        rd_next    <= unsigned(base(31 downto 7)) & "0000000";
        wr_next    <= unsigned(base(31 downto 7)) & "0000000";
        wr_left    <= unsigned(words);
        rd_left    <= (others => '0');
        if read_avg = '1' then
          rd_left <= unsigned(words);
        end if;
        v_room     := to_unsigned(C_ROOM, room'length);
      end if;
      room       <= v_room;
      pending    <= v_pending;
      unanswered <= v_unanswered;

      if hold_count /= 0 then
        hold_count <= hold_count - 1;
      else
        holding <= '0';
      end if;
      if rst = '1' then
        holding    <= '1';
        hold_count <= (others => '1');
      end if;
      if rst = '1' or holding = '1' then
        rd         <= '0';
        wr         <= '0';
        running    <= '0';
        rd_left    <= (others => '0');
        wr_left    <= (others => '0');
        pending    <= (others => '0');
        unanswered <= (others => '0');
        start_seen <= start_s(1);
      end if;
    end if;
  end process;

end architecture rtl;
