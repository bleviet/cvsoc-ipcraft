/*
 * access.c — see access.h.
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "access.h"

#define STANDARD_NODES 0           /* the namespace of the OPC Foundation */

struct access {
    struct users *users;
    void (*closed)(const struct client *client);
};

static UA_StatusCode activate(UA_Server *server, UA_AccessControl *ac, const UA_EndpointDescription *endpoint,
                              const UA_ByteString *certificate, const UA_NodeId *session,
                              const UA_ExtensionObject *token, void **context)
{
    struct access *access = ac->context;
    UA_ServerConfig *config = UA_Server_getConfig(server);
    const UA_UserNameIdentityToken *login = token->content.decoded.data;
    const struct user *user;
    struct client *client;
    UA_String name = UA_STRING_NULL;
    struct timespec now;

    (void)endpoint; (void)session;
    if (token->encoding < UA_EXTENSIONOBJECT_DECODED ||
        token->content.decoded.type != &UA_TYPES[UA_TYPES_USERNAMEIDENTITYTOKEN])
        return UA_STATUSCODE_BADIDENTITYTOKENINVALID;
    clock_gettime(CLOCK_MONOTONIC, &now);
    /* The library has decrypted the password already. */
    user = users_login(access->users, (const char *)login->userName.data, login->userName.length,
                       login->password.data, login->password.length, now.tv_sec);

    client = calloc(1, sizeof(*client));
    if (!client)
        return UA_STATUSCODE_BADOUTOFMEMORY;
    client->user = user;
    config->secureChannelPKI.getSubjectName(&name, (UA_ByteString *)(uintptr_t)certificate);
    snprintf(client->certificate, sizeof(client->certificate), "%.*s", (int)name.length, (char *)name.data);
    UA_String_clear(&name);
    if (!user) {
        access_log(client, "login refused");
        free(client);
        return UA_STATUSCODE_BADUSERACCESSDENIED;
    }
    if (*context) {                /* the same user on a new connection */
        free(client);
        return UA_STATUSCODE_GOOD;
    }
    access_log(client, "logged in");
    *context = client;
    return UA_STATUSCODE_GOOD;
}

static void close_session(UA_Server *server, UA_AccessControl *ac, const UA_NodeId *session, void *context)
{
    struct access *access = ac->context;

    (void)server; (void)session;
    if (!context)
        return;
    access->closed(context);
    access_log(context, "logged out");
    free(context);
}

static bool may(const struct client *client, const UA_NodeId *node, const struct node_access *access)
{
    if (!client)
        return false;
    /* Clients need the standard methods, for example for subscriptions. */
    if (node->namespaceIndex == STANDARD_NODES)
        return true;
    return access && access->needs && (client->user->may & access->needs) == access->needs;
}

static UA_Byte access_level(UA_Server *server, UA_AccessControl *ac, const UA_NodeId *session,
                            void *context, const UA_NodeId *node, void *node_context)
{
    const struct client *client = context;
    UA_Byte level = 0;

    (void)server; (void)ac; (void)session;
    if (client && (client->user->may & MAY_READ) && (node->namespaceIndex == STANDARD_NODES || node_context))
        level |= UA_ACCESSLEVELMASK_READ;
    if (node->namespaceIndex != STANDARD_NODES && may(client, node, node_context))
        level |= UA_ACCESSLEVELMASK_WRITE;
    return level;
}

static UA_Boolean executable(UA_Server *server, UA_AccessControl *ac, const UA_NodeId *session,
                             void *context, const UA_NodeId *method, void *method_context)
{
    (void)server; (void)ac; (void)session;
    return may(context, method, method_context);
}

static UA_Boolean executable_on_object(UA_Server *server, UA_AccessControl *ac, const UA_NodeId *session,
                                       void *context, const UA_NodeId *method, void *method_context,
                                       const UA_NodeId *object, void *object_context)
{
    (void)object; (void)object_context;
    if (executable(server, ac, session, context, method, method_context))
        return true;
    if (context)
        access_log(context, "is not allowed to call this method");
    return false;
}

static UA_UInt32 no_attributes(UA_Server *server, UA_AccessControl *ac, const UA_NodeId *session,
                               void *context, const UA_NodeId *node, void *node_context)
{
    (void)server; (void)ac; (void)session; (void)context; (void)node; (void)node_context;
    return 0;
}

static UA_Boolean browse(UA_Server *server, UA_AccessControl *ac, const UA_NodeId *session,
                         void *context, const UA_NodeId *node, void *node_context)
{
    (void)server; (void)ac; (void)session; (void)context; (void)node; (void)node_context;
    return true;                   /* only sessions browse, and those are logged in */
}

static UA_Boolean transfer(UA_Server *server, UA_AccessControl *ac, const UA_NodeId *old_session,
                           void *old_context, const UA_NodeId *new_session, void *new_context)
{
    const struct client *from = old_context, *to = new_context;

    (void)server; (void)ac; (void)old_session; (void)new_session;
    return from && to && from->user == to->user;
}

static void clear(UA_AccessControl *ac)
{
    UA_Array_delete(ac->userTokenPolicies, ac->userTokenPoliciesSize, &UA_TYPES[UA_TYPES_USERTOKENPOLICY]);
    free(ac->context);
    memset(ac, 0, sizeof(*ac));
}

int access_configure(UA_ServerConfig *config, struct users *users,
                     void (*closed)(const struct client *client))
{
    UA_AccessControl *ac = &config->accessControl;
    struct access *access = malloc(sizeof(*access));

    /* Replaces the default, which lets every user do everything */
    if (ac->clear)
        ac->clear(ac);
    memset(ac, 0, sizeof(*ac));
    ac->clear = clear;
    ac->activateSession = activate;
    ac->closeSession = close_session;
    ac->getUserRightsMask = no_attributes;
    ac->getUserAccessLevel = access_level;
    ac->getUserExecutable = executable;
    ac->getUserExecutableOnObject = executable_on_object;
    ac->allowBrowseNode = browse;
    ac->allowTransferSubscription = transfer;

    /* The only way to log in. For the password the library uses the policy of the connection,
     * and without encryption it takes none: allowNonePolicyPassword is off. */
    ac->userTokenPolicies = UA_Array_new(1, &UA_TYPES[UA_TYPES_USERTOKENPOLICY]);
    if (!access || !ac->userTokenPolicies) {
        free(access);
        return -1;
    }
    ac->userTokenPoliciesSize = 1;
    ac->userTokenPolicies[0].tokenType = UA_USERTOKENTYPE_USERNAME;
    ac->userTokenPolicies[0].policyId = UA_STRING_ALLOC("username");
    access->users = users;
    access->closed = closed;
    ac->context = access;
    return 0;
}

void access_log(const struct client *client, const char *what)
{
    time_t now = time(NULL);
    char text[32];

    strftime(text, sizeof(text), "%Y-%m-%d %H:%M:%S", gmtime(&now));
    printf("%s UTC  %s (%s): %s\n", text, client->user ? client->user->name : "?", client->certificate, what);
    fflush(stdout);
}
