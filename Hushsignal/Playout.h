#ifndef LC_PLAYOUT_H
#define LC_PLAYOUT_H
#include <AudioToolbox/AudioToolbox.h>
#include <stdbool.h>

typedef struct LCPlayout LCPlayout;

LCPlayout *LCMake(uint32_t channels, uint32_t capacity, uint32_t prime);
void LCFree(LCPlayout *ring);
bool LCEnqueue(LCPlayout *ring, const AudioBufferList *input, uint32_t frames);
uint64_t LCConsumed(LCPlayout *ring);
uint32_t LCRender(LCPlayout *ring, AudioBufferList *output, uint32_t frames);
#endif
