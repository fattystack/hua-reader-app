#ifndef DEXVM_FFI_H
#define DEXVM_FFI_H
#include <stdint.h>

typedef struct DexEngine DexEngine;

/* Host HTTP callback. Receives a JSON request {"method","url","headers":[[k,v]],"body":string|null}
   and returns a strdup/malloc'd JSON response {"code":int,"message":str,"headers":[[k,v]],"body_b64":str|null}.
   The engine free()s the returned pointer. Called synchronously on the thread that called the engine. */
typedef char *(*DexHttpCallback)(void *user, const char *request_json);

/* Every *_json call returns a malloc'd UTF-8 JSON string (free with dex_free_string):
   success => the payload, failure => {"error": "..."}. dex_open returns NULL on failure
   and writes a malloc'd message to *err. The engine is single-threaded: call it from ONE thread
   with a big stack (>= 16 MB). */
DexEngine *dex_open(const char *apk_path, char **err);
void dex_close(DexEngine *e);
void dex_set_http(DexEngine *e, DexHttpCallback cb, void *user);
char *dex_sources_json(DexEngine *e);
char *dex_popular_json(DexEngine *e, int32_t source, int32_t page);
char *dex_latest_json(DexEngine *e, int32_t source, int32_t page);
char *dex_search_json(DexEngine *e, int32_t source, int32_t page, const char *query);
char *dex_image_json(DexEngine *e, int32_t source, const char *page_url, const char *image_url); /* {"body_b64"} via imageRequest + host HTTP */
/* Details and chapters in one call: {"manga", "chapters"}. chapters_json is the chapters saved so far (array). */
char *dex_update_json(DexEngine *e, int32_t source, const char *manga_json, const char *chapters_json);
char *dex_pages_json(DexEngine *e, int32_t source, const char *chapter_json);
void dex_free_string(char *s);

#endif
