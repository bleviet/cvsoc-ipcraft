/*
 * led_nodes.h — the LEDs of the FPGA in the address space, with the names of phase 17.
 */
#ifndef LED_NODES_H
#define LED_NODES_H

#include <stdint.h>

#include <open62541.h>

/* `leds`: address of the core led_controller. Returns 0. */
int led_nodes_add(UA_Server *server, uintptr_t leds);

#endif /* LED_NODES_H */
