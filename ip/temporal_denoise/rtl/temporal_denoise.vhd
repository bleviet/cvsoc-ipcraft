

--------------------------------------------------------------------------------
-- Entity: temporal_denoise
-- Description: Averages the frames of a camera over time, and starts again where something moves. The average is in the DDR3.
-- From IPCraft's top level, which does not pass the second clock on to the core. So
-- this file is `managed: false`: change it here if an interface changes.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.temporal_denoise_pkg.all;

entity temporal_denoise is
  generic (
    G_MAX_WIDTH : integer := 2592
  );
  port (
    -- Clock and reset
    clk : in std_logic;
    rst : in std_logic;
    pix_clk : in std_logic;


    -- csr (SLAVE)
    avs_address    : in  std_logic_vector(3 downto 0);
    avs_read       : in  std_logic;
    avs_write      : in  std_logic;
    avs_byteenable : in  std_logic_vector(3 downto 0);
    avs_writedata  : in  std_logic_vector(31 downto 0);
    avs_readdata   : out std_logic_vector(31 downto 0);

    -- average_in, average_out (MASTER)
    avr_address    : out std_logic_vector(31 downto 0);
    avr_read       : out std_logic;
    avr_readdata   : in  std_logic_vector(63 downto 0);
    avr_readdatavalid : in  std_logic;
    avr_waitrequest : in  std_logic;
    avr_burstcount : out std_logic_vector(4 downto 0);
    avw_address    : out std_logic_vector(31 downto 0);
    avw_write      : out std_logic;
    avw_byteenable : out std_logic_vector(7 downto 0);
    avw_writedata  : out std_logic_vector(63 downto 0);
    avw_writeresponsevalid : in  std_logic;
    avw_waitrequest : in  std_logic;
    avw_response   : in  std_logic_vector(1 downto 0);
    avw_burstcount : out std_logic_vector(4 downto 0);

    -- raw (CONDUIT)
    raw_start      : in  std_logic;
    raw_width      : in  std_logic_vector(11 downto 0);
    raw_lines      : in  std_logic_vector(11 downto 0);
    raw_valid      : in  std_logic;
    raw_data       : in  std_logic_vector(11 downto 0);
    raw_done       : in  std_logic;

    -- clean (CONDUIT)
    clean_valid    : out std_logic;
    clean_data     : out std_logic_vector(11 downto 0);
    clean_sof      : out std_logic;
    clean_eol      : out std_logic;
    clean_done     : out std_logic
    );
end entity temporal_denoise;

architecture rtl of temporal_denoise is



    -- Internal register signals
  signal regs_sw2hw : t_regs_sw2hw;
  signal regs_hw2sw : t_regs_hw2sw;

begin

    ----------------------------------------------------------------------------
    -- Bus Wrapper Instance
    ----------------------------------------------------------------------------
    u_avmm : entity work.temporal_denoise_avmm
    port map (
      clk => clk,
      rst => rst,

      avs_address    => avs_address,
      avs_read       => avs_read,
      avs_write      => avs_write,
      avs_byteenable => avs_byteenable,
      avs_writedata  => avs_writedata,
      avs_readdata   => avs_readdata,
      regs_out => regs_sw2hw,
      regs_in  => regs_hw2sw
    );

    ----------------------------------------------------------------------------
    -- Core Logic Instance
    ----------------------------------------------------------------------------
    u_core : entity work.temporal_denoise_core
    generic map (
      G_MAX_WIDTH => G_MAX_WIDTH
    )
    port map (
      clk => clk,
      rst => rst,
      pix_clk => pix_clk,
      regs_in  => regs_sw2hw,
      regs_out => regs_hw2sw,

      -- mem
      avr_address    => avr_address,
      avr_read       => avr_read,
      avr_readdata   => avr_readdata,
      avr_readdatavalid => avr_readdatavalid,
      avr_waitrequest => avr_waitrequest,
      avr_burstcount => avr_burstcount,
      avw_address    => avw_address,
      avw_write      => avw_write,
      avw_byteenable => avw_byteenable,
      avw_writedata  => avw_writedata,
      avw_writeresponsevalid => avw_writeresponsevalid,
      avw_waitrequest => avw_waitrequest,
      avw_response   => avw_response,
      avw_burstcount => avw_burstcount,

      -- raw
      raw_start      => raw_start,
      raw_width      => raw_width,
      raw_lines      => raw_lines,
      raw_valid      => raw_valid,
      raw_data       => raw_data,
      raw_done       => raw_done,

      -- clean
      clean_valid    => clean_valid,
      clean_data     => clean_data,
      clean_sof      => clean_sof,
      clean_eol      => clean_eol,
      clean_done     => clean_done
    );

end architecture rtl;
