--------------------------------------------------------------------------------
-- temporal_denoise_core: the hand-written part of temporal_denoise.
--
--   raw pixels --> denoise_filter --> clean pixels      pix_clk
--                      |    ^
--                  two FIFOs (denoise_memory)
--                      v    |
--                      DDR3                             clk
--
-- This file connects the two with the registers. Results of the filter cross to clk
-- with a toggle once per frame; they are stable from one toggle to the next.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.temporal_denoise_pkg.all;

entity temporal_denoise_core is
  generic (
    G_MAX_WIDTH : integer := 2592
  );
  port (
    -- Clock and reset
    clk : in std_logic;
    rst : in std_logic;
    pix_clk : in std_logic;

    -- Register interface (record-based)
    regs_in  : in  t_regs_sw2hw; -- SW-writable registers (from bus wrapper)
    regs_out : out t_regs_hw2sw; -- HW status and event pulses (to bus wrapper)

    -- mem (MASTER)
    avr_address            : out std_logic_vector(31 downto 0);
    avr_read               : out std_logic;
    avr_readdata           : in  std_logic_vector(63 downto 0);
    avr_readdatavalid      : in  std_logic;
    avr_waitrequest        : in  std_logic;
    avr_burstcount         : out std_logic_vector(4 downto 0);
    avw_address            : out std_logic_vector(31 downto 0);
    avw_write              : out std_logic;
    avw_byteenable         : out std_logic_vector(7 downto 0);
    avw_writedata          : out std_logic_vector(63 downto 0);
    avw_writeresponsevalid : in  std_logic;
    avw_waitrequest        : in  std_logic;
    avw_response           : in  std_logic_vector(1 downto 0);
    avw_burstcount         : out std_logic_vector(4 downto 0);

    -- raw (CONDUIT)
    raw_start   : in  std_logic;
    raw_width   : in  std_logic_vector(11 downto 0);
    raw_lines   : in  std_logic_vector(11 downto 0);
    raw_valid   : in  std_logic;
    raw_data    : in  std_logic_vector(11 downto 0);
    raw_done    : in  std_logic;

    -- clean (CONDUIT)
    clean_valid : out std_logic;
    clean_data  : out std_logic_vector(11 downto 0);
    clean_sof   : out std_logic;
    clean_eol   : out std_logic;
    clean_done  : out std_logic
  );
end entity temporal_denoise_core;

architecture rtl of temporal_denoise_core is

  signal hold, start, done, error, read_avg : std_logic;
  signal words              : std_logic_vector(19 downto 0);
  signal rd_empty, rd_en    : std_logic;
  signal wr_full, wr_en     : std_logic;
  signal rd_data, wr_data   : std_logic_vector(63 downto 0);

  signal restart_clear : std_logic := '0';
  signal restart_tgl   : std_logic := '0';

  signal st_toggle, st_averaged, st_read_late, st_write_late : std_logic;
  signal st_motion : std_logic_vector(19 downto 0);
  signal st_noise  : std_logic_vector(8 downto 0);
  signal st_s      : std_logic_vector(2 downto 0) := "000";

  signal averaged   : std_logic := '0';
  signal noise      : std_logic_vector(8 downto 0) := (others => '0');
  signal motion     : std_logic_vector(19 downto 0) := (others => '0');
  signal frames     : unsigned(31 downto 0) := (others => '0');
  signal read_late  : unsigned(15 downto 0) := (others => '0');
  signal write_late : unsigned(15 downto 0) := (others => '0');

  attribute altera_attribute : string;
  attribute altera_attribute of st_s : signal is
    "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS";

begin

  regs_out.ctrl_clear.restart_clear <= restart_clear;
  regs_out.status.averaged          <= averaged;
  regs_out.noise.value              <= noise;
  regs_out.frames.count             <= std_logic_vector(frames);
  regs_out.motion.blocks            <= motion;
  regs_out.faults.read_late         <= std_logic_vector(read_late);
  regs_out.faults.write_late        <= std_logic_vector(write_late);

  p_registers : process (clk)
  begin
    if rising_edge(clk) then
      -- RESTART falls one cycle after restart_clear, so do not see it twice.
      restart_clear <= '0';
      if regs_in.ctrl.restart = '1' and restart_clear = '0' then
        restart_clear <= '1';
        restart_tgl   <= not restart_tgl;
      end if;

      st_s <= st_s(1 downto 0) & st_toggle;
      if st_s(2) /= st_s(1) then
        averaged <= st_averaged;
        noise    <= st_noise;
        motion   <= st_motion;
        if st_averaged = '1' then
          frames <= frames + 1;
        end if;
        if st_read_late = '1' then
          read_late <= read_late + 1;
        end if;
        if st_write_late = '1' then
          write_late <= write_late + 1;
        end if;
      end if;

      if rst = '1' then
        restart_clear <= '0';
        averaged      <= '0';
        noise         <= (others => '0');
        motion        <= (others => '0');
        frames        <= (others => '0');
        read_late     <= (others => '0');
        write_late    <= (others => '0');
      end if;
    end if;
  end process;

  filter_inst : entity work.denoise_filter
    generic map (G_MAX_WIDTH => G_MAX_WIDTH)
    port map (
      clk => pix_clk, hold => hold,
      enable => regs_in.ctrl.enable, strength => regs_in.strength.frames,
      restart_tgl => restart_tgl,
      raw_start => raw_start, raw_width => raw_width, raw_lines => raw_lines,
      raw_valid => raw_valid, raw_data => raw_data, raw_done => raw_done,
      clean_valid => clean_valid, clean_data => clean_data, clean_sof => clean_sof,
      clean_eol => clean_eol, clean_done => clean_done,
      mem_start => start, mem_words => words, mem_read => read_avg,
      mem_done => done, mem_error => error,
      rd_empty => rd_empty, rd_data => rd_data, rd_en => rd_en,
      wr_full => wr_full, wr_data => wr_data, wr_en => wr_en,
      st_toggle => st_toggle, st_averaged => st_averaged, st_motion => st_motion,
      st_noise => st_noise, st_read_late => st_read_late, st_write_late => st_write_late
    );

  memory_inst : entity work.denoise_memory
    port map (
      clk => clk, rst => rst, base => regs_in.base_addr.value, hold => hold,
      avr_address => avr_address, avr_burstcount => avr_burstcount,
      avr_read => avr_read, avr_readdata => avr_readdata,
      avr_readdatavalid => avr_readdatavalid, avr_waitrequest => avr_waitrequest,
      avw_address => avw_address, avw_burstcount => avw_burstcount,
      avw_write => avw_write, avw_writedata => avw_writedata,
      avw_byteenable => avw_byteenable, avw_waitrequest => avw_waitrequest,
      avw_writeresponsevalid => avw_writeresponsevalid, avw_response => avw_response,
      pix_clk => pix_clk, start => start, words => words, read_avg => read_avg,
      done => done, error => error,
      rd_empty => rd_empty, rd_data => rd_data, rd_en => rd_en,
      wr_full => wr_full, wr_data => wr_data, wr_en => wr_en
    );

end architecture rtl;
