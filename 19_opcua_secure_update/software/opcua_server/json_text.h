/*
 * json_text.h — read single values out of the answer of the update service (JSON).
 */
#ifndef JSON_TEXT_H
#define JSON_TEXT_H

#include <stdbool.h>
#include <stddef.h>

/* The value at `path`, for example "last_result.status", as text: a string without its
 * quotes, numbers and true/false as they are written. Characters outside of ASCII become '?',
 * and a value that is too long is cut. Returns false, with an empty text, if it is not there,
 * is null, a list or an object, or if the JSON is damaged before it. */
bool json_text(const char *json, const char *path, char *out, size_t size);

#endif /* JSON_TEXT_H */
