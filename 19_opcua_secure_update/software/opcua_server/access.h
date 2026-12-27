/*
 * access.h — connects the users (users.h) with the nodes of the server.
 *
 * Every node of ours has a context that begins with a struct node_access. It says what a user
 * must be allowed to do for writing or calling it. The check is here, in one place, and not in
 * the functions of the nodes. A node without a context can be read by nobody.
 */
#ifndef ACCESS_H
#define ACCESS_H

#include <open62541.h>

#include "users.h"

struct node_access {
    unsigned needs;                /* MAY_OPERATE, MAY_UPDATE, or 0: only for reading */
};

/* A client that is logged in: the session context of all callbacks */
struct client {
    const struct user *user;
    char certificate[128];         /* the name in its certificate */
};

/* `closed` is called when a client is gone. Returns 0. */
int access_configure(UA_ServerConfig *config, struct users *users,
                     void (*closed)(const struct client *client));

/* One line in the log about what a client did */
void access_log(const struct client *client, const char *what);

#endif /* ACCESS_H */
