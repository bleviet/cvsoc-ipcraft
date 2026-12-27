/*
 * led_nodes.c — see led_nodes.h. Who may write is decided in access.c, before these
 * functions are called.
 */
#include <stdio.h>

#include "led_controller.h"
#include "led_nodes.h"
#include "nodes.h"

#define ALL 0xFF

static uintptr_t leds;

struct led_node {
    struct node_access access;
    uint8_t mask;                  /* the LEDs that the node stands for */
    char id[16], name[8];
};
static struct led_node pattern = { { MAY_OPERATE }, ALL, "", "" };
static struct led_node single[8];

static UA_StatusCode read_leds(UA_Server *server, const UA_NodeId *session, void *client, const UA_NodeId *id,
                               void *context, UA_Boolean timestamp, const UA_NumericRange *range, UA_DataValue *value)
{
    const struct led_node *node = context;
    UA_Byte now = (UA_Byte)led_read(leds);
    UA_Boolean on = now & node->mask;

    (void)server; (void)session; (void)client; (void)id; (void)timestamp; (void)range;
    return node->mask == ALL ? nodes_answer(value, &now, UA_TYPES_BYTE)
                             : nodes_answer(value, &on, UA_TYPES_BOOLEAN);
}

static UA_StatusCode write_leds(UA_Server *server, const UA_NodeId *session, void *client, const UA_NodeId *id,
                                void *context, const UA_NumericRange *range, const UA_DataValue *value)
{
    const struct led_node *node = context;
    char what[32];
    uint32_t now;

    (void)server; (void)session; (void)id;
    if (range)
        return UA_STATUSCODE_BADINDEXRANGEINVALID;
    if (!value->hasValue || !UA_Variant_hasScalarType(&value->value, &UA_TYPES[node->mask == ALL ? UA_TYPES_BYTE : UA_TYPES_BOOLEAN]))
        return UA_STATUSCODE_BADTYPEMISMATCH;
    if (node->mask == ALL)
        now = *(UA_Byte *)value->value.data;
    else if (*(UA_Boolean *)value->value.data)
        now = led_read(leds) | node->mask;
    else
        now = led_read(leds) & ~(uint32_t)node->mask;
    led_write(leds, now);
    snprintf(what, sizeof(what), "LEDs 0x%02X", (unsigned)now);
    access_log(client, what);
    return UA_STATUSCODE_GOOD;
}

static UA_StatusCode invert(UA_Server *server, const UA_NodeId *session, void *client, const UA_NodeId *method,
                            void *context, const UA_NodeId *object, void *object_context,
                            size_t inputs, const UA_Variant *input, size_t outputs, UA_Variant *output)
{
    (void)server; (void)session; (void)method; (void)context; (void)object; (void)object_context;
    (void)inputs; (void)input; (void)outputs; (void)output;
    led_write(leds, ~led_read(leds) & ALL);
    access_log(client, "LEDs inverted");
    return UA_STATUSCODE_GOOD;
}

int led_nodes_add(UA_Server *server, uintptr_t address)
{
    static struct node_access operate = { MAY_OPERATE };
    UA_DataSource source = { read_leds, write_leds };
    UA_StatusCode status;
    int i;

    leds = address;
    status = nodes_object(server, "de10nano", "fpga", "FPGA");
    status |= nodes_variable(server, "fpga", "fpga.led_pattern", "LedPattern", UA_TYPES_BYTE, source, &pattern);
    for (i = 0; i < 8; i++) {
        single[i].access.needs = MAY_OPERATE;
        single[i].mask = (uint8_t)(1u << i);
        snprintf(single[i].id, sizeof(single[i].id), "fpga.led%d", i);
        snprintf(single[i].name, sizeof(single[i].name), "Led%d", i);
        status |= nodes_variable(server, "fpga", single[i].id, single[i].name, UA_TYPES_BOOLEAN, source, &single[i]);
    }
    status |= nodes_method(server, "fpga", "fpga.invert_pattern", UA_QUALIFIEDNAME(OUR_NODES, "InvertPattern"),
                           invert, &operate, 0, NULL, 0, NULL);
    return status == UA_STATUSCODE_GOOD ? 0 : -1;
}
