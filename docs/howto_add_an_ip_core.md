# How to add an IP core

This guide adds `led_dimmer`, which sets the brightness of the LEDs, and uses it in a
phase. All commands run in `ip/`.

You can create the YAML files in VS Code with **IPCraft: New IP Core + Register Map**
and edit them there, too. The text is shown here because it is short.

## 1. Describe the registers

`led_dimmer/led_dimmer.mm.yml`:

```yaml
- name: LED_DIMMER_CSR
  description: Registers of the LED dimmer
  addressBlocks:
    - name: CSR
      baseAddress: 0
      usage: register
      access: read-write
      defaultRegWidth: 32
      registers:
        - name: LEVEL
          offset: 0x00
          access: read-write
          description: Brightness of all LEDs
          fields:
            - name: VALUE
              bits: "[7:0]"
              access: read-write
              resetValue: 0
              description: 0 is off, 255 is brightest
```

A core without registers has no `.mm.yml`; see `led_blinker`.

## 2. Describe the interfaces

`led_dimmer/led_dimmer.ip.yml`:

```yaml
apiVersion: "1.4"
vlnv:
  vendor: cvsoc
  library: led
  name: led_dimmer
  version: 1.0.0
  versionScheme: major.minor.patch
scaffold_pack: cvsoc
description: Dims the LEDs with pulse width modulation.
targets:
  - quartus

clocks:
  - name: clk
    direction: in
    frequency: 50MHz
    associatedReset: rst

resets:
  - name: rst
    direction: in
    polarity: activeHigh
    associatedClock: clk

ports:
  - name: led
    direction: out
    width: 8
    description: LED outputs

busInterfaces:
  - name: csr
    type: ipcraft:busif:avalon_mm:1.0
    mode: slave
    physicalPrefix: avs_
    associatedClock: clk
    associatedReset: rst
    memoryMapRef: LED_DIMMER_CSR
    useOptionalPorts: [address, read, write, byteenable, writedata, readdata]
    portWidthOverrides:
      address: 1

memoryMaps:
  import: led_dimmer.mm.yml

fileSets:
  - name: RTL_Sources
    files:
      - { path: rtl/led_dimmer_pkg.vhd, type: vhdl }
      - { path: rtl/led_dimmer_regs.vhd, type: vhdl }
      - { path: rtl/led_dimmer_core.vhd, type: vhdl, managed: false }
      - { path: rtl/led_dimmer_avmm.vhd, type: vhdl }
      - { path: rtl/led_dimmer.vhd, type: vhdl }
  - name: Simulation_Resources
    files:
      - { path: tb/led_dimmer_behavior.py, type: python, managed: false }
      - { path: tb/test_led_dimmer_behavior.py, type: python, managed: false }
```

`scaffold_pack: cvsoc` selects which files are generated
(`.vscode/ipcraft/packs/cvsoc/`). `managed: false` marks files that are yours:
IPCraft never creates or changes them.

Keep the names `clk`, `rst` and `csr`. `add_core` connects them in Platform Designer.

## 3. Generate

```bash
make generate CORE=led_dimmer
```

## 4. Write the logic

`led_dimmer/rtl/led_dimmer_core.vhd` is the only VHDL file that you write. IPCraft generates the
bus, the registers and the top level `rtl/led_dimmer.vhd`, which contains your entity. The
registers arrive as a record: field `VALUE` of register `LEVEL` is `regs_in.level.value`.

```vhdl
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.led_dimmer_pkg.all;

entity led_dimmer_core is
  port (
    clk     : in  std_logic;
    rst     : in  std_logic;
    regs_in : in  t_regs_sw2hw;
    led     : out std_logic_vector(7 downto 0)
  );
end entity led_dimmer_core;

architecture rtl of led_dimmer_core is
  signal count : unsigned(7 downto 0) := (others => '0');
begin

  process (clk)
  begin
    if rising_edge(clk) then
      count <= count + 1;
      led   <= (others => '0');
      if count < unsigned(regs_in.level.value) then
        led <= (others => '1');
      end if;
    end if;
  end process;

end architecture rtl;
```

## 5. Test it

IPCraft has generated a test of the registers. What the core does with them is your
test, `led_dimmer/tb/led_dimmer_behavior.py`:

```python
import cocotb
from avalon import Registers, start
from cocotb.triggers import FallingEdge


@cocotb.test()
async def test_level_is_the_duty_cycle(dut):
    regs = Registers(dut)
    await start(dut)
    for level in (0, 64, 255):
        await regs.write("LEVEL", VALUE=level)
        on = 0
        for _ in range(256):
            await FallingEdge(dut.clk)
            on += int(dut.led.value) == 0xFF
        assert on == level
```

And `led_dimmer/tb/test_led_dimmer_behavior.py`, which makes pytest find it:

```python
from behavior import behavior_tests

test_behavior = behavior_tests(__file__)
```

```bash
make test CORE=led_dimmer        # 2 passed
make verify CORE=led_dimmer      # up to date
```

`make test CORE=led_dimmer WAVES=1` writes a waveform (GHW) to `ip/.sim/led_dimmer/`, `WAVES=ghw,vcd` a VCD file as well.

## 6. Use it in a phase

Three files change, here in a copy of `05_hps_led`:

- `Makefile`: `CORES := led_dimmer`
- `qsys/system.tcl`:

  ```tcl
  add_core      dimmer led_dimmer 0x00000000
  export_signal led dimmer.led
  ```

- `software/app/main.c`, with the generated header:

  ```c
  #include "led_dimmer_regs.h"

  *(volatile uint32_t *)(HPS_LW_BRIDGE_BASE + LED_DIMMER_LEVEL_OFFSET) = 32;
  ```

For more than one register access, write a small driver `sw/led_dimmer.h` like those of
the other cores, and list it in the `fileSets` with `managed: false`.

## 7. Track the versions of the register map

Once others use the core, a change of its registers should not happen by accident. Add
a `VERSION` register like the one in `led_controller.mm.yml` and an empty history to the
end of the map, then record the first version:

```yaml
  versionHistory: { registerSets: {}, versions: [] }
```

```bash
make generate CORE=led_dimmer POLICY=adopt
```

From now on [changing the registers](howto_change_registers.md) needs a new version.
