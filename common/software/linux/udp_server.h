/*
 * udp_server.h - a small UDP server: one answer for every request.
 *
 *   size_t answer(const uint8_t *request, size_t length, uint8_t *reply,
 *                 const char *client, void *context);
 *   udp_serve(5005, answer, context);
 */
#ifndef UDP_SERVER_H
#define UDP_SERVER_H

#include <stddef.h>
#include <stdint.h>

#define UDP_MAX_LENGTH 128

/* Writes at most UDP_MAX_LENGTH bytes to reply and returns their number. */
typedef size_t (*udp_handler)(const uint8_t *request, size_t length, uint8_t *reply,
                              const char *client, void *context);

/*
 * Answers requests over IPv4 and IPv6 until SIGINT or SIGTERM arrives. Returns 0
 * then, or -1 with a message if the port cannot be used.
 */
int udp_serve(int port, udp_handler handler, void *context);

#endif
