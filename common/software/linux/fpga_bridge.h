/*
 * fpga_bridge.h - reach the cores in the FPGA from a Linux program.
 *
 *   uintptr_t bridge = fpga_bridge_open(NULL);
 *   led_write(bridge + LEDS, 0xA5);        // LEDS: address in qsys/system.tcl
 *
 * This maps the lightweight HPS-to-FPGA bridge, address 0xFF200000, through
 * /dev/mem. The program must run as root, and the FPGA must have a design that
 * answers: otherwise the first access blocks the processor.
 */
#ifndef FPGA_BRIDGE_H
#define FPGA_BRIDGE_H

#include <stdint.h>

#define FPGA_BRIDGE_ADDRESS 0xFF200000u

/*
 * With a file name, the registers are plain memory in this file instead: that is
 * how the tests run the programs on a PC. Prints a message and returns 0 if it
 * fails.
 */
uintptr_t fpga_bridge_open(const char *simulation_file);

void fpga_bridge_close(uintptr_t bridge);

#endif
