/* Headless backend: scripted input, fixed clock, screenshot as PPM.
   LOVE_FRAMES=n  LOVE_SHOT=file.ppm  LOVE_INPUT="space:10-90;left:5-30;click:100,200@20" */
#ifndef _WIN32
#include "love_platform.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct { char key[24]; int start, end, mx, my, click; } Step;

static Step steps[64];
static int nsteps, frame, w_, h_;
static double fake_time;
static LEvent queue[64];
static int qhead, qtail;
static int inited;

static void push(LEvent e) { queue[qtail++ & 63] = e; }

static void parse_script(void) {
  const char *s = getenv("LOVE_INPUT");
  if (!s) return;
  char buf[1024];
  snprintf(buf, sizeof buf, "%s", s);
  for (char *tok = strtok(buf, ";"); tok && nsteps < 64; tok = strtok(NULL, ";")) {
    Step *st = &steps[nsteps];
    memset(st, 0, sizeof *st);
    if (strncmp(tok, "click:", 6) == 0) {
      st->click = 1;
      sscanf(tok + 6, "%d,%d@%d", &st->mx, &st->my, &st->start);
      st->end = st->start + 1;
    } else {
      char *colon = strchr(tok, ':');
      if (!colon) continue;
      *colon = 0;
      snprintf(st->key, sizeof st->key, "%s", tok);
      sscanf(colon + 1, "%d-%d", &st->start, &st->end);
    }
    nsteps++;
  }
}

static void emit_for_frame(void) {
  for (int i = 0; i < nsteps; i++) {
    Step *st = &steps[i];
    LEvent e;
    memset(&e, 0, sizeof e);
    if (st->click) {
      e.x = st->mx; e.y = st->my; e.button = 1;
      if (frame == st->start) { e.type = EV_MOUSEDOWN; push(e); }
      if (frame == st->end) { e.type = EV_MOUSEUP; push(e); }
      continue;
    }
    snprintf(e.key, sizeof e.key, "%s", st->key);
    if (frame == st->start) { e.type = EV_KEYDOWN; push(e); }
    if (frame == st->end + 1) { e.type = EV_KEYUP; push(e); }
  }
}

int plat_open(int w, int h, const char *title) {
  w_ = w; h_ = h;
  if (!inited) { inited = 1; parse_script(); }
  emit_for_frame();
  return 1;
}

void plat_resize(int w, int h) { w_ = w; h_ = h; }
void plat_close(void) {}
int plat_poll(LEvent *e) {
  if (qhead == qtail) return 0;
  *e = queue[qhead++ & 63];
  return 1;
}

static void save_ppm(const uint32_t *px, int w, int h) {
  const char *path = getenv("LOVE_SHOT");
  if (!path) return;
  FILE *f = fopen(path, "wb");
  if (!f) return;
  fprintf(f, "P6\n%d %d\n255\n", w, h);
  for (int i = 0; i < w * h; i++) {
    unsigned char rgb[3] = { (px[i] >> 16) & 255, (px[i] >> 8) & 255, px[i] & 255 };
    fwrite(rgb, 1, 3, f);
  }
  fclose(f);
}

void plat_present(const uint32_t *px, int w, int h) {
  int limit = getenv("LOVE_FRAMES") ? atoi(getenv("LOVE_FRAMES")) : 600;
  frame++;
  fake_time += 1.0 / 60.0;
  char name[300];
  const char *every = getenv("LOVE_SHOT_AT");
  if (every && getenv("LOVE_SHOT") && frame == atoi(every)) save_ppm(px, w, h);
  if (frame >= limit) save_ppm(px, w, h);
  emit_for_frame();
  (void)name;
}

double plat_time(void) { return fake_time; }
void plat_sleep(double seconds) { (void)seconds; }
void plat_set_title(const char *title) { (void)title; }
int plat_headless(void) { return 1; }
int plat_frame_limit(void) { return getenv("LOVE_FRAMES") ? atoi(getenv("LOVE_FRAMES")) : 600; }
#endif
