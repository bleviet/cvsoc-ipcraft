/*
 * update_service.h — requests of a C program to the update service of the board
 * (local_server.py): one line of JSON each way over a local socket.
 *
 * The program only passes packages and answers on. Whether a package is good, and what
 * happens then, is up to the service: it ends the program and starts another one.
 */
#ifndef UPDATE_SERVICE_H
#define UPDATE_SERVICE_H

#include <stddef.h>

/* The versions and the state of an update, as the service answers (JSON). Returns the
 * number of bytes, or -1 if there is no service. */
int update_service_status(const char *socket_path, char *answer, size_t size);

/* Ask for the installation of a file and do not wait for the result: the service is about
 * to end this program. `sha256` (hexadecimal, or NULL): install it only if it is this one.
 * Returns 0 if the service has the request. */
int update_service_install(const char *socket_path, const char *package, const char *sha256);

#endif /* UPDATE_SERVICE_H */
