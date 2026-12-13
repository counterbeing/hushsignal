#include "Playout.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/param.h>

// Planar Float32. One decoder writes, one audio render thread reads.
// Publish each index only after copying all channels. The render thread
// never allocates, waits for a lock, or calls into the UI.
struct LCPlayout {
    _Atomic uint64_t read;
    _Atomic uint64_t written;
    uint32_t channels, capacity, prime;
    bool primed;
    float samples[];
};

LCPlayout *LCMake(uint32_t channels, uint32_t capacity, uint32_t prime) {
    if (!channels || channels > 2 || !prime || capacity < prime || capacity > 192000) return NULL;
    LCPlayout *ring = calloc(1, sizeof(LCPlayout) + channels * capacity * sizeof(float));
    if (ring) {
        atomic_init(&ring->read, 0);
        atomic_init(&ring->written, 0);
        ring->channels = channels;
        ring->capacity = capacity;
        ring->prime = prime;
    }
    return ring;
}

void LCFree(LCPlayout *ring) { free(ring); }

uint64_t LCConsumed(LCPlayout *ring) {
    return atomic_load_explicit(&ring->read, memory_order_acquire);
}

static bool valid(const LCPlayout *ring, const AudioBufferList *list, uint32_t frames) {
    if (list->mNumberBuffers != ring->channels) return false;
    for (uint32_t i = 0; i < ring->channels; ++i) {
        const AudioBuffer *b = &list->mBuffers[i];
        if (!b->mData || b->mNumberChannels != 1 || b->mDataByteSize < frames * sizeof(float)) return false;
    }
    return true;
}

bool LCEnqueue(LCPlayout *ring, const AudioBufferList *input, uint32_t frames) {
    uint64_t written = atomic_load_explicit(&ring->written, memory_order_relaxed);
    if (written - LCConsumed(ring) + frames > ring->capacity || !valid(ring, input, frames)) return false;
    uint32_t offset = written % ring->capacity;
    uint32_t first = MIN(frames, ring->capacity - offset);
    for (uint32_t i = 0; i < ring->channels; ++i) {
        const float *src = input->mBuffers[i].mData;
        float *dst = ring->samples + i * ring->capacity;
        memcpy(dst + offset, src, first * sizeof(float));
        memcpy(dst, src + first, (frames - first) * sizeof(float));
    }
    atomic_store_explicit(&ring->written, written + frames, memory_order_release);
    return true;
}

uint32_t LCRender(LCPlayout *ring, AudioBufferList *output, uint32_t frames) {
    if (!valid(ring, output, frames)) {
        for (uint32_t i = 0; i < output->mNumberBuffers; ++i) {
            AudioBuffer b = output->mBuffers[i];
            if (b.mData) memset(b.mData, 0, b.mDataByteSize);
        }
        return 0;
    }
    uint64_t read = atomic_load_explicit(&ring->read, memory_order_relaxed);
    uint32_t available = (uint32_t)(atomic_load_explicit(&ring->written, memory_order_acquire) - read);
    uint32_t count = (ring->primed || available >= ring->prime) ? MIN(frames, available) : 0;
    uint32_t offset = read % ring->capacity;
    uint32_t first = MIN(count, ring->capacity - offset);
    for (uint32_t i = 0; i < ring->channels; ++i) {
        float *dst = output->mBuffers[i].mData;
        const float *src = ring->samples + i * ring->capacity;
        memcpy(dst, src + offset, first * sizeof(float));
        memcpy(dst + first, src, (count - first) * sizeof(float));
        memset(dst + count, 0, (frames - count) * sizeof(float));
    }
    if (frames) ring->primed = count == frames;
    atomic_store_explicit(&ring->read, read + count, memory_order_release);
    return count;
}
