/*
 * opcua_server.c — the LEDs and the software update of the board as an OPC UA server that
 * accepts only trusted clients, encrypted connections and known users.
 *
 *   opcua_server.c   options, start and end
 *   led_nodes.c, update_nodes.c       what clients see            ┐
 *   access.c                          who may do what             ├ use OPC UA (open62541)
 *   identity.c                        keys and certificates       ┘
 *   users.c, upload.c, json_text.c    know nothing about OPC UA; test_parts.c tests them
 */
#define _GNU_SOURCE
#include <getopt.h>
#include <grp.h>
#include <pwd.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "access.h"
#include "fpga_bridge.h"
#include "identity.h"
#include "led_controller.h"
#include "led_nodes.h"
#include "nodes.h"
#include "update_nodes.h"

#ifndef SERVER_VERSION             /* make packages: other versions, as updates */
#define SERVER_VERSION "1.0.0"
#endif
#ifndef STARTUP_PATTERN
#define STARTUP_PATTERN 0x0F
#endif

#define LEDS 0x0000                /* address on the bridge: 05_hps_led/qsys/system.tcl */

static volatile UA_Boolean running = true;

static void stop(int signal)
{
    (void)signal;
    running = false;
}

/* From here on the program can do no more than this user. It has opened what needs root. */
static int become(const char *name)
{
    struct passwd *user = getpwnam(name);

    if (!user) {
        fprintf(stderr, "There is no user %s\n", name);
        return -1;
    }
    if (setgroups(0, NULL) || setgid(user->pw_gid) || setuid(user->pw_uid) || !setuid(0)) {
        fprintf(stderr, "Cannot become the user %s\n", name);
        return -1;
    }
    return 0;
}

/* What the library reports, without colours. While it is being set up only errors: it warns of
 * defaults that are replaced right after. */
static UA_LogLevel log_from = UA_LOGLEVEL_ERROR;

static void library_log(void *context, UA_LogLevel level, UA_LogCategory category, const char *text, va_list args)
{
    (void)context; (void)category;
    if (level < log_from)
        return;
    printf("open62541: ");
    vprintf(text, args);
    putchar('\n');
    fflush(stdout);
}

static void limit(UA_ServerConfig *config)
{
    /* The defaults allow much more than a board with little memory can take. */
    config->maxSecureChannels = 16;
    config->maxSessions = 8;
    config->maxSessionTimeout = 60000;
    /* ms until a client must renew the keys of its connection. Its certificate is checked again then. */
    config->maxSecurityTokenLifetime = 60000;
    config->tcpMaxMsgSize = 1 << 20;
    config->tcpMaxChunks = 64;
    config->maxNodesPerRead = config->maxNodesPerWrite = config->maxNodesPerBrowse = 100;
    config->maxNodesPerMethodCall = 10;
    config->maxSubscriptions = 16;
    config->maxSubscriptionsPerSession = 4;
    config->maxMonitoredItems = 200;
    config->maxMonitoredItemsPerSubscription = 50;
    config->maxPublishReqPerSession = 16;
    config->maxRetransmissionQueueSize = 16;
}

static void usage(void)
{
    puts("opcua_server [options]\n"
         "  --folder <dir>         keys, certificates and users (/etc/opcua)\n"
         "  --port <n>             (4840)\n"
         "  --user <name>          give up root and become this user\n"
         "  --update-socket <path> of the update service (/run/opcua_update.sock)\n"
         "  --package <path>       where to put a package (/run/opcua/package.tar)\n"
         "  --simulation <file>    this file instead of the FPGA\n"
         "  --create-identity      only make the key and the certificate, if there are none\n"
         "  --version");
}

int main(int argc, char **argv)
{
    enum { FOLDER = 1, PORT, USER, SOCKET, PACKAGE, SIMULATION, CREATE, VERSION, HELP };
    static const struct option options[] = {
        { "folder", required_argument, NULL, FOLDER },
        { "port", required_argument, NULL, PORT },
        { "user", required_argument, NULL, USER },
        { "update-socket", required_argument, NULL, SOCKET },
        { "package", required_argument, NULL, PACKAGE },
        { "simulation", required_argument, NULL, SIMULATION },
        { "create-identity", no_argument, NULL, CREATE },
        { "version", no_argument, NULL, VERSION },
        { "help", no_argument, NULL, HELP },
        { 0 }
    };
    const char *folder = "/etc/opcua", *user = NULL, *simulation = NULL;
    const char *update_socket = "/run/opcua_update.sock", *package = "/run/opcua/package.tar";
    static struct users users;
    char users_file[256];
    static UA_Logger logger = { library_log, NULL, NULL };
    UA_ServerConfig config;
    UA_Server *server;
    UA_StatusCode status;
    uintptr_t bridge;
    int option, port = 4840, create = 0;

    while ((option = getopt_long(argc, argv, "", options, NULL)) != -1) {
        switch (option) {
        case FOLDER:     folder = optarg; break;
        case PORT:       port = atoi(optarg); break;
        case USER:       user = optarg; break;
        case SOCKET:     update_socket = optarg; break;
        case PACKAGE:    package = optarg; break;
        case SIMULATION: simulation = optarg; break;
        case CREATE:     create = 1; break;
        case VERSION:    puts(SERVER_VERSION); return 0;
        default:         usage(); return option == HELP ? 0 : 2;
        }
    }
    if (port < 1 || port > 65535) {
        usage();
        return 2;
    }
    umask(077);
#ifdef CRASH
    abort();                       /* an update that does not work, for the tutorial */
#endif
    if (create)
        return (user && become(user)) || identity_create(folder) ? 1 : 0;

    bridge = fpga_bridge_open(simulation);
    if (!bridge)
        return 1;
    if (user && become(user))
        return 1;
    snprintf(users_file, sizeof(users_file), "%s/users", folder);
    if (users_load(&users, users_file) < 0)
        return 1;

    memset(&config, 0, sizeof(config));
    config.logging = &logger;
    if (identity_configure(&config, folder, (UA_UInt16)port) ||
        access_configure(&config, &users, update_nodes_closed))
        return 1;
    log_from = UA_LOGLEVEL_WARNING;
    limit(&config);
    server = UA_Server_newWithConfig(&config);
    if (!server || nodes_object(server, NULL, "de10nano", "DE10Nano") != UA_STATUSCODE_GOOD ||
        led_nodes_add(server, bridge + LEDS) || update_nodes_add(server, update_socket, package)) {
        fprintf(stderr, "The server cannot be set up\n");
        return 1;
    }

    signal(SIGINT, stop);
    signal(SIGTERM, stop);
    signal(SIGPIPE, SIG_IGN);
    status = UA_Server_run_startup(server);
    if (status == UA_STATUSCODE_GOOD) {
        led_write(bridge + LEDS, STARTUP_PATTERN);
        printf("opcua_server " SERVER_VERSION " ready: opc.tcp port %d, %zu users\n", port, users.count);
        fflush(stdout);
        while (running)
            UA_Server_run_iterate(server, true);
        UA_Server_run_shutdown(server);
    } else {
        fprintf(stderr, "The server does not start: %s\n", UA_StatusCode_name(status));
    }
    UA_Server_delete(server);
    fpga_bridge_close(bridge);
    return status == UA_STATUSCODE_GOOD ? 0 : 1;
}
