/*
 * fpga_led.c - show patterns on the LEDs from a Linux program.
 *
 *   fpga_led                    all patterns, one after the other
 *   fpga_led 0xAA               set the LEDs and end
 *   fpga_led --pattern chase    one pattern, until Ctrl+C
 *   fpga_led --help
 */

#include <errno.h>
#include <getopt.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "fpga_bridge.h"
#include "led_controller.h"

/* Address of the core on the bridge: see 05_hps_led/qsys/system.tcl */
#define LEDS 0x0000

struct pattern {
  const char *name;
  unsigned length;
  uint8_t steps[16];
};

static const struct pattern patterns[] = {
  { "chase", 8, { 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80 } },
  { "breathe", 16, { 0x01, 0x03, 0x07, 0x0F, 0x1F, 0x3F, 0x7F, 0xFF,
                     0x7F, 0x3F, 0x1F, 0x0F, 0x07, 0x03, 0x01, 0x00 } },
  { "stripes", 2, { 0xAA, 0x55 } },
  { "blink", 2, { 0xFF, 0x00 } },
};
#define PATTERN_COUNT (sizeof(patterns) / sizeof(patterns[0]))

static volatile sig_atomic_t running = 1;

static void stop(int signal_number)
{
  (void)signal_number;
  running = 0;
}

static void show(uintptr_t leds, const struct pattern *pattern, unsigned step_ms)
{
  for (unsigned i = 0; i < pattern->length && running; i++) {
    led_write(leds, pattern->steps[i]);
    usleep(step_ms * 1000);
  }
}

static void usage(FILE *out)
{
  fprintf(out,
          "Usage: fpga_led [options] [value]\n"
          "  value              set the LEDs to this value, e.g. 0xAA, and end\n"
          "  -p, --pattern NAME chase, breathe, stripes, blink or all (default)\n"
          "  -s, --speed MS     time per step in milliseconds (default 100)\n"
          "  -m, --mock-mem F   use the file F instead of the FPGA, to try it on a PC\n");
}

int main(int argc, char *argv[])
{
  static const struct option options[] = {
    { "pattern", required_argument, NULL, 'p' },
    { "speed", required_argument, NULL, 's' },
    { "mock-mem", required_argument, NULL, 'm' },
    { "help", no_argument, NULL, 'h' },
    { NULL, 0, NULL, 0 },
  };
  const char *name = "all", *simulation_file = NULL;
  int step_ms = 100, option;

  while ((option = getopt_long(argc, argv, "p:s:m:h", options, NULL)) != -1) {
    switch (option) {
    case 'p': name = optarg; break;
    case 's': step_ms = atoi(optarg); break;
    case 'm': simulation_file = optarg; break;
    case 'h': usage(stdout); return 0;
    default: usage(stderr); return 1;
    }
  }

  const struct pattern *selected = NULL;
  for (unsigned i = 0; i < PATTERN_COUNT; i++) {
    if (strcmp(name, patterns[i].name) == 0) {
      selected = &patterns[i];
    }
  }
  if ((!selected && strcmp(name, "all") != 0) || step_ms <= 0) {
    usage(stderr);
    return 1;
  }

  unsigned long value = 0;
  if (optind < argc) {
    char *end;
    value = strtoul(argv[optind], &end, 0);
    if (*end != '\0' || end == argv[optind] || value > 0xFF) {
      fprintf(stderr, "Error: %s is not a value from 0 to 0xFF\n", argv[optind]);
      return 1;
    }
  }

  uintptr_t bridge = fpga_bridge_open(simulation_file);
  if (!bridge) {
    return 1;
  }
  uintptr_t leds = bridge + LEDS;
  uint32_t version = led_version(leds);
  printf("led_controller %u.%u.%u, LEDs are 0x%02X\n", (unsigned)(version >> 16 & 0xFF),
         (unsigned)(version >> 8 & 0xFF), (unsigned)(version & 0xFF), (unsigned)led_read(leds));

  if (optind < argc) {
    led_write(leds, (uint32_t)value);
  } else {
    printf("Pattern: %s. Ctrl+C stops it.\n", name);
    signal(SIGINT, stop);
    signal(SIGTERM, stop);
    while (running) {
      for (unsigned i = 0; i < PATTERN_COUNT && running; i++) {
        if (!selected || selected == &patterns[i]) {
          show(leds, &patterns[i], (unsigned)step_ms);
        }
      }
    }
    led_write(leds, 0);
  }
  fpga_bridge_close(bridge);
  return 0;
}
