/*
 * led_server_pb.c - the same as led_server, but with Protocol Buffers.
 *
 * The packets are the messages of proto/led_command.proto, encoded with nanopb.
 * `make proto` generates led_command.pb.c and .h from that file.
 */

#include <getopt.h>
#include <stdio.h>
#include <stdlib.h>

#include <pb_decode.h>
#include <pb_encode.h>

#include "fpga_bridge.h"
#include "led_command.pb.h"
#include "led_controller.h"
#include "udp_server.h"

#define DEFAULT_PORT 5006

/* Address of the core on the bridge: see 05_hps_led/qsys/system.tcl */
#define LEDS 0x0000

static led_StatusCode run(uintptr_t leds, const uint8_t *request, size_t length)
{
  led_LedCommand command = led_LedCommand_init_zero;
  pb_istream_t in = pb_istream_from_buffer(request, length);

  if (!pb_decode(&in, led_LedCommand_fields, &command)) {
    return led_StatusCode_ERR_DECODE_FAIL;
  }
  switch (command.command) {
  case led_CommandType_SET_PATTERN: led_write(leds, command.pattern); return led_StatusCode_OK;
  case led_CommandType_GET_PATTERN: return led_StatusCode_OK;
  default: return led_StatusCode_ERR_UNKNOWN_CMD;
  }
}

static size_t answer(const uint8_t *request, size_t length, uint8_t *reply,
                     const char *client, void *context)
{
  uintptr_t leds = *(uintptr_t *)context;
  led_LedResponse response = led_LedResponse_init_zero;
  response.status = run(leds, request, length);
  response.pattern = led_read(leds);
  printf("%s: status %d, LEDs 0x%02X\n", client, (int)response.status, (unsigned)response.pattern);

  pb_ostream_t out = pb_ostream_from_buffer(reply, UDP_MAX_LENGTH);
  return pb_encode(&out, led_LedResponse_fields, &response) ? out.bytes_written : 0;
}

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
      fprintf(stderr, "Usage: led_server_pb [--port %d] [--mock-mem FILE]\n", DEFAULT_PORT);
      return 1;
    }
  }

  uintptr_t bridge = fpga_bridge_open(simulation_file);
  if (!bridge) {
    return 1;
  }
  uintptr_t leds = bridge + LEDS;
  int result = udp_serve(port, answer, &leds);
  led_write(leds, 0);
  fpga_bridge_close(bridge);
  return result == 0 ? 0 : 1;
}
