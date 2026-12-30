# With and without IPCraft

[cvsoc](https://github.com/bleviet/cvsoc) has the same tutorials without generated cores. This page
shows what IPCraft changes, with three phases as examples, and what it does not change.

## Compare a phase yourself

Put both repositories side by side:

```bash
git clone https://github.com/bleviet/cvsoc.git ../cvsoc
make compare PHASE=15            # lines written by hand and generated
make compare PHASE=15 DIFF=1     # the differences of the files written by hand
```

`CVSOC=<path>` names another place for cvsoc.

Read the totals with care. This repository is also organized differently: build files, processor systems
and start-up code are in `common/`, which the command does not count. So less code in "Build and other
files", "Platform Designer system" and "Software" is mostly not the work of IPCraft. The rows about cores
and registers are.

## Phase 15: a core with registers and a bus master

`ddr3_test_master` writes a pattern to memory and checks it. Both versions do the same.

| | cvsoc | here |
|---|---|---|
| Registers and bus interface | in the VHDL, by hand | generated from [`ddr3_test_master.mm.yml`](../ip/ddr3_test_master/ddr3_test_master.mm.yml) |
| Logic | in the same VHDL file | [`ddr3_test_master_core.vhd`](../ip/ddr3_test_master/rtl/ddr3_test_master_core.vhd), without bus or addresses |
| Platform Designer component | by hand, 66 lines | generated |
| Offsets and masks in C | `#define` lines in `main.c` | generated: [`ddr3_test_master_regs.h`](../ip/ddr3_test_master/sw/ddr3_test_master_regs.h) |
| Register documentation | a comment in the VHDL | generated: [the register reference](../ip/ddr3_test_master/docs/ddr3_test_master_registers.md) |
| Test of the registers | none | generated, runs with GHDL |

cvsoc has an IPCraft description of this core too, but generates nothing from it: the VHDL and the C
program there do not depend on it.

A register in cvsoc is in four places that have to agree. This is `STATUS`:

```vhdl
when "011" =>  -- STATUS (0x0C)
  avs_readdata(0) <= done;
  avs_readdata(1) <= has_error;
  avs_readdata(31 downto 16) <= std_logic_vector(error_count);
```

```c
#define DDR3_MASTER_STATUS      (*(volatile uint32_t *)(DDR3_MASTER_BASE + 0x0CUL))
#define STATUS_DONE             (1u << 0)
```

The comment at the top of the VHDL and the documentation are the other two. Here it is in one place:

```yaml
- name: STATUS
  offset: 0x0C
  access: read-only
  description: Result of the last run
  fields:
    - name: DONE
      bits: "[0:0]"
      access: read-only
      description: 1 when the run is complete, 0 again at the next start
```

The logic only knows the name, and so does the driver:

```vhdl
regs_out.status.done <= done;
```

```c
return DDR3_TEST_MASTER_REG(base, STATUS) & DDR3_TEST_MASTER_STATUS_DONE_MASK;
```

**It is not less typing.** cvsoc has 329 lines for this core: 263 of VHDL and 66 for the component. Here
it is 309: 155 of YAML and 154 of VHDL. The gain is what comes in addition: C header, documentation and
register tests that always match the VHDL.

## Phase 04: your own core instead of a ready-made one

cvsoc connects the LEDs with the PIO block of Altera. That needs no VHDL at all and is the shortest way
to eight LEDs. Here `led_controller` does it: 115 lines of YAML and 32 of VHDL.

For LEDs alone this is more effort. It pays when the core shall do more than a PIO can, and it is small
enough to learn how a core is made. The same driver then works with Nios II, Nios V, ARM and Linux,
where cvsoc uses a macro of the Nios software in one phase and an address in the next.

In the FPGA the two are about the same size. The complete design of phase 05, compiled with Quartus 25.1:

| | cvsoc (PIO) | here (`led_controller`) |
|---|---|---|
| Logic (ALMs) | 174 | 164 |
| Registers | 414 | 423 |

## Phase 18: VHDL that was already complete

The camera cores have 3,700 lines of VHDL with their own register decoder. It is the same in both
repositories. IPCraft got a description afterwards, 1,018 lines of YAML, and generates only what is around
the VHDL: component, C header and a reference of 72 registers.

Here nothing guarantees by itself that the description is right. A test therefore compares it with the
VHDL (`ip/testing/register_map.py`).

## What it costs

- **Another tool.** To change a core you need IPCraft. To build the phases you do not: the generated files
  are in the repository.
- **More files to read.** A small core becomes five VHDL files instead of one.
- **Errors in a template are in every core.** The template of IPCraft for Platform Designer once gave a bus
  master four times the intended address, without a message from any tool, and the simulation did not show
  it. Only the board did. It is corrected in IPCraft now, and a test here checks it.

## When it is worth it

| Situation | Recommendation |
|---|---|
| Software uses the registers of your core | yes: hardware, C and documentation cannot drift apart |
| Several processors or systems use the core | yes |
| The registers still change often | yes: one place to change |
| A core without registers, such as `led_blinker` | only for the component and the test bench |
| A ready-made block does the job | use the block |

- [How to add an IP core](howto_add_an_ip_core.md)
- [Architecture](explanation_architecture.md)
