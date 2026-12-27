/*
 * nodes.c — see nodes.h.
 */
#include <stdint.h>

#include "nodes.h"

static char *text(const char *constant)
{
    return (char *)(uintptr_t)constant;    /* the library copies it and takes no const */
}

static UA_NodeId node(const char *id)
{
    return id ? UA_NODEID_STRING(OUR_NODES, text(id)) : UA_NODEID_NUMERIC(0, UA_NS0ID_OBJECTSFOLDER);
}

static UA_NodeId reference(const char *parent)
{
    return UA_NODEID_NUMERIC(0, parent ? UA_NS0ID_HASCOMPONENT : UA_NS0ID_ORGANIZES);
}

UA_StatusCode nodes_object(UA_Server *server, const char *parent, const char *id, const char *name)
{
    UA_ObjectAttributes attributes = UA_ObjectAttributes_default;

    attributes.displayName = UA_LOCALIZEDTEXT("en", text(name));
    return UA_Server_addObjectNode(server, node(id), node(parent), reference(parent),
                                   UA_QUALIFIEDNAME(OUR_NODES, text(name)),
                                   UA_NODEID_NUMERIC(0, UA_NS0ID_BASEOBJECTTYPE), attributes, NULL, NULL);
}

UA_StatusCode nodes_variable(UA_Server *server, const char *parent, const char *id, const char *name,
                             UA_UInt32 type, UA_DataSource source, void *context)
{
    const struct node_access *access = context;
    UA_VariableAttributes attributes = UA_VariableAttributes_default;

    attributes.displayName = UA_LOCALIZEDTEXT("en", text(name));
    attributes.dataType = UA_TYPES[type].typeId;
    attributes.valueRank = UA_VALUERANK_SCALAR;
    attributes.accessLevel = UA_ACCESSLEVELMASK_READ | (access->needs ? UA_ACCESSLEVELMASK_WRITE : 0);
    return UA_Server_addDataSourceVariableNode(server, node(id), node(parent), reference(parent),
                                               UA_QUALIFIEDNAME(OUR_NODES, text(name)),
                                               UA_NODEID_NUMERIC(0, UA_NS0ID_BASEDATAVARIABLETYPE),
                                               attributes, source, context, NULL);
}

UA_StatusCode nodes_method(UA_Server *server, const char *parent, const char *id, UA_QualifiedName name,
                           UA_MethodCallback call, void *context, size_t inputs, const UA_Argument *input,
                           size_t outputs, const UA_Argument *output)
{
    UA_MethodAttributes attributes = UA_MethodAttributes_default;

    attributes.displayName.text = name.name;
    attributes.executable = attributes.userExecutable = true;
    return UA_Server_addMethodNode(server, node(id), node(parent), reference(parent), name, attributes,
                                   call, inputs, input, outputs, output, context, NULL);
}

UA_Argument nodes_argument(const char *name, UA_UInt32 type)
{
    UA_Argument argument;

    UA_Argument_init(&argument);
    argument.name = UA_STRING(text(name));
    argument.dataType = UA_TYPES[type].typeId;
    argument.valueRank = UA_VALUERANK_SCALAR;
    return argument;
}

UA_StatusCode nodes_answer(UA_DataValue *value, const void *data, UA_UInt32 type)
{
    UA_StatusCode status = UA_Variant_setScalarCopy(&value->value, data, &UA_TYPES[type]);

    value->hasValue = status == UA_STATUSCODE_GOOD;
    return status;
}
