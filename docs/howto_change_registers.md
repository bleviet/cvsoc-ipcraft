# How to change the registers of a core

The memory map `ip/<core>/<core>.mm.yml` is the only place where registers are
defined. VHDL, C header, documentation and tests follow from it.

This guide is for cores with the scaffold pack `cvsoc`. In a core with `cvsoc-rtl`
you change the VHDL yourself, too: see [the last section](#cores-with-hand-written-registers).

1. **Change the memory map.** Open the `.mm.yml` in VS Code, which shows IPCraft's
   register editor, or edit the text.

2. **Raise the version** in the `.ip.yml`, for example from `1.0.0` to `1.1.0`. Software
   can read it from the `VERSION` register.

3. **Generate:**

   ```bash
   cd ip
   make generate CORE=led_controller
   ```

   This fails with `register layout changed since version 1.0.0`. The memory map has a
   history of the layout of every version, so that nobody changes a layout by accident.
   Confirm the change:

   ```bash
   make generate CORE=led_controller POLICY=adopt
   ```

   If version 1.0.0 was never used anywhere, keep the version and use
   `POLICY=overwrite` instead.

4. **Use the new register** in `rtl/<core>_core.vhd`: a field that software writes is
   `regs_in.<register>.<field>`, one that the hardware sets is
   `regs_out.<register>.<field>`. If the core gets its first field of a kind, its
   ports change: IPCraft does not touch your file, so compare it with the instance in
   `rtl/<core>.vhd`. Then update the driver `sw/<core>.h`.

5. **Test:**

   ```bash
   make test CORE=led_controller
   make verify
   ```

6. **Rebuild the phases** that use the core. `make` in a phase notices the change.

If the core needs more address bits, raise `portWidthOverrides: address:` in the
`.ip.yml`. It counts registers, not bytes: 1 bit for two registers, 3 bits for eight.

## Cores with hand-written registers

For `cam_frame_writer` and `hdmi_preview` the YAML describes registers that the VHDL
implements itself. Change both. `make test CORE=<core>` compares them: reset values,
writable fields, bits that the map does not mention and registers at a wrong offset
make the test fail.
