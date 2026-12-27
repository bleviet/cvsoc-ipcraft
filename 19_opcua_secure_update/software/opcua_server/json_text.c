/*
 * json_text.c — see json_text.h.
 */
#include <string.h>

#include "json_text.h"

#define DEPTH_MAX 16

static const char *space(const char *p)
{
    return p + strspn(p, " \t\r\n");
}

/* A string, from its first quote on. Returns what follows it, or NULL. */
static const char *string(const char *p, char *out, size_t size)
{
    size_t n = 0;

    if (*p++ != '"')
        return NULL;
    for (; *p != '"'; p++) {
        char c = *p;
        if (!c)
            return NULL;
        if (c == '\\') {
            const char *found;
            if (!*++p)
                return NULL;
            found = strchr("n\nt\tr\rb\bf\f", *p);
            c = found ? found[1] : *p;
            if (*p == 'u') {
                if (strspn(p + 1, "0123456789abcdefABCDEF") < 4)
                    return NULL;
                p += 4;
                c = '?';
            }
        } else if ((unsigned char)c >= 0x80) {
            c = '?';
        }
        if (n + 1 < size)
            out[n++] = c;
    }
    if (size)
        out[n] = '\0';
    return p + 1;
}

/* Step over any value. */
static const char *skip(const char *p, int depth)
{
    char close;

    p = space(p);
    if (*p == '"')
        return string(p, NULL, 0);
    if (*p != '{' && *p != '[') {
        size_t n = strcspn(p, ",]} \t\r\n");
        return n ? p + n : NULL;
    }
    if (depth == DEPTH_MAX)
        return NULL;
    close = *p == '{' ? '}' : ']';
    p = space(p + 1);
    if (*p == close)
        return p + 1;
    for (;;) {
        if (close == '}') {
            p = string(space(p), NULL, 0);
            if (!p || *(p = space(p)) != ':')
                return NULL;
            p++;
        }
        p = skip(p, depth + 1);
        if (!p)
            return NULL;
        p = space(p);
        if (*p == close)
            return p + 1;
        if (*p++ != ',')
            return NULL;
    }
}

/* The value of a member of the object at p, or NULL */
static const char *member(const char *p, const char *name, size_t len)
{
    char key[64];

    p = space(p);
    if (*p++ != '{' || *space(p) == '}')
        return NULL;
    for (;;) {
        p = string(space(p), key, sizeof(key));
        if (!p || *(p = space(p)) != ':')
            return NULL;
        p = space(p + 1);
        if (strlen(key) == len && !memcmp(key, name, len))
            return p;
        p = skip(p, 0);
        if (!p || *(p = space(p)) != ',')
            return NULL;
        p++;
    }
}

bool json_text(const char *json, const char *path, char *out, size_t size)
{
    const char *p = json;
    size_t len;

    out[0] = '\0';
    for (;; path += len + 1) {
        len = strcspn(path, ".");
        p = member(p, path, len);
        if (!p)
            return false;
        if (!path[len])
            break;
    }
    if (*p == '"') {
        if (string(p, out, size))
            return true;
        out[0] = '\0';
        return false;
    }
    len = strcspn(p, ",]} \t\r\n");
    if (*p == '{' || *p == '[' || !len || (len == 4 && !memcmp(p, "null", 4)))
        return false;
    if (len >= size)
        len = size - 1;
    memcpy(out, p, len);
    out[len] = '\0';
    return true;
}
