# hps_debug.gdb - load the program, stop at main(), and watch the LED pattern.
#
#   terminal 1:  make gdb-server
#   terminal 2:  make gdb          (or gdb-tui, with the source code on screen)

# Read code from the ELF file: over JTAG each small read takes 0.1 s, and GDB
# needs dozens of them at every stop.
set trust-readonly-sections on
target remote localhost:3333

# MMU and caches off, so that memory reads show the real registers.
monitor arm mcr 15 0 1 0 0 0

# Write the program to the on-chip RAM and set the program counter.
load

# The Cortex-A9 has hardware for breakpoints and for watchpoints. Watch the variable
# from main() on: before, the start-up code clears it.
hbreak main
continue
watch debug_state.led_pattern

# Run until the pattern has changed. The processor stops before the access, also
# when it only reads the pattern, and OpenOCD does not tell GDB that a watchpoint
# was the reason. So a plain `continue` stops at the same instruction again; it
# has to be stepped over.
define next-pattern
  set $old = debug_state.led_pattern
  while debug_state.led_pattern == $old
    disable 2
    stepi
    enable 2
    if debug_state.led_pattern == $old
      continue
    end
  end
  print/x debug_state.led_pattern
end

# Interrupt controller. The buttons have ID 72: bit 8 of ISENABLER2.
define inspect-gic
  printf "GICD_CTLR       "
  x/1xw 0xFFFED000
  printf "GICD_ISENABLER2 "
  x/1xw 0xFFFED108
  printf "priority of 72  "
  x/1xb 0xFFFED448
  printf "target of 72    "
  x/1xb 0xFFFED848
  printf "GICC_CTLR       "
  x/1xw 0xFFFEC100
  printf "GICC_PMR        "
  x/1xw 0xFFFEC104
end

# Registers of the cores: see ip/<core>/docs/ for what they mean. They answer
# only after hps_init() has opened the bridge.
define inspect-leds
  printf "DATA         "
  x/1xw 0xFF200000
  printf "VERSION      "
  x/1xw 0xFF200004
end

define inspect-buttons
  printf "DATA         "
  x/1xw 0xFF201000
  printf "VERSION      "
  x/1xw 0xFF201004
  printf "IRQ_MASK     "
  x/1xw 0xFF201008
  printf "EDGE_CAPTURE "
  x/1xw 0xFF20100C
end

echo \n
echo   next-pattern                    run to the next LED pattern\n
echo   hbreak button_isr               stop at the next button press\n
echo   inspect-gic                     interrupt controller\n
echo   inspect-leds, inspect-buttons   registers of the cores\n
echo   print debug_state               state of the program\n
echo \n
