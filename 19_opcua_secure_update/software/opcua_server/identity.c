/*
 * identity.c — see identity.h.
 */
#define _GNU_SOURCE
#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "identity.h"

#define KEY_BITS     3072
#define VALID_DAYS   3650
#define EARLIEST     1767225600    /* 2026-01-01: before that the clock is not set */
#define FILE_MAX     8192

static const char *path_of(char *buffer, size_t size, const char *folder, const char *name)
{
    snprintf(buffer, size, "%s/%s", folder, name);
    return buffer;
}
#define PATH(folder, name) path_of((char[256]){0}, 256, folder, name)

static int write_new(const char *path, const UA_ByteString *data, mode_t mode)
{
    int fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode);
    int ok = fd >= 0 && write(fd, data->data, data->length) == (ssize_t)data->length && !fsync(fd);

    if (fd >= 0 && close(fd))
        ok = 0;
    if (!ok)
        perror(path);
    return ok ? 0 : -1;
}

static UA_ByteString read_file(const char *path)
{
    UA_ByteString data = UA_BYTESTRING_NULL;
    FILE *f = fopen(path, "rb");

    if (f && UA_ByteString_allocBuffer(&data, FILE_MAX) == UA_STATUSCODE_GOOD)
        data.length = fread(data.data, 1, FILE_MAX, f);
    else
        perror(path);
    if (f)
        fclose(f);
    return data;
}

/* Only plain files, as the library does: it reads no links and no folders. */
static int count_files(const char *folder)
{
    struct dirent *entry;
    DIR *dir = opendir(folder);
    int n = 0;

    while (dir && (entry = readdir(dir)))
        n += entry->d_type == DT_REG;
    if (dir)
        closedir(dir);
    return n;
}

int identity_create(const char *folder)
{
    UA_String subject[] = { UA_STRING("C=XX"), UA_STRING("O=cvsoc"), UA_STRING("CN=DE10-Nano OPC UA server") };
    UA_String names[] = { UA_STRING("DNS:de10nano"), UA_STRING("URI:" APPLICATION_URI) };
    UA_UInt16 bits = KEY_BITS, days = VALID_DAYS;
    UA_KeyValuePair options[] = { { UA_QUALIFIEDNAME(0, "key-size-bits"), {0} },
                                  { UA_QUALIFIEDNAME(0, "expires-in-days"), {0} } };
    UA_KeyValueMap map = { 2, options };
    UA_ByteString key = UA_BYTESTRING_NULL, certificate = UA_BYTESTRING_NULL;
    UA_StatusCode status;
    int result = -1;

    if (!access(PATH(folder, "own/server.crt.der"), F_OK) && !access(PATH(folder, "own/server.key.der"), F_OK))
        return 0;
    if (time(NULL) < EARLIEST) {
        fprintf(stderr, "Set the clock first: a certificate is valid from now on.\n");
        return -1;
    }
    UA_Variant_setScalar(&options[0].value, &bits, &UA_TYPES[UA_TYPES_UINT16]);
    UA_Variant_setScalar(&options[1].value, &days, &UA_TYPES[UA_TYPES_UINT16]);
    status = UA_CreateCertificate(UA_Log_Stdout, subject, 3, names, 2, UA_CERTIFICATEFORMAT_DER,
                                  &map, &key, &certificate);
    if (status != UA_STATUSCODE_GOOD) {
        fprintf(stderr, "No certificate: %s\n", UA_StatusCode_name(status));
    } else {
        mkdir(PATH(folder, "own"), 0700);
        /* What an interrupted start has left */
        unlink(PATH(folder, "own/server.key.der"));
        unlink(PATH(folder, "own/server.crt.der"));
        result = write_new(PATH(folder, "own/server.key.der"), &key, 0600) ||
                 write_new(PATH(folder, "own/server.crt.der"), &certificate, 0644) ? -1 : 0;
    }
    if (key.data)
        memset(key.data, 0, key.length);
    UA_ByteString_clear(&key);
    UA_ByteString_clear(&certificate);
    return result;
}

