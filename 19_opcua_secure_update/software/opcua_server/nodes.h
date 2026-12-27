/*
 * nodes.h — short forms for adding nodes.
 */
#ifndef NODES_H
#define NODES_H

#include <open62541.h>

#include "access.h"

#define OUR_NODES 1                /* our namespace: the ApplicationUri */

UA_StatusCode nodes_object(UA_Server *server, const char *parent, const char *id, const char *name);
/* A variable whose value `source` reads and writes. `context` begins with a struct node_access. */
UA_StatusCode nodes_variable(UA_Server *server, const char *parent, const char *id, const char *name,
                             UA_UInt32 type, UA_DataSource source, void *context);
UA_StatusCode nodes_method(UA_Server *server, const char *parent, const char *id, UA_QualifiedName name,
                           UA_MethodCallback call, void *context, size_t inputs, const UA_Argument *input,
                           size_t outputs, const UA_Argument *output);
UA_Argument nodes_argument(const char *name, UA_UInt32 type);
/* A copy of a value, as the answer of a read function */
UA_StatusCode nodes_answer(UA_DataValue *value, const void *data, UA_UInt32 type);

#endif /* NODES_H */
