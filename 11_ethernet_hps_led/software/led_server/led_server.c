/* led_server.c - set and read the LEDs over the network (see led_protocol.h). */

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
    { NULL, 0, NULL, 0 },
  };
  const char *simulation_file = NULL;
  int port = DEFAULT_PORT, option;

  while ((option = getopt_long(argc, argv, "p:m:", options, NULL)) != -1) {
    switch (option) {
    case 'p': port = atoi(optarg); break;
    case 'm': simulation_file = optarg; break;
    default:
      fprintf(stderr, "Usage: led_server [--port %d] [--mock-mem FILE]\n", DEFAULT_PORT);
      return 1;
    }
  }

  uintptr_t bridge = fpga_bridge_open(simulation_file);
  if (!bridge) {
    return 1;
  }
  uintptr_t leds = bridge + LEDS;
  int result = udp_serve(port, led_answer, &leds);
  led_write(leds, 0);
  fpga_bridge_close(bridge);
  return result == 0 ? 0 : 1;
}
