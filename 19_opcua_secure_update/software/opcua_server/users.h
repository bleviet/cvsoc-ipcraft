/*
 * users.h — who may log in, and what they may do. Knows nothing about OPC UA.
 *
 * The file has one line per user, and no passwords, only what is needed to check them:
 *   <name>:<role>:<rounds>:<salt, hexadecimal>:<PBKDF2-HMAC-SHA256, hexadecimal>
 * client/pki.py writes it.
 */
#ifndef USERS_H
#define USERS_H

#include <stdbool.h>
#include <stddef.h>
#include <time.h>

enum { MAY_READ = 1, MAY_OPERATE = 2, MAY_UPDATE = 4 };

#define USERS_MAX          16
#define USERS_SALT         16
#define USERS_HASH         32
#define USERS_FAILURES_MAX 5     /* after so many wrong passwords in a row ... */
#define USERS_LOCKED_S     30    /* ... the user is locked for so long */

struct user {
    char name[32];
    const char *role;
    unsigned may;
    unsigned rounds;
    unsigned char salt[USERS_SALT], hash[USERS_HASH];
    unsigned failures;
    time_t locked_until;
};

struct users {
    struct user list[USERS_MAX];
    size_t count;
};

/* Returns the number of users, or -1 with a message if anything in the file is wrong: a
 * line that is skipped could be the one that somebody relies on. */
int users_load(struct users *users, const char *path);

/* The user, or NULL. `now` counts seconds and must not jump (CLOCK_MONOTONIC). */
const struct user *users_login(struct users *users, const char *name, size_t name_len,
                               const unsigned char *password, size_t password_len, time_t now);

#endif /* USERS_H */
