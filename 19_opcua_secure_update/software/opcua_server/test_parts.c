/*
 * test_parts.c — tests of users.c, upload.c and json_text.c (make check).
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <mbedtls/pkcs5.h>

#include "json_text.h"
#include "upload.h"
#include "users.h"

static int failures;
#define CHECK(condition) \
    do { \
        if (!(condition)) { \
            printf("%s:%d: %s\n", __FILE__, __LINE__, #condition); \
            failures++; \
        } \
    } while (0)

static char file[] = "/tmp/test_parts_XXXXXX";

static void write_text(const char *text)
{
    FILE *f = fopen(file, "w");
    fputs(text, f);
    fclose(f);
}

static void add_user(char *text, const char *name, const char *role, const char *password)
{
    unsigned char salt[USERS_SALT] = { 1, 2, 3 }, hash[USERS_HASH];
    int i;

    mbedtls_pkcs5_pbkdf2_hmac_ext(MBEDTLS_MD_SHA256, (const unsigned char *)password, strlen(password),
                                  salt, sizeof(salt), 10000, sizeof(hash), hash);
    sprintf(text + strlen(text), "%s:%s:10000:", name, role);
    for (i = 0; i < USERS_SALT; i++)
        sprintf(text + strlen(text), "%02x", salt[i]);
    strcat(text, ":");
    for (i = 0; i < USERS_HASH; i++)
        sprintf(text + strlen(text), "%02x", hash[i]);
    strcat(text, "\n");
}

static const struct user *login(struct users *users, const char *name, const char *password, time_t now)
{
    return users_login(users, name, strlen(name), (const unsigned char *)password, strlen(password), now);
}

static void test_users(void)
{
    struct users users;
    char text[1024] = "", wrong[1024];
    int i;

    add_user(text, "olga", "operator", "secret");
    add_user(text, "eva", "engineer", "other");
    write_text(text);
    CHECK(users_load(&users, file) == 2);
    CHECK(login(&users, "olga", "secret", 0) == &users.list[0]);
    CHECK(login(&users, "olga", "secret", 0)->may == (MAY_READ | MAY_OPERATE));
    CHECK(login(&users, "eva", "other", 0)->may == (MAY_READ | MAY_UPDATE));
    CHECK(!login(&users, "eva", "secret", 0));
    CHECK(!login(&users, "eva", "", 0));
    CHECK(!login(&users, "ev", "other", 0));
    CHECK(!login(&users, "evaa", "other", 0));
    CHECK(!login(&users, "", "", 0));
    CHECK(!users_login(&users, "eva\0x", 5, (const unsigned char *)"other", 5, 0));

    /* A right password begins a new count; five wrong ones lock, only this user, for a time. */
    CHECK(login(&users, "eva", "other", 0));
    for (i = 0; i < 4; i++)
        CHECK(!login(&users, "eva", "x", 100));
    CHECK(login(&users, "eva", "other", 100));
    for (i = 0; i < 5; i++)
        CHECK(!login(&users, "eva", "x", 100));
    CHECK(!login(&users, "eva", "other", 100));
    CHECK(!login(&users, "eva", "other", 100 + USERS_LOCKED_S - 1));
    CHECK(login(&users, "olga", "secret", 100));
    CHECK(login(&users, "eva", "other", 100 + USERS_LOCKED_S));

    /* Any damage: no users at all */
    text[strlen(text) - 1] = '\0';
    write_text(text);
    CHECK(users_load(&users, file) == -1);
    strcat(text, "0\n");
    write_text(text);
    CHECK(users_load(&users, file) == -1);
    wrong[0] = '\0';
    add_user(wrong, "x", "administrator", "x");
    write_text(wrong);
    CHECK(users_load(&users, file) == -1);
    write_text("x:operator:1:00:00\n");
    CHECK(users_load(&users, file) == -1);
    write_text("\n");
    CHECK(users_load(&users, file) == -1);
    CHECK(users_load(&users, "/nonexistent") == -1);
    write_text("");
    CHECK(users_load(&users, file) == 0);
    CHECK(!login(&users, "", "", 0));
}

