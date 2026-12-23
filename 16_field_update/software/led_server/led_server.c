/*
 * led_server.c - the LED server of 11_ethernet_hps_led, as a program that can be
 * updated: it has a version number and shows a pattern of its own when it starts,
 * so you can see on the board which version runs.
 */

#include <getopt.h>
#include <stdio.h>
#include <stdlib.h>

#include "fpga_bridge.h"
#include "led_controller.h"
#include "led_protocol.h"
#include "udp_server.h"

#define DEFAULT_PORT 5005

/* Address of the core on the bridge: see 05_hps_led/qsys/system.tcl */
#define LEDS 0x0000

int main(int argc, char *argv[])
{
  static const struct option options[] = {
    { "port", required_argument, NULL, 'p' },
    { "mock-mem", required_argument, NULL, 'm' },
    { "version", no_argument, NULL, 'v' },
    { NULL, 0, NULL, 0 },
  };
  const char *simulation_file = NULL;
  int port = DEFAULT_PORT, option;

  while ((option = getopt_long(argc, argv, "p:m:v", options, NULL)) != -1) {
    switch (option) {
    case 'p': port = atoi(optarg); break;
    case 'm': simulation_file = optarg; break;
    case 'v': printf("%s\n", APP_VERSION); return 0;
    default:
      fprintf(stderr, "Usage: led_server [--port %d] [--mock-mem FILE] [--version]\n",
              DEFAULT_PORT);
      return 1;
    }
  }

#ifdef CRASH_AT_START
  /* The faulty version, to try the rollback with. */
  fprintf(stderr, "led_server %s: simulated crash\n", APP_VERSION);
  return 1;
#endif

  uintptr_t bridge = fpga_bridge_open(simulation_file);
  if (!bridge) {
    return 1;
  }
  uintptr_t leds = bridge + LEDS;
  printf("led_server %s\n", APP_VERSION);
  led_write(leds, STARTUP_PATTERN);
  int result = udp_serve(port, led_answer, &leds);
  led_write(leds, 0);
  fpga_bridge_close(bridge);
  return result == 0 ? 0 : 1;
}
