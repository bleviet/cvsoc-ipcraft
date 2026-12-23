/*
 * led_protocol.h - set and read the LEDs with packets of 2 bytes.
 *
 *   request  [command] [pattern]     command 1: set the LEDs, 2: read them
 *   reply    [status]  [pattern]     status 0: done, 1: unknown command,
 *                                    2: the request does not have 2 bytes
 *
 * The pattern in the reply is what the LED core has in its register then.
 */
#ifndef LED_PROTOCOL_H
#define LED_PROTOCOL_H

#include <stddef.h>
#include <stdint.h>

/* A udp_handler (see udp_server.h). context points to the address of the core. */
size_t led_answer(const uint8_t *request, size_t length, uint8_t *reply,
                  const char *client, void *context);

#endif
