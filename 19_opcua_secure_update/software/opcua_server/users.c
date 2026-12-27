/*
 * users.c — see users.h.
 */
#include <stdio.h>
#include <string.h>

#include <mbedtls/constant_time.h>
#include <mbedtls/pkcs5.h>

#include "users.h"

#define ROUNDS_MIN 10000

/* Each role gets only what its work needs: who updates the board does not have to switch
 * the LEDs, and the other way round. */
static const struct { const char *name; unsigned may; } roles[] = {
    { "observer", MAY_READ },
    { "operator", MAY_READ | MAY_OPERATE },
    { "engineer", MAY_READ | MAY_UPDATE },
};

static int from_hex(const char *text, unsigned char *out, size_t size)
{
    size_t i;

    if (strlen(text) != 2 * size || strspn(text, "0123456789abcdef") != 2 * size)
        return -1;
    for (i = 0; i < size; i++) {
        unsigned value;
        sscanf(text + 2 * i, "%2x", &value);
        out[i] = (unsigned char)value;
    }
    return 0;
}

static int parse_line(const char *line, struct user *user)
{
    char role[16], salt[2 * USERS_SALT + 2], hash[2 * USERS_HASH + 2], rest;
    size_t i;

    memset(user, 0, sizeof(*user));
    if (sscanf(line, "%31[^:]:%15[^:]:%u:%33[^:]:%65[^:\n]%c", user->name, role, &user->rounds,
               salt, hash, &rest) != 6 || rest != '\n')
        return -1;
    for (i = 0; i < sizeof(roles) / sizeof(roles[0]); i++) {
        if (!strcmp(role, roles[i].name)) {
            user->role = roles[i].name;
            user->may = roles[i].may;
        }
    }
    if (!user->role || user->rounds < ROUNDS_MIN)
        return -1;
    return from_hex(salt, user->salt, USERS_SALT) || from_hex(hash, user->hash, USERS_HASH) ? -1 : 0;
}

int users_load(struct users *users, const char *path)
{
    char line[256];
    FILE *f = fopen(path, "r");

    memset(users, 0, sizeof(*users));
    if (!f) {
        perror(path);
        return -1;
    }
    while (fgets(line, sizeof(line), f)) {
        if (users->count == USERS_MAX || parse_line(line, &users->list[users->count])) {
            fprintf(stderr, "%s: line %zu is not a user\n", path, users->count + 1);
            fclose(f);
            return -1;
        }
        users->count++;
    }
    fclose(f);
    return (int)users->count;
}

const struct user *users_login(struct users *users, const char *name, size_t name_len,
                               const unsigned char *password, size_t password_len, time_t now)
{
    /* For a name that does not exist the same work is done. Otherwise the time of the
     * answer would tell which names exist. */
    const struct user nobody = { .rounds = users->count ? users->list[0].rounds : ROUNDS_MIN };
    const struct user *expected;
    struct user *user = NULL;
    unsigned char hash[USERS_HASH];
    bool right;
    size_t i;

    for (i = 0; i < users->count; i++) {
        if (strlen(users->list[i].name) == name_len && !memcmp(users->list[i].name, name, name_len))
            user = &users->list[i];
    }
    expected = user ? user : &nobody;
    right = !mbedtls_pkcs5_pbkdf2_hmac_ext(MBEDTLS_MD_SHA256, password, password_len, expected->salt,
                                           USERS_SALT, expected->rounds, USERS_HASH, hash) &&
            !mbedtls_ct_memcmp(hash, expected->hash, USERS_HASH);
    if (!user || now < user->locked_until)
        return NULL;
    if (!right) {
        if (++user->failures >= USERS_FAILURES_MAX) {
            user->failures = 0;
            user->locked_until = now + USERS_LOCKED_S;
        }
        return NULL;
    }
    user->failures = 0;
    return user;
}
