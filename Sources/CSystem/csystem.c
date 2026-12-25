#ifndef __APPLE__
#define _GNU_SOURCE
#endif
#include "csystem.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>

int ns_stat_path(const char *path, int follow, ns_stat *o) {
    struct stat s;
    if ((follow ? stat(path, &s) : lstat(path, &s)) != 0) return errno;
    memset(o, 0, sizeof *o);
    o->mode = s.st_mode; o->size = s.st_size; o->blocks = s.st_blocks; o->nlink = (int64_t)s.st_nlink;
    o->dev = (int64_t)s.st_dev; o->ino = s.st_ino;
#ifdef __APPLE__
    o->mtime_ns = (int64_t)s.st_mtimespec.tv_sec * 1000000000LL + s.st_mtimespec.tv_nsec;
    o->birth_ns = (int64_t)s.st_birthtimespec.tv_sec * 1000000000LL + s.st_birthtimespec.tv_nsec;
    o->flags = s.st_flags;
#else
    o->mtime_ns = (int64_t)s.st_mtim.tv_sec * 1000000000LL + s.st_mtim.tv_nsec;
#endif
    return 0;
}

int ns_rename_excl(const char *a, const char *b) {
#ifdef __APPLE__
    return renamex_np(a, b, RENAME_EXCL) == 0 ? 0 : errno;
#else
    return renameat2(AT_FDCWD, a, AT_FDCWD, b, RENAME_NOREPLACE) == 0 ? 0 : errno;
#endif
}

int ns_set_mtime(const char *path, int64_t ns) {
    struct timespec t[2];
    t[0].tv_sec = t[1].tv_sec = ns / 1000000000LL;
    t[0].tv_nsec = t[1].tv_nsec = ns % 1000000000LL;
    return utimensat(AT_FDCWD, path, t, 0) == 0 ? 0 : errno;
}

int64_t ns_inflate(const uint8_t *src, size_t n, uint8_t *dst, size_t cap) {
    z_stream z;
    memset(&z, 0, sizeof z);
    if (inflateInit2(&z, -15) != Z_OK) return -1;
    z.next_in = (Bytef *)src; z.avail_in = (uInt)n;
    z.next_out = dst; z.avail_out = (uInt)cap;
    int r = inflate(&z, Z_FINISH);
    int64_t got = (int64_t)z.total_out;
    inflateEnd(&z);
    return (r == Z_STREAM_END || r == Z_BUF_ERROR || r == Z_OK) ? got : -1;
}

int ns_bind_text(sqlite3_stmt *s, int i, const char *t) { return sqlite3_bind_text(s, i, t, -1, SQLITE_TRANSIENT); }

static const uint32_t K[64] = {
0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,
0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,
0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,
0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,
0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,
0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};
#define R(x, n) (((x) >> (n)) | ((x) << (32 - (n))))
static void block(ns_sha256 *c, const uint8_t *p) {
    uint32_t w[64], v[8];
    for (int i = 0; i < 16; i++) w[i] = (uint32_t)p[4*i] << 24 | (uint32_t)p[4*i+1] << 16 | (uint32_t)p[4*i+2] << 8 | p[4*i+3];
    for (int i = 16; i < 64; i++) {
        uint32_t a = w[i-15], b = w[i-2];
        w[i] = w[i-16] + (R(a,7) ^ R(a,18) ^ (a >> 3)) + w[i-7] + (R(b,17) ^ R(b,19) ^ (b >> 10));
    }
    memcpy(v, c->h, 32);
    for (int i = 0; i < 64; i++) {
        uint32_t t1 = v[7] + (R(v[4],6) ^ R(v[4],11) ^ R(v[4],25)) + ((v[4] & v[5]) ^ (~v[4] & v[6])) + K[i] + w[i];
        uint32_t t2 = (R(v[0],2) ^ R(v[0],13) ^ R(v[0],22)) + ((v[0] & v[1]) ^ (v[0] & v[2]) ^ (v[1] & v[2]));
        v[7] = v[6]; v[6] = v[5]; v[5] = v[4]; v[4] = v[3] + t1; v[3] = v[2]; v[2] = v[1]; v[1] = v[0]; v[0] = t1 + t2;
    }
    for (int i = 0; i < 8; i++) c->h[i] += v[i];
}
void ns_sha256_init(ns_sha256 *c) {
    static const uint32_t H[8] = {0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19};
    memcpy(c->h, H, 32); c->len = 0; c->n = 0;
}
void ns_sha256_update(ns_sha256 *c, const uint8_t *p, size_t n) {
    c->len += n;
    while (n) {
        if (c->n == 0 && n >= 64) { block(c, p); p += 64; n -= 64; continue; }
        size_t k = 64 - c->n; if (k > n) k = n;
        memcpy(c->buf + c->n, p, k); c->n += k; p += k; n -= k;
        if (c->n == 64) { block(c, c->buf); c->n = 0; }
    }
}
void ns_sha256_final(ns_sha256 *c, uint8_t out[32]) {
    uint64_t bits = c->len * 8;
    uint8_t one = 0x80, zero = 0, l[8];
    ns_sha256_update(c, &one, 1);
    while (c->n != 56) ns_sha256_update(c, &zero, 1);
    for (int i = 0; i < 8; i++) l[i] = (uint8_t)(bits >> (56 - 8 * i));
    ns_sha256_update(c, l, 8);
    for (int i = 0; i < 8; i++) { out[4*i] = c->h[i] >> 24; out[4*i+1] = c->h[i] >> 16; out[4*i+2] = c->h[i] >> 8; out[4*i+3] = c->h[i]; }
}
