#include "CMicAudio.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

// How it works:
//  * Every 5 ms block has a fixed slot given by its number, so repeated and reordered blocks sort themselves out.
//  * The reader watches the LOWEST fill level of each 0.5 s window and pulls it towards `margin` by resampling at most 0.5% off speed,
//    which cannot be heard. That corrects both network jitter and the drift between the two clocks.
//  * Running dry, or nearly: the margin grows at once. A calm network: it shrinks slowly.

#define SLOTS 512                     // 2,56 s
#define TAPS 32
#define PHASES 256

// ---- Latency policy: low latency against bad networks ----
#define MARGIN_MIN   (3 * 48)         // 3 ms
#define MARGIN_START (10 * 48)
#define MARGIN_MAX   (150 * 48)
#define MARGIN_DECAY 2                // samples per 0.5 s window, about 5 ms a minute
#define WINDOW       (MIC_RATE / 2)
#define MAX_CORR     0.005
#define JUMP_EXCESS  (120 * 48)       // further behind than this: cut instead of speeding up

// Called every 0.5 s. `low` is the lowest level just seen, `margin` the wanted one.
// Nearly dry (low < margin/2): widen at once, before anybody hears a gap.
static double next_margin(double margin, double low) {
    double want = low < margin / 2 ? margin + (margin / 2 - low) : margin - MARGIN_DECAY;
    return fmax(MARGIN_MIN, fmin(MARGIN_MAX, want));
}

typedef struct {
    _Atomic uint64_t tag;             // (epoch << 40) | (block + 1)
    float x[MIC_BLOCK];
} slot;

struct mic_jitter {
    slot slots[SLOTS];
    _Alignas(64) _Atomic uint64_t head;      // (epoch << 40) | highest block that arrived + 1
    _Atomic uint64_t first;                  // first block of the epoch
    uint64_t w_epoch;                        // writer only
    bool w_started;

    // reader only
    _Alignas(64) uint64_t epoch;
    uint64_t next;                           // next source sample
    bool playing;
    double frac, ratio;
    double margin;
    uint32_t hold;                           // windows to wait until the correction has caught up with a new margin
    int64_t win_min;
    uint32_t win_n;
    float gain, last;
    float hist[TAPS * 2];
    uint32_t hpos;
    float table[PHASES + 1][TAPS];

    _Atomic uint64_t s_lost, s_under;
    _Atomic float s_lat, s_margin, s_ppm, s_peak;
    _Atomic bool s_playing;
};

#define IDX_MASK ((1ull << 40) - 1)

mic_jitter *mic_jitter_create(void) {
    mic_jitter *j = NULL;
    if (posix_memalign((void **)&j, 64, sizeof *j)) abort();
    memset(j, 0, sizeof *j);
    j->ratio = 1;
    j->margin = MARGIN_START;
    // Sinc interpolation table with a Blackman window, normalised to unity gain
    for (int p = 0; p <= PHASES; p++) {
        double f = (double)p / PHASES, sum = 0, t[TAPS];
        for (int k = 0; k < TAPS; k++) {
            double d = k - (TAPS / 2 - 1) - f;
            double s = fabs(d) < 1e-9 ? 1 : sin(M_PI * d) / (M_PI * d);
            double u = (d + TAPS / 2.0) / TAPS;
            double win = (u <= 0 || u >= 1) ? 0 : 0.42 - 0.5 * cos(2 * M_PI * u) + 0.08 * cos(4 * M_PI * u);
            sum += t[k] = s * win;
        }
        for (int k = 0; k < TAPS; k++) j->table[p][k] = (float)(t[k] / sum);
    }
    return j;
}

void mic_jitter_destroy(mic_jitter *j) { free(j); }

void mic_jitter_reset(mic_jitter *j) {
    j->w_epoch++;
    j->w_started = false;
}

void mic_jitter_write(mic_jitter *j, uint64_t block, const float *x) {
    uint64_t ep = j->w_epoch << 40, tag = ep | (block + 1);
    uint64_t head = atomic_load_explicit(&j->head, memory_order_relaxed) & IDX_MASK;
    // Too old: it must not overwrite the slot of newer data
    if (j->w_started && block + SLOTS / 2 < head) return;

    slot *s = &j->slots[block % SLOTS];
    if (atomic_load_explicit(&s->tag, memory_order_relaxed) == tag) return;
    atomic_store_explicit(&s->tag, 0, memory_order_relaxed);
    atomic_thread_fence(memory_order_release);
    memcpy(s->x, x, sizeof s->x);
    atomic_store_explicit(&s->tag, tag, memory_order_release);

    if (!j->w_started) {
        j->w_started = true;
        atomic_store_explicit(&j->first, block, memory_order_relaxed);
        atomic_store_explicit(&j->head, ep | (block + 1), memory_order_release);
    } else if (block + 1 > head) {
        atomic_store_explicit(&j->head, ep | (block + 1), memory_order_release);
    }
}

// The next source sample. A missing block fades to silence, so there is no click.
static inline float next_sample(mic_jitter *j, bool *valid) {
    uint64_t b = j->next / MIC_BLOCK;
    slot *s = &j->slots[b % SLOTS];
    bool ok = atomic_load_explicit(&s->tag, memory_order_acquire) == ((j->epoch << 40) | (b + 1));
    if (ok) j->last = s->x[j->next % MIC_BLOCK];
    *valid = ok;
    j->next++;
    return j->last;
}

