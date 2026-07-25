#ifndef LOVE_AUDIO_H
#define LOVE_AUDIO_H
#include <stdint.h>

#define AUDIO_RATE 44100

typedef struct Sound { int16_t *pcm; int frames; int rate; } Sound;

void audio_mix(int16_t *out, int frames);
void audio_lock(void);
void audio_unlock(void);

int aplat_open(int rate);
void aplat_close(void);
void aplat_pump(void);
#endif
