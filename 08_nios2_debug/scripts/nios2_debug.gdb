# nios2_debug.gdb - load the firmware and stop at the first call of set_led().
#
#   terminal 1:  make gdb-server
#   terminal 2:  make gdb          (or gdb-tui, with the source code on screen)

# The first answers of nios2-gdb-server take a few seconds.
set remotetimeout 30
target remote localhost:2345

# Write the program to the on-chip RAM of the processor.
load

# The program is in RAM, so GDB can put as many breakpoints as it likes into it.
# The Nios II/e has no hardware for watchpoints: use `break process_button`.
break set_led

# Registers of the cores: see ip/<core>/docs/ for what they mean.
define inspect-leds
  printf "DATA         "
  x/1xw 0x10010
  printf "VERSION      "
  x/1xw 0x10014
end

define inspect-buttons
  printf "DATA         "
  x/1xw 0x10020
  printf "VERSION      "
  x/1xw 0x10024
  printf "IRQ_MASK     "
  x/1xw 0x10028
  printf "EDGE_CAPTURE "
  x/1xw 0x1002C
end

echo \n
echo   inspect-leds, inspect-buttons   registers of the cores\n
echo   print debug_state               state of the program\n
echo   x/20ub &patterns                the pattern table\n
echo   continue, step, next, finish    run\n
echo \n

continue
