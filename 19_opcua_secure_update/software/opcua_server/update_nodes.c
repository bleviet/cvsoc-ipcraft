/*
 * update_nodes.c — see update_nodes.h.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "json_text.h"
#include "nodes.h"
#include "update_nodes.h"
#include "update_service.h"
#include "upload.h"

#define POLL_MS     500
#define MODE_WRITE  6              /* FileType: write (2) and erase what is there (4) */

static const char *service;
static struct upload upload;

/* ── State ────────────────────────────────────────────────────────────────── */
/* The state is asked for regularly, not at every read: clients could otherwise keep the
 * update service busy. */
static struct state_node {
    struct node_access access;     /* only for reading */
    const char *id, *name, *json;
    char value[256];
} states[] = {
    { { 0 }, "update.active_version",  "ActiveVersion",  "active_version",     "" },
    { { 0 }, "update.active_slot",     "ActiveSlot",     "active_slot",        "" },
    { { 0 }, "update.standby_version", "StandbyVersion", "standby_version",    "" },
    { { 0 }, "update.step",            "Step",           "step",               "" },
    { { 0 }, "update.last_number",     "LastNumber",     "last_result.number", "" },
    { { 0 }, "update.last_status",     "LastStatus",     "last_result.status", "" },
    { { 0 }, "update.last_reason",     "LastReason",     "last_result.reason", "" },
};
#define STATES (sizeof(states) / sizeof(states[0]))

static void poll_service(UA_Server *server, void *data)
{
    static char answer[16384];
    int n = update_service_status(service, answer, sizeof(answer) - 1);
    size_t i;

    (void)server; (void)data;
    answer[n > 0 ? n : 0] = '\0';
    for (i = 0; i < STATES; i++)
        json_text(answer, states[i].json, states[i].value, sizeof(states[i].value));
}

static const char *state_of(const char *json)
{
    size_t i;

    for (i = 0; i < STATES; i++)
        if (!strcmp(states[i].json, json))
            return states[i].value;
    return "";
}

static UA_StatusCode read_state(UA_Server *server, const UA_NodeId *session, void *client, const UA_NodeId *id,
                                void *context, UA_Boolean timestamp, const UA_NumericRange *range, UA_DataValue *value)
{
    UA_String text = UA_STRING(((struct state_node *)context)->value);

    (void)server; (void)session; (void)client; (void)id; (void)timestamp; (void)range;
    return nodes_answer(value, &text, UA_TYPES_STRING);
}

/* ── Package ──────────────────────────────────────────────────────────────── */
static UA_StatusCode status_of(enum upload_result result)
{
    switch (result) {
    case UPLOAD_OK:        return UA_STATUSCODE_GOOD;
    case UPLOAD_IN_USE:    return UA_STATUSCODE_BADNOTWRITABLE;
    case UPLOAD_NOT_YOURS: return UA_STATUSCODE_BADINVALIDARGUMENT;
    case UPLOAD_TOO_LARGE: return UA_STATUSCODE_BADOUTOFMEMORY;
    default:               return UA_STATUSCODE_BADUNEXPECTEDERROR;
    }
}

/* The library has checked the number and the types of the arguments. */
#define METHOD(name) \
    static UA_StatusCode name(UA_Server *server, const UA_NodeId *session, void *client, \
                              const UA_NodeId *method, void *context, const UA_NodeId *object, \
                              void *object_context, size_t inputs, const UA_Variant *input, \
                              size_t outputs, UA_Variant *output)
#define UNUSED \
    (void)server; (void)session; (void)client; (void)method; (void)context; (void)object; \
    (void)object_context; (void)inputs; (void)outputs; (void)output

METHOD(open_package)
{
    UA_UInt32 handle;
    enum upload_result result;

    UNUSED;
    if (*(UA_Byte *)input[0].data != MODE_WRITE)
        return UA_STATUSCODE_BADNOTSUPPORTED;
    result = upload_open(&upload, client, &handle);
    if (result != UPLOAD_OK)
        return status_of(result);
    access_log(client, "sends a package");
    return UA_Variant_setScalarCopy(output, &handle, &UA_TYPES[UA_TYPES_UINT32]);
}

METHOD(write_package)
{
    const UA_ByteString *data = input[1].data;

    UNUSED;
    return status_of(upload_write(&upload, client, *(UA_UInt32 *)input[0].data, data->data, data->length));
}

METHOD(close_package)
{
    UNUSED;
    return status_of(upload_close(&upload, client, *(UA_UInt32 *)input[0].data));
}

METHOD(install)
{
    const UA_ByteString *hash = input[0].data;
    char text[2 * UPLOAD_HASH + 1];
    size_t i;

    UNUSED;
    /* Between Close and Install somebody else can have sent another package. */
    if (!upload_is(&upload, hash->data, hash->length))
        return UA_STATUSCODE_BADINVALIDSTATE;
    poll_service(server, NULL);
    if (*state_of("step"))         /* another update: its result would be taken for ours */
        return UA_STATUSCODE_BADINVALIDSTATE;
    /* The service reads the file later, so it compares the hash again. */
    for (i = 0; i < UPLOAD_HASH; i++)
        snprintf(text + 2 * i, 3, "%02x", hash->data[i]);
    access_log(client, "asks for the installation of the package");
    return update_service_install(service, upload.path, text) ? UA_STATUSCODE_BADRESOURCEUNAVAILABLE
                                                              : UA_STATUSCODE_GOOD;
}

void update_nodes_closed(const struct client *client)
{
    upload_abandon(&upload, client);
}

int update_nodes_add(UA_Server *server, const char *socket, const char *package)
{
    static struct node_access update = { MAY_UPDATE };
    UA_Argument mode = nodes_argument("Mode", UA_TYPES_BYTE);
    UA_Argument handle = nodes_argument("FileHandle", UA_TYPES_UINT32);
    UA_Argument data[] = { handle, nodes_argument("Data", UA_TYPES_BYTESTRING) };
    UA_Argument hash = nodes_argument("Hash", UA_TYPES_BYTESTRING);
    UA_DataSource source = { read_state, NULL };
    UA_StatusCode status;
    size_t i;

    service = socket;
    upload_init(&upload, package);
    status = nodes_object(server, "de10nano", "update", "SoftwareUpdate");
    for (i = 0; i < STATES; i++)
        status |= nodes_variable(server, "update", states[i].id, states[i].name, UA_TYPES_STRING, source, &states[i]);
    /* Names from the namespace of the standard, so that general clients know what they are */
    status |= nodes_object(server, "update", "update.package", "Package");
    status |= nodes_method(server, "update.package", "update.package.open", UA_QUALIFIEDNAME(0, "Open"),
                           open_package, &update, 1, &mode, 1, &handle);
    status |= nodes_method(server, "update.package", "update.package.write", UA_QUALIFIEDNAME(0, "Write"),
                           write_package, &update, 2, data, 0, NULL);
    status |= nodes_method(server, "update.package", "update.package.close", UA_QUALIFIEDNAME(0, "Close"),
                           close_package, &update, 1, &handle, 0, NULL);
    status |= nodes_method(server, "update", "update.install", UA_QUALIFIEDNAME(OUR_NODES, "Install"),
                           install, &update, 1, &hash, 0, NULL);
    status |= UA_Server_addRepeatedCallback(server, poll_service, NULL, POLL_MS, NULL);
    poll_service(server, NULL);
    return status == UA_STATUSCODE_GOOD ? 0 : -1;
}
