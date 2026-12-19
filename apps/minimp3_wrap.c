#include <stdint.h>
#include <stddef.h>

/* Freestanding primitives (zero libc linkage) */
int abs(int x) { return x < 0 ? -x : x; }

int memcmp(const void *a, const void *b, size_t n) {
    const uint8_t *p = (const uint8_t *)a;
    const uint8_t *q = (const uint8_t *)b;
    while (n--) {
        if (*p != *q) return (int)*p - (int)*q;
        p++; q++;
    }
    return 0;
}

void *memcpy(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    while (n--) *d++ = *s++;
    return dst;
}

void *memmove(void *dst, const void *src, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    if (d < s) {
        while (n--) *d++ = *s++;
    } else if (d > s) {
        d += n;
        s += n;
        while (n--) *--d = *--s;
    }
    return dst;
}

void *memset(void *dst, int c, size_t n) {
    uint8_t *d = (uint8_t *)dst;
    uint8_t v = (uint8_t)c;
    while (n--) *d++ = v;
    return dst;
}

#define MINIMP3_ONLY_MP3
#define MINIMP3_NO_SIMD
#define MINIMP3_IMPLEMENTATION
#include "minimp3.h"

static mp3dec_t g_mp3d;

void mp3_c_reset(void) {
    __asm__ __volatile__("fninit");
    mp3dec_init(&g_mp3d);
}

int mp3_c_decode(const uint8_t *in_buf, int in_len, int16_t *pcm_out,
                 int *out_consumed, uint32_t *out_rate,
                 uint32_t *out_chans, uint32_t *out_kbps) {
    mp3dec_frame_info_t info;
    int samples = mp3dec_decode_frame(&g_mp3d, in_buf, in_len, pcm_out, &info);
    *out_consumed = info.frame_bytes;
    if (samples > 0) {
        *out_rate  = (uint32_t)info.hz;
        *out_chans = (uint32_t)info.channels;
        *out_kbps  = (uint32_t)info.bitrate_kbps;
        return samples * info.channels * 2;
    }
    return 0;
}