static void test_upload(void)
{
    /* SHA-256 of "abc" (FIPS 180-2) */
    static const unsigned char abc[] = {
        0xba, 0x78, 0x16, 0xbf, 0x8f, 0x01, 0xcf, 0xea, 0x41, 0x41, 0x40, 0xde, 0x5d, 0xae, 0x22, 0x23,
        0xb0, 0x03, 0x61, 0xa3, 0x96, 0x17, 0x7a, 0x9c, 0xb4, 0x10, 0xff, 0x61, 0xf2, 0x00, 0x15, 0xad };
    struct upload u;
    int one, two;
    uint32_t handle, next;
    char *big = calloc(1, UPLOAD_MAX);
    FILE *f;

    upload_init(&u, file);
    CHECK(!upload_is(&u, abc, 32));
    CHECK(upload_write(&u, NULL, 0, "x", 1) == UPLOAD_NOT_YOURS);
    CHECK(upload_open(&u, &one, &handle) == UPLOAD_OK);
    CHECK(upload_open(&u, &two, &next) == UPLOAD_IN_USE);
    CHECK(upload_write(&u, &one, handle, "ab", 2) == UPLOAD_OK);
    CHECK(upload_write(&u, &two, handle, "x", 1) == UPLOAD_NOT_YOURS);
    CHECK(upload_write(&u, &one, handle + 1, "x", 1) == UPLOAD_NOT_YOURS);
    CHECK(upload_write(&u, &one, handle, "", 0) == UPLOAD_OK);
    CHECK(upload_write(&u, &one, handle, "c", 1) == UPLOAD_OK);
    CHECK(!upload_is(&u, abc, 32));                         /* not closed yet */
    CHECK(upload_close(&u, &two, handle) == UPLOAD_NOT_YOURS);
    CHECK(upload_close(&u, &one, handle) == UPLOAD_OK);
    CHECK(upload_close(&u, &one, handle) == UPLOAD_NOT_YOURS);
    CHECK(upload_is(&u, abc, 32) && !upload_is(&u, abc, 31) && !upload_is(&u, abc + 1, 0));
    f = fopen(file, "r");
    CHECK(f && fgetc(f) == 'a' && fgetc(f) == 'b' && fgetc(f) == 'c' && fgetc(f) == EOF);
    if (f)
        fclose(f);

    /* The client disappears: nothing is left, and the next one can begin. */
    CHECK(upload_open(&u, &one, &next) == UPLOAD_OK && next != handle);
    CHECK(!upload_is(&u, abc, 32));
    CHECK(upload_write(&u, &one, next, "abc", 3) == UPLOAD_OK);
    upload_abandon(&u, &two);
    CHECK(u.fd >= 0);
    upload_abandon(&u, &one);
    CHECK(!upload_is(&u, abc, 32) && access(file, F_OK));

    CHECK(upload_open(&u, &two, &handle) == UPLOAD_OK);
    CHECK(upload_write(&u, &two, handle, big, UPLOAD_MAX) == UPLOAD_OK);
    CHECK(upload_write(&u, &two, handle, "x", 1) == UPLOAD_TOO_LARGE);
    CHECK(access(file, F_OK) && upload_close(&u, &two, handle) == UPLOAD_NOT_YOURS);
    free(big);
}

static void test_json(void)
{
    static const char json[] =
        "{\"a\": \"x\\\"y\\n\\u00e9\", \"skip\": [1, {\"b\": \"]}\"}, []], \"n\": null, \"t\": true,"
        " \"last\": {\"status\": \"rejected\", \"number\": 12, \"deep\": {}}, \"z\":-1.5}";
    char out[32], cut[sizeof(json)];
    size_t i;

    CHECK(json_text(json, "a", out, sizeof(out)) && !strcmp(out, "x\"y\n?"));
    CHECK(json_text(json, "a", out, 3) && !strcmp(out, "x\""));
    CHECK(json_text(json, "t", out, sizeof(out)) && !strcmp(out, "true"));
    CHECK(json_text(json, "last.status", out, sizeof(out)) && !strcmp(out, "rejected"));
    CHECK(json_text(json, "last.number", out, sizeof(out)) && !strcmp(out, "12"));
    CHECK(json_text(json, "z", out, sizeof(out)) && !strcmp(out, "-1.5"));
    CHECK(!json_text(json, "n", out, sizeof(out)) && !out[0]);
    CHECK(!json_text(json, "b", out, sizeof(out)));         /* only inside of a list */
    CHECK(!json_text(json, "last", out, sizeof(out)));
    CHECK(!json_text(json, "last.nothing", out, sizeof(out)));
    CHECK(!json_text(json, "a.b", out, sizeof(out)));
    CHECK(!json_text("", "a", out, sizeof(out)) && !json_text("{}", "a", out, sizeof(out)));
    CHECK(!json_text("[[[[[[[[[[[[[[[[[[[[", "a", out, sizeof(out)));
    CHECK(!json_text("{\"x\":[[[[[[[[[[[[[[[[[[[[[[1]]]]]]]]]]]]]]]]]]]]]],\"a\":1}", "a", out, sizeof(out)));
    /* Cut off anywhere: the sanitizers find reading behind the end. */
    for (i = 0; i < sizeof(json) - 1; i++) {
        char *exact = malloc(i + 1);
        memcpy(cut, json, i);
        cut[i] = '\0';
        memcpy(exact, cut, i + 1);
        json_text(exact, "z", out, sizeof(out));
        json_text(exact, "last.number", out, sizeof(out));
        free(exact);
    }
}

int main(void)
{
    int fd = mkstemp(file);

    if (fd < 0)
        return 1;
    close(fd);
    test_users();
    test_upload();
    test_json();
    unlink(file);
    puts(failures ? "FAILED" : "users, upload and json_text: OK");
    return failures != 0;
}