/* The library would ask for the password of a key that it cannot read, on a board where
 * nobody can answer. */
static UA_StatusCode no_password(UA_ServerConfig *config, UA_ByteString *password)
{
    (void)config; (void)password;
    return UA_STATUSCODE_BADSECURITYCHECKSFAILED;
}

static char revoked[256];
static UA_StatusCode (*verify)(const UA_CertificateVerification *check, const UA_ByteString *certificate);

/* Without a list the library takes every certificate for not revoked. It reads the folder
 * again each time, so look each time whether there is one. */
static UA_StatusCode verify_with_list(const UA_CertificateVerification *check, const UA_ByteString *certificate)
{
    return count_files(revoked) ? verify(check, certificate) : UA_STATUSCODE_BADCERTIFICATEREVOCATIONUNKNOWN;
}

static UA_StatusCode check_clients(UA_CertificateVerification *check, const char *folder)
{
    UA_StatusCode status;

    snprintf(revoked, sizeof(revoked), "%s/revoked", folder);
    status = UA_CertificateVerification_CertFolders(check, PATH(folder, "trusted"), PATH(folder, "issuers"),
                                                    revoked);
    verify = check->verifyCertificate;
    check->verifyCertificate = verify_with_list;
    return status;
}

int identity_configure(UA_ServerConfig *config, const char *folder, UA_UInt16 port)
{
    UA_ByteString key, certificate;
    UA_StatusCode status;
    size_t i;

    if (!count_files(PATH(folder, "trusted")) || !count_files(PATH(folder, "revoked"))) {
        fprintf(stderr, "%s needs trusted/ and revoked/ with a file each\n", folder);
        return -1;
    }
    key = read_file(PATH(folder, "own/server.key.der"));
    certificate = read_file(PATH(folder, "own/server.crt.der"));
    if (!key.length || !certificate.length)
        return -1;

    config->privateKeyPasswordCallback = no_password;
    /* Adds the secure policies, and no endpoint without encryption */
    status = UA_ServerConfig_setDefaultWithSecureSecurityPolicies(config, port, &certificate, &key,
                                                                  NULL, 0, NULL, 0, NULL, 0);
    memset(key.data, 0, key.length);
    UA_ByteString_clear(&key);

    /* Checked at every new connection, and at open ones when they renew their keys (see
     * maxSecurityTokenLifetime): so long a revoked client can go on. */
    if (status == UA_STATUSCODE_GOOD)
        status = check_clients(&config->secureChannelPKI, folder);

    /* Clients ask without encryption which endpoints there are. Nothing else is possible that
     * way: securityPolicyNoneDiscoveryOnly. */
    if (status == UA_STATUSCODE_GOOD)
        status = UA_ServerConfig_addSecurityPolicyNone(config, &certificate);
    config->securityPolicyNoneDiscoveryOnly = true;
    UA_ByteString_clear(&certificate);

    /* Of each policy only the endpoint that also encrypts, not the one that only signs */
    for (i = 0; status == UA_STATUSCODE_GOOD && i < config->endpointsSize; ) {
        if (config->endpoints[i].securityMode == UA_MESSAGESECURITYMODE_SIGNANDENCRYPT) {
            i++;
            continue;
        }
        UA_EndpointDescription_clear(&config->endpoints[i]);
        config->endpoints[i] = config->endpoints[--config->endpointsSize];
    }
    UA_String_clear(&config->applicationDescription.applicationUri);
    config->applicationDescription.applicationUri = UA_STRING_ALLOC(APPLICATION_URI);
    UA_LocalizedText_clear(&config->applicationDescription.applicationName);
    config->applicationDescription.applicationName = UA_LOCALIZEDTEXT_ALLOC("en", "DE10-Nano");
    if (status != UA_STATUSCODE_GOOD) {
        fprintf(stderr, "Security is not set up: %s\n", UA_StatusCode_name(status));
        return -1;
    }
    return 0;
}
