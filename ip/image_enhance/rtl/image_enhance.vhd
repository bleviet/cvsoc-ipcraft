--------------------------------------------------------------------------------
-- Entity: image_enhance
-- Description: Improves the look of a camera image. Sharpening, local tone mapping and a 3D color table. Also measures histograms and tiles.
-- From IPCraft's top level, which does not pass the second clock on to the core. So
-- this file is `managed: false`: change it here if an interface changes.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.image_enhance_pkg.all;

entity image_enhance is
  port (
    -- Clock and reset
    clk     : in std_logic;
    rst     : in std_logic;
    pix_clk : in std_logic;

    -- csr (SLAVE)
    avs_address    : in  std_logic_vector(4 downto 0);
    avs_read       : in  std_logic;
    avs_write      : in  std_logic;
    avs_byteenable : in  std_logic_vector(3 downto 0);
    avs_writedata  : in  std_logic_vector(31 downto 0);
    avs_readdata   : out std_logic_vector(31 downto 0);

    -- rgb (CONDUIT)
    rgb_width : in  std_logic_vector(11 downto 0);
    rgb_lines : in  std_logic_vector(11 downto 0);
    rgb_valid : in  std_logic;
    rgb_sof   : in  std_logic;
    rgb_eol   : in  std_logic;
    rgb_r     : in  std_logic_vector(11 downto 0);
    rgb_g     : in  std_logic_vector(11 downto 0);
    rgb_b     : in  std_logic_vector(11 downto 0);
    rgb_done  : in  std_logic;

    -- graded (CONDUIT)
    graded_valid : out std_logic;
    graded_sof   : out std_logic;
    graded_eol   : out std_logic;
    graded_r     : out std_logic_vector(11 downto 0);
    graded_g     : out std_logic_vector(11 downto 0);
    graded_b     : out std_logic_vector(11 downto 0);
    graded_done  : out std_logic
  );
end entity image_enhance;

architecture rtl of image_enhance is

  signal regs_sw2hw : t_regs_sw2hw;
  signal regs_hw2sw : t_regs_hw2sw;

begin

  u_avmm : entity work.image_enhance_avmm
    port map (
      clk => clk, rst => rst,
      avs_address => avs_address, avs_read => avs_read, avs_write => avs_write,
      avs_byteenable => avs_byteenable, avs_writedata => avs_writedata,
      avs_readdata => avs_readdata,
      regs_out => regs_sw2hw, regs_in => regs_hw2sw
    );

  u_core : entity work.image_enhance_core
    port map (
      clk => clk, rst => rst, pix_clk => pix_clk,
      regs_in => regs_sw2hw, regs_out => regs_hw2sw,
      rgb_width => rgb_width, rgb_lines => rgb_lines, rgb_valid => rgb_valid,
      rgb_sof => rgb_sof, rgb_eol => rgb_eol, rgb_r => rgb_r, rgb_g => rgb_g,
      rgb_b => rgb_b, rgb_done => rgb_done, graded_valid => graded_valid,
      graded_sof => graded_sof, graded_eol => graded_eol, graded_r => graded_r,
      graded_g => graded_g, graded_b => graded_b, graded_done => graded_done
    );

end architecture rtl;
