/* Windows audio: waveOut with four small buffers refilled by a mixer thread. */
#ifdef _WIN32
#include "love_audio.h"
#include <windows.h>
#include <mmsystem.h>
#pragma comment(lib, "winmm.lib")

#define BUFFERS 4
#define BUF_FRAMES 512

static HWAVEOUT hwo;
static WAVEHDR hdr[BUFFERS];
static int16_t bufs[BUFFERS][BUF_FRAMES * 2];
static CRITICAL_SECTION cs;
static HANDLE thread, event;
static volatile int running;

void audio_lock(void) { if (running) EnterCriticalSection(&cs); }
void audio_unlock(void) { if (running) LeaveCriticalSection(&cs); }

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
  WAVEFORMATEX fmt = { WAVE_FORMAT_PCM, 2, (DWORD)rate, (DWORD)rate * 4, 4, 16, 0 };
  InitializeCriticalSection(&cs);
  event = CreateEventW(NULL, FALSE, FALSE, NULL);
  if (waveOutOpen(&hwo, WAVE_MAPPER, &fmt, (DWORD_PTR)event, 0, CALLBACK_EVENT) != MMSYSERR_NOERROR) return 0;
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
  if (!running) return;
  running = 0;
  WaitForSingleObject(thread, 200);
  waveOutReset(hwo);
  waveOutClose(hwo);
}

void aplat_pump(void) {}
#endif
