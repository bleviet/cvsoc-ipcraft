/*
 * identity.h — who this server is, and which clients it trusts.
 *
 *   <folder>/own/server.key.der, server.crt.der   made on the board; the key never leaves it
 *   <folder>/trusted/                             certificates of those who may issue clients
 *   <folder>/revoked/                             lists of issued certificates that no longer count
 *   <folder>/issuers/                             intermediate certificates, normally empty
 *   <folder>/users                                see users.h
 */
#ifndef IDENTITY_H
#define IDENTITY_H

#include <open62541.h>

#define APPLICATION_URI "urn:cvsoc:de10nano:opcua-server"

/* Make a key and a certificate for it, unless the server has them already. Returns 0. */
int identity_create(const char *folder);

/* A configuration that accepts trusted clients and encrypted connections only. Returns 0. */
int identity_configure(UA_ServerConfig *config, const char *folder, UA_UInt16 port);

#endif /* IDENTITY_H */
