# CLAUDE.md

Tutorials for the Terasic DE10-Nano (Cyclone V SoC), ported from cvsoc, with all IP cores described in
IPCraft YAML. Read `docs/explanation_architecture.md` before changing the structure.

## Commands

```bash
make help; make phases                     # overview
make verify                                # generated files of the cores up to date?
make test-ip                               # GHDL simulations; one core: make -C ip test CORE=<core>
make test                                  # network phases on the PC
make -C <phase> compile check_timing       # one FPGA design: 2 to 10 minutes
make -C ip generate CORE=<core> [POLICY=adopt|overwrite]
make -C <phase> compile HDL=systemverilog  # with the cores of ip_sv/, in build-sv/: 00, 01, 05, 07, 15, 18
make -C ip_sv test [REFERENCE=1]           # SystemVerilog cores; 1: compare with VHDL at every clock edge
make -C <phase> test-registers             # on the board: registers of the cores of 05, 07, 15
make compare PHASE=15 [DIFF=1]             # a phase here and in ../cvsoc
make -C 11_ethernet_hps_led debug-server   # a Linux program on the board for GDB (F5 in VS Code)
make intellisense                          # .intellisense/ for VS Code: how each C file is compiled
make -C 18_gige_camera firmware            # signed update; common/software/firmware_update/
make -C 19_opcua_secure_update sim         # a board on this PC; make update-v2 BOARD=localhost
make -C workbench test site                # steps and pages of the browser interface
```

The comment at the top of each `common/make/*.mk` and each phase `Makefile` lists its targets.

## Rules

- Registers are defined in `ip/<core>/<core>.mm.yml` only. Never edit generated files, never write an
  offset or mask by hand: C code uses `sw/<core>_regs.h` through the driver `sw/<core>.h`.
- Files that you write in a core folder must be in its `.ip.yml` with `managed: false`. Otherwise
  `make verify` reports them. Do not leave simulator output there.
- A phase contains only what is special about it. Put shared things into `common/`.
- Build output goes to `<phase>/build/` only, with `HDL=systemverilog` to `<phase>/build-sv/`.
- `ip_sv/` has only RTL and `_hw.tcl`. Registers, drivers, documentation and tests are those of `ip/`. After a change of a
  core or its registers, change and generate both, then `make -C ip_sv test REFERENCE=1`.
- The workbench (`workbench/`, `docs-site/`) shows the tutorials with Run buttons. If you change a target
  or a file name, change `workbench/steps/<phase>.json` too. `<!-- run: id -->` in a README is the place
  of a step. A new Markdown file must be added to `docs-site/pages.mjs`, a new step to
  `docs-site/src/board/scenes.ts` (what the 3D board shows; `docs/explanation_live_view.md`).

## Traps

- The `ipcraft` command does not find the scaffold packs of the workspace. Use `ip/Makefile`, which
  passes `--pack`.
- Platform Designer calls byte addresses `SYMBOLS`. IPCraft's own template writes `BYTES`, which is taken
  for `WORDS` without a message: a master then uses 4 times the address. The packs here correct it
  (`altera_hw_tcl.j2`), and `ip/testing/test_platform_designer.py` checks it. Simulation does not show it.
- Templates of IPCraft are Nunjucks, not Jinja2: `{% for x in list if … %}` takes the condition for the whole list,
  without a message. Write an `{% if %}` inside the loop.
- IPCraft drops a conduit signal named `clk` or `reset` without a message.
- IPCraft takes a register name that is a reserved word of VHDL (`SELECT`) without a message; GHDL rejects the file.
- IPCraft does not create a file that the `.ip.yml` lists as `managed: false`. Write it yourself.
- Buildroot passes `CFLAGS` and `CPPFLAGS` on the make command line. Programs for Linux use
  `PROGRAM_CPPFLAGS` (`common/software/linux/program.mk`). `make app-cross` does not show such errors,
  `make buildroot` does.
- Nios II programs must be linked with `-msys-crt0` and `-msys-lib` (`nios2.mk`). Otherwise gcc takes its own
  start code: the program runs, but initial values are missing and interrupts stay off.
- Before the FPGA is loaded, every core must have stopped using the memory, and the bridges must be closed in both
  directions. Otherwise the ARM bus can stop, also for JTAG, and only a power cycle helps. In phase 18
  `camd --stop-fpga` does the first (`hdmi_preview` reads on without `SHOW`). `fpga_load` closes the bridges, but the one on older SD cards does not: phase 18
  brings its own (`make -C 18_gige_camera loader`).
- `.keys/update.pem` signs updates (`common/make/firmware_update.mk`). Never commit or delete it: boards accept no other key.
- `.keys/opcua/` has the CA that boards of phase 19 trust. The same rule.
- Quartus finds a SystemVerilog module from VHDL only through a component declaration, not with `entity work.x`.
- Not `AS` and `NAME` as variables of a Makefile: `make` has the assembler in `AS`, WSL the computer in `NAME`.
- With a direct cable the board has a new random IPv6 address at every start, which WSL2 cannot reach. SSH only
  through `common/scripts/board-ssh.sh` (`BOARD=auto`).
- JTAG only through the `make` targets: two `jtagd` of different Quartus versions fight for the USB-Blaster.
- Platform Designer has an old Tcl: no `eq` and `ne`.
- Designs with the HPS need the compile flow of `hps_system.mk` (DDR3 pins between synthesis and
  fitting). `quartus_sh --flow compile` does not work for them.
- Nios II needs Quartus 23.1, Nios V 25.1. The Nios V needs a license file, or Quartus writes no `.sof`
  (`fpga.mk` reports it), and the RiscFree tools for its firmware.
- Buildroot 2024.11.1 does not build with gcc 15. `linux.mk` looks for an older one.
- `04b_niosv_led` has `SEED 2`: other seeds may miss a hold time by 0.1 ns.
- In `QTOOL` and `SWTOOL` use `$(QROOT)`, not `$(REPO_ROOT)`: they may run in Docker.

## Conventions

LF, final newline, 2 spaces in VHDL and C, tabs in Makefiles. Commits: Conventional Commits with the
folder as scope. Docs: the README of a phase is its tutorial; `docs/` has `howto_*` and `explanation_*`.
