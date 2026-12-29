--------------------------------------------------------------------------------
-- 07_hps_interrupts: HPS system from Platform Designer,
-- the buttons interrupt the ARM program, which drives the LEDs.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

entity de10_nano_top is
  port (
    fpga_clk1_50 : in    std_logic;
    key          : in    std_logic_vector(1 downto 0); -- low while pressed
    led          : out   std_logic_vector(7 downto 0);

    -- DDR3 of the HPS. Quartus assigns these pins itself.
    hps_ddr3_addr    : out   std_logic_vector(14 downto 0);
    hps_ddr3_ba      : out   std_logic_vector(2 downto 0);
    hps_ddr3_cas_n   : out   std_logic;
    hps_ddr3_ck_p    : out   std_logic;
    hps_ddr3_ck_n    : out   std_logic;
    hps_ddr3_cke     : out   std_logic;
    hps_ddr3_cs_n    : out   std_logic;
    hps_ddr3_dm      : out   std_logic_vector(3 downto 0);
    hps_ddr3_dq      : inout std_logic_vector(31 downto 0);
    hps_ddr3_dqs_p   : inout std_logic_vector(3 downto 0);
    hps_ddr3_dqs_n   : inout std_logic_vector(3 downto 0);
    hps_ddr3_odt     : out   std_logic;
    hps_ddr3_ras_n   : out   std_logic;
    hps_ddr3_reset_n : out   std_logic;
    hps_ddr3_we_n    : out   std_logic;
    hps_ddr3_rzq     : in    std_logic
  );
end entity de10_nano_top;

architecture rtl of de10_nano_top is

  -- A component, not `entity work.x`: that finds only VHDL, not the core of ip_sv/.
  component virtual_buttons is
    port (
      clk      : in    std_logic;
      pin_n    : in    std_logic_vector(1 downto 0);
      button_n : out   std_logic_vector(1 downto 0)
    );
  end component virtual_buttons;

  -- Generated from qsys/system.tcl. The HPS resets the cores, so there is no
  -- reset input.
  component hps_system is
    port (
      clk_clk            : in    std_logic;
      led_led            : out   std_logic_vector(7 downto 0);
      button_button_n    : in    std_logic_vector(1 downto 0);
      memory_mem_a       : out   std_logic_vector(14 downto 0);
      memory_mem_ba      : out   std_logic_vector(2 downto 0);
      memory_mem_ck      : out   std_logic;
      memory_mem_ck_n    : out   std_logic;
      memory_mem_cke     : out   std_logic;
      memory_mem_cs_n    : out   std_logic;
      memory_mem_ras_n   : out   std_logic;
      memory_mem_cas_n   : out   std_logic;
      memory_mem_we_n    : out   std_logic;
      memory_mem_reset_n : out   std_logic;
      memory_mem_dq      : inout std_logic_vector(31 downto 0);
      memory_mem_dqs     : inout std_logic_vector(3 downto 0);
      memory_mem_dqs_n   : inout std_logic_vector(3 downto 0);
      memory_mem_odt     : out   std_logic;
      memory_mem_dm      : out   std_logic_vector(3 downto 0);
      memory_oct_rzqin   : in    std_logic
    );
  end component hps_system;

  signal button_n : std_logic_vector(1 downto 0);

begin

  -- The buttons, which the workbench can also press over the USB-Blaster
  virtual_buttons_inst : component virtual_buttons
    port map (
      clk      => fpga_clk1_50,
      pin_n    => key,
      button_n => button_n
    );

  hps_system_inst : hps_system
    port map (
      clk_clk            => fpga_clk1_50,
      led_led            => led,
      button_button_n    => button_n,
      memory_mem_a       => hps_ddr3_addr,
      memory_mem_ba      => hps_ddr3_ba,
      memory_mem_ck      => hps_ddr3_ck_p,
      memory_mem_ck_n    => hps_ddr3_ck_n,
      memory_mem_cke     => hps_ddr3_cke,
      memory_mem_cs_n    => hps_ddr3_cs_n,
      memory_mem_ras_n   => hps_ddr3_ras_n,
      memory_mem_cas_n   => hps_ddr3_cas_n,
      memory_mem_we_n    => hps_ddr3_we_n,
      memory_mem_reset_n => hps_ddr3_reset_n,
      memory_mem_dq      => hps_ddr3_dq,
      memory_mem_dqs     => hps_ddr3_dqs_p,
      memory_mem_dqs_n   => hps_ddr3_dqs_n,
      memory_mem_odt     => hps_ddr3_odt,
      memory_mem_dm      => hps_ddr3_dm,
      memory_oct_rzqin   => hps_ddr3_rzq
    );

end architecture rtl;
