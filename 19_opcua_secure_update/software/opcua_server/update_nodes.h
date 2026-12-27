/*
 * update_nodes.h — the software update in the address space.
 *
 *   SoftwareUpdate/
 *     ActiveVersion, ActiveSlot, StandbyVersion, Step      what runs, what is being done
 *     LastNumber, LastStatus, LastReason                   how the last update ended
 *     Package/  Open, Write, Close                         as the FileType of OPC UA (part 20)
 *     Install(Hash)                                        the package with this SHA-256
 *
 * The server passes the package on to the update service of the board. It cannot install
 * anything itself, and does not decide whether a package is good.
 */
#ifndef UPDATE_NODES_H
#define UPDATE_NODES_H

#include <open62541.h>

#include "access.h"

/* `package`: the file for the package. Both texts must stay valid. Returns 0. */
int update_nodes_add(UA_Server *server, const char *socket, const char *package);

/* A client is gone: access_configure() */
void update_nodes_closed(const struct client *client);

#endif /* UPDATE_NODES_H */
