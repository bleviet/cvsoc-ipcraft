--------------------------------------------------------------------------------
-- led_controller_core: the hand-written part of led_controller.
--
-- IPCraft generates the bus wrapper and the registers; this file only says
-- what they do. It is `managed: false`: IPCraft never overwrites it.
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

use work.led_controller_pkg.all;

entity led_controller_core is
  port (
    -- Clock and reset
    clk : in std_logic;
    rst : in std_logic;

    -- Register interface (record-based)
    regs_in : in t_regs_sw2hw; -- SW-writable registers (from bus wrapper)

    -- User ports
    led : out std_logic_vector(7 downto 0)
  );
end entity led_controller_core;

architecture rtl of led_controller_core is
begin

  led <= regs_in.data.led;

end architecture rtl;
