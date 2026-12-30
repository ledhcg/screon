#include "CMicAudio.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct mic_fifo {
    uint32_t mask;
    _Alignas(64) _Atomic uint32_t w;
    _Alignas(64) _Atomic uint32_t r;
    float *buf;
};

mic_fifo *mic_fifo_create(uint32_t cap) {
    mic_fifo *f = NULL;
    if (posix_memalign((void **)&f, 64, sizeof *f)) abort();
    memset(f, 0, sizeof *f);
    f->mask = cap - 1;
    f->buf = calloc(cap, sizeof(float));
    if (!f->buf) abort();
    return f;
}

void mic_fifo_destroy(mic_fifo *f) { free(f->buf); free(f); }

uint32_t mic_fifo_count(const mic_fifo *f) {
    return atomic_load_explicit(&f->w, memory_order_acquire) - atomic_load_explicit(&f->r, memory_order_acquire);
}

uint32_t mic_fifo_write(mic_fifo *f, const float *src, uint32_t n) {
    uint32_t w = atomic_load_explicit(&f->w, memory_order_relaxed);
    uint32_t room = f->mask + 1 - (w - atomic_load_explicit(&f->r, memory_order_acquire));
    if (n > room) n = room;
    for (uint32_t i = 0; i < n; i++) f->buf[(w + i) & f->mask] = src[i];
    atomic_store_explicit(&f->w, w + n, memory_order_release);
    return n;
}

uint32_t mic_fifo_read(mic_fifo *f, float *dst, uint32_t n) {
    uint32_t r = atomic_load_explicit(&f->r, memory_order_relaxed);
    uint32_t have = atomic_load_explicit(&f->w, memory_order_acquire) - r;
    if (n > have) n = have;
    for (uint32_t i = 0; i < n; i++) dst[i] = f->buf[(r + i) & f->mask];
    atomic_store_explicit(&f->r, r + n, memory_order_release);
    return n;
}
