#ifndef NESTORA_CSYSTEM_H
#define NESTORA_CSYSTEM_H
#include <stdint.h>
#include <stddef.h>
#include <sqlite3.h>

typedef struct {
    uint32_t mode;
    int64_t size;
    int64_t mtime_ns;
    int64_t birth_ns;
    uint32_t flags;
    int64_t blocks;
    int64_t nlink;
    int64_t dev;
    uint64_t ino;
} ns_stat;

/// 0 on success, otherwise errno.
int ns_stat_path(const char *path, int follow, ns_stat *out);
/// Rename that the kernel refuses when the destination exists. 0 on success, otherwise errno.
int ns_rename_excl(const char *from, const char *to);
/// Clear Finder flags such as "hidden" is never done; this only sets a file's times.
int ns_set_mtime(const char *path, int64_t mtime_ns);
/// Raw deflate. Returns the number of bytes written, or -1.
int64_t ns_inflate(const uint8_t *src, size_t n, uint8_t *dst, size_t cap);

typedef struct { uint32_t h[8]; uint64_t len; uint8_t buf[64]; size_t n; } ns_sha256;
void ns_sha256_init(ns_sha256 *c);
void ns_sha256_update(ns_sha256 *c, const uint8_t *p, size_t n);
void ns_sha256_final(ns_sha256 *c, uint8_t out[32]);
/// SQLITE_TRANSIENT is a macro Swift cannot import.
int ns_bind_text(sqlite3_stmt *s, int i, const char *t);
#endif
