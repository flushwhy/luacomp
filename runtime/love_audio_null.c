/* Headless audio: mixes on demand; LOVE_AUDIO_DUMP=file.raw writes 44.1kHz stereo int16. */
#ifndef _WIN32
#include "love_audio.h"
#include <stdio.h>
#include <stdlib.h>

static FILE *dump;

void audio_lock(void) {}
void audio_unlock(void) {}

int aplat_open(int rate) {
  const char *path = getenv("LOVE_AUDIO_DUMP");
  if (path) dump = fopen(path, "wb");
  return 1;
}

void aplat_close(void) { if (dump) fclose(dump); dump = NULL; }

void aplat_pump(void) {
  int16_t buf[(AUDIO_RATE / 60) * 2];
  audio_mix(buf, AUDIO_RATE / 60);
  if (dump) fwrite(buf, sizeof buf, 1, dump);
}
#endif
