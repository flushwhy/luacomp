/* Windows audio: waveOut with four small buffers, or a headless mixer dump. */
#ifdef _WIN32
#include "love_audio.h"
#include <windows.h>
#include <mmsystem.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#pragma comment(lib, "winmm.lib")

#define BUFFERS 4
#define BUF_FRAMES 512

static HWAVEOUT hwo;
static WAVEHDR hdr[BUFFERS];
static int16_t bufs[BUFFERS][BUF_FRAMES * 2];
static CRITICAL_SECTION cs;
static HANDLE thread, event;
static volatile int running;
static int headless_audio;
static FILE *dump;

static int env_flag(const char *name) {
  const char *s = getenv(name);
  return s && s[0] && strcmp(s, "0") != 0;
}

static int want_headless_audio(void) {
  return env_flag("LOVE_HEADLESS") || getenv("LOVE_FRAMES") || getenv("LOVE_INPUT") ||
         getenv("LOVE_SHOT") || getenv("LOVE_SHOT_AT") || getenv("LOVE_AUDIO_DUMP");
}

void audio_lock(void) {
  if (headless_audio || !running) return;
  EnterCriticalSection(&cs);
}
void audio_unlock(void) {
  if (headless_audio || !running) return;
  LeaveCriticalSection(&cs);
}

static void fill(int i) {
  EnterCriticalSection(&cs);
  audio_mix(bufs[i], BUF_FRAMES);
  LeaveCriticalSection(&cs);
  hdr[i].dwFlags &= ~WHDR_DONE;
  waveOutWrite(hwo, &hdr[i], sizeof(WAVEHDR));
}

static DWORD WINAPI audio_thread(LPVOID arg) {
  while (running) {
    WaitForSingleObject(event, 10);
    for (int i = 0; i < BUFFERS; i++)
      if (hdr[i].dwFlags & WHDR_DONE) fill(i);
  }
  return 0;
}

int aplat_open(int rate) {
  if (want_headless_audio()) {
    headless_audio = 1;
    const char *path = getenv("LOVE_AUDIO_DUMP");
    if (path) dump = fopen(path, "wb");
    return 1;
  }

  WAVEFORMATEX fmt = { WAVE_FORMAT_PCM, 2, (DWORD)rate, (DWORD)rate * 4, 4, 16, 0 };
  InitializeCriticalSection(&cs);
  event = CreateEventW(NULL, FALSE, FALSE, NULL);
  if (!event || waveOutOpen(&hwo, WAVE_MAPPER, &fmt, (DWORD_PTR)event, 0, CALLBACK_EVENT) != MMSYSERR_NOERROR) {
    if (event) CloseHandle(event);
    event = NULL;
    DeleteCriticalSection(&cs);
    hwo = NULL;
    return 0;
  }
  for (int i = 0; i < BUFFERS; i++) {
    hdr[i].lpData = (LPSTR)bufs[i];
    hdr[i].dwBufferLength = sizeof bufs[i];
    waveOutPrepareHeader(hwo, &hdr[i], sizeof(WAVEHDR));
    audio_mix(bufs[i], BUF_FRAMES);
    waveOutWrite(hwo, &hdr[i], sizeof(WAVEHDR));
  }
  running = 1;
  thread = CreateThread(NULL, 0, audio_thread, NULL, 0, NULL);
  return 1;
}

void aplat_close(void) {
  if (headless_audio) {
    if (dump) fclose(dump);
    dump = NULL;
    headless_audio = 0;
    return;
  }
  if (!running) return;
  running = 0;
  WaitForSingleObject(thread, 200);
  waveOutReset(hwo);
  waveOutClose(hwo);
}

void aplat_pump(void) {
  if (!headless_audio) return;
  int16_t buf[(AUDIO_RATE / 60) * 2];
  audio_mix(buf, AUDIO_RATE / 60);
  if (dump) fwrite(buf, sizeof buf, 1, dump);
}
#endif
