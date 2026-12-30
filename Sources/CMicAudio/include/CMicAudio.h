// The real-time core of the microphone link. Functions marked [RT] do not allocate, lock or call the system.
#ifndef CMicAudio_h
#define CMicAudio_h
#include <stdbool.h>
#include <stdint.h>

#define MIC_BLOCK 240        // 5 ms at 48 kHz, the smallest unit of the stream
#define MIC_RATE 48000

#pragma clang assume_nonnull begin

// ---- Single producer, single consumer queue: capture thread (RT) -> encoder thread ----
typedef struct mic_fifo mic_fifo;
mic_fifo *mic_fifo_create(uint32_t capacity_pow2);
void mic_fifo_destroy(mic_fifo *f);
uint32_t mic_fifo_write(mic_fifo *f, const float *src, uint32_t n);   // [RT] returns the samples written
uint32_t mic_fifo_read(mic_fifo *f, float *dst, uint32_t n);          // [RT] returns the samples read
uint32_t mic_fifo_count(const mic_fifo *f);

// ---- Jitter buffer with clock correction: network (one writer at a time) -> Core Audio IOProc (one reader) ----
typedef struct mic_jitter mic_jitter;
typedef struct {
    float latency_ms;     // how far the buffer is behind now
    float margin_ms;      // the safety margin aimed at
    float ratio_ppm;      // speed correction
    float peak;           // highest level since it was last read
    uint64_t lost_blocks;
    uint64_t underruns;
    bool playing;
} mic_stats;

mic_jitter *mic_jitter_create(void);
void mic_jitter_destroy(mic_jitter *j);
void mic_jitter_reset(mic_jitter *j);                                 // a new stream begins (writer)
void mic_jitter_write(mic_jitter *j, uint64_t block, const float *x); // MIC_BLOCK samples; a repeated block is ignored
void mic_jitter_read(mic_jitter *j, float *dst, uint32_t n);          // [RT]
mic_stats mic_jitter_stats(mic_jitter *j);                            // reads and clears the peak
mic_stats mic_jitter_stats_peek(mic_jitter *j);                       // only reads

#pragma clang assume_nonnull end
#endif
