#include "led_protocol.h"

#include <stdio.h>

#include "led_controller.h"

enum { SET_PATTERN = 1, GET_PATTERN = 2 };
enum { OK = 0, UNKNOWN_COMMAND = 1, INVALID_LENGTH = 2 };

size_t led_answer(const uint8_t *request, size_t length, uint8_t *reply,
                  const char *client, void *context)
{
  uintptr_t leds = *(uintptr_t *)context;
  uint8_t status = OK;

  if (length != 2) {
    status = INVALID_LENGTH;
  } else if (request[0] == SET_PATTERN) {
    led_write(leds, request[1]);
  } else if (request[0] != GET_PATTERN) {
    status = UNKNOWN_COMMAND;
  }
  reply[0] = status;
  reply[1] = (uint8_t)led_read(leds);
  printf("%s: command %u, status %u, LEDs 0x%02X\n", client,
         length ? request[0] : 0u, status, reply[1]);
  return 2;
}
