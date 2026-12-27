--------------------------------------------------------------------------------
-- Entity: sensor_correction
-- Description: Corrects defect pixels and the vignetting of the lens in the raw image of a camera, and measures zones for the white balance.
-- From IPCraft's top level, which does not pass the second clock on to the core. So
-- this file is `managed: false`: change it here if an interface changes.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.sensor_correction_pkg.all;

entity sensor_correction is
  port (
    -- Clock and reset
    clk     : in std_logic;
    rst     : in std_logic;
    pix_clk : in std_logic;

    -- csr (SLAVE)
    avs_address    : in  std_logic_vector(3 downto 0);
    avs_read       : in  std_logic;
    avs_write      : in  std_logic;
    avs_byteenable : in  std_logic_vector(3 downto 0);
    avs_writedata  : in  std_logic_vector(31 downto 0);
    avs_readdata   : out std_logic_vector(31 downto 0);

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
end entity sensor_correction;

architecture rtl of sensor_correction is

  signal regs_sw2hw : t_regs_sw2hw;
  signal regs_hw2sw : t_regs_hw2sw;

begin

  u_avmm : entity work.sensor_correction_avmm
    port map (
      clk => clk, rst => rst,
      avs_address => avs_address, avs_read => avs_read, avs_write => avs_write,
      avs_byteenable => avs_byteenable, avs_writedata => avs_writedata,
      avs_readdata => avs_readdata,
      regs_out => regs_sw2hw, regs_in => regs_hw2sw
    );

  u_core : entity work.sensor_correction_core
    port map (
      clk => clk, rst => rst, pix_clk => pix_clk,
      regs_in => regs_sw2hw, regs_out => regs_hw2sw,
      linear_width => linear_width, linear_lines => linear_lines,
      linear_valid => linear_valid, linear_sof => linear_sof, linear_sat => linear_sat,
      linear_data => linear_data, linear_done => linear_done,
      flat_valid => flat_valid, flat_sof => flat_sof, flat_sat => flat_sat,
      flat_xodd => flat_xodd, flat_yodd => flat_yodd, flat_data => flat_data,
      flat_done => flat_done
    );

end architecture rtl;