static inline void push(mic_jitter *j, float v) {
    j->hist[j->hpos] = j->hist[j->hpos + TAPS] = v;
    j->hpos = (j->hpos + 1) % TAPS;
}

void mic_jitter_read(mic_jitter *j, float *dst, uint32_t n) {
    const float ramp = 1.0f / 96;     // 2 ms
    uint64_t h = atomic_load_explicit(&j->head, memory_order_acquire);
    uint64_t ep = h >> 40, head = (h & IDX_MASK) * MIC_BLOCK;

    if (ep != j->epoch) {
        j->epoch = ep;
        j->playing = false;
        j->margin = MARGIN_START;
        j->next = atomic_load_explicit(&j->first, memory_order_relaxed) * MIC_BLOCK;
    }

    int64_t lead = (int64_t)(head - j->next) - (int64_t)n;   // what is left after this read
    if (head == 0) {
        j->playing = false;
    } else if (!j->playing) {
        if (lead >= (int64_t)j->margin) {
            j->next = head - n - (uint64_t)j->margin;
            j->playing = true;
            j->ratio = 1;
            j->win_min = INT64_MAX;
            j->win_n = 0;
            j->hold = 0;
        }
    } else if (lead < 4) {
        // Ran dry: stop reading and fill up again, with a larger margin
        j->playing = false;
        j->margin = fmin(MARGIN_MAX, j->margin * 1.5 + 2 * 48);
        atomic_fetch_add_explicit(&j->s_under, 1, memory_order_relaxed);
    } else {
        if (lead < j->win_min) j->win_min = lead;
        j->win_n += n;
        if (j->win_n >= WINDOW) {
            double err = (double)j->win_min - j->margin;
            if (err > JUMP_EXCESS) {
                j->next += (uint64_t)err;
                j->gain = 0;
                j->ratio = 1;
            } else {
                double c = err / (2.0 * MIC_RATE);            // correct the whole error in about 2 s
                j->ratio = 1 + fmax(-MAX_CORR, fmin(MAX_CORR, c));
            }
            if (j->hold) {
                j->hold--;       // just widened: the level has not risen yet, do not widen twice
            } else {
                double m = next_margin(j->margin, (double)j->win_min);
                if (m > j->margin) j->hold = 1 + (uint32_t)((m - j->margin) / (MAX_CORR * WINDOW));
                j->margin = m;
            }
            j->win_min = INT64_MAX;
            j->win_n = 0;
        }
    }

    float peak = 0;
    uint64_t lost = 0;
    for (uint32_t i = 0; i < n; i++) {
        j->frac += j->ratio;
        while (j->frac >= 1) {
            j->frac -= 1;
            bool ok = false;
            float v = j->playing ? next_sample(j, &ok) : j->last;
            if (j->playing && !ok && (j->next - 1) % MIC_BLOCK == 0) lost++;
            j->gain = ok ? fminf(1, j->gain + ramp) : fmaxf(0, j->gain - ramp);
            push(j, v * j->gain);
        }
        double ph = j->frac * PHASES;
        int p = (int)ph;
        float a = (float)(ph - p), y0 = 0, y1 = 0;
        const float *x = j->hist + j->hpos, *t0 = j->table[p], *t1 = j->table[p + 1];
        for (int k = 0; k < TAPS; k++) { y0 += x[k] * t0[k]; y1 += x[k] * t1[k]; }
        float y = y0 + a * (y1 - y0);
        dst[i] = y;
        if (fabsf(y) > peak) peak = fabsf(y);
    }

    if (lost) atomic_fetch_add_explicit(&j->s_lost, lost, memory_order_relaxed);
    if (peak > atomic_load_explicit(&j->s_peak, memory_order_relaxed))
        atomic_store_explicit(&j->s_peak, peak, memory_order_relaxed);
    atomic_store_explicit(&j->s_lat, j->playing ? (float)(lead + n) / 48.0f : 0, memory_order_relaxed);
    atomic_store_explicit(&j->s_margin, (float)j->margin / 48.0f, memory_order_relaxed);
    atomic_store_explicit(&j->s_ppm, (float)((j->ratio - 1) * 1e6), memory_order_relaxed);
    atomic_store_explicit(&j->s_playing, j->playing, memory_order_relaxed);
}

mic_stats mic_jitter_stats_peek(mic_jitter *j) {
    return (mic_stats){
        .latency_ms = atomic_load_explicit(&j->s_lat, memory_order_relaxed),
        .margin_ms = atomic_load_explicit(&j->s_margin, memory_order_relaxed),
        .ratio_ppm = atomic_load_explicit(&j->s_ppm, memory_order_relaxed),
        .peak = atomic_load_explicit(&j->s_peak, memory_order_relaxed),
        .lost_blocks = atomic_load_explicit(&j->s_lost, memory_order_relaxed),
        .underruns = atomic_load_explicit(&j->s_under, memory_order_relaxed),
        .playing = atomic_load_explicit(&j->s_playing, memory_order_relaxed),
    };
}

mic_stats mic_jitter_stats(mic_jitter *j) {
    mic_stats s = mic_jitter_stats_peek(j);
    atomic_store_explicit(&j->s_peak, 0, memory_order_relaxed);
    return s;
}
