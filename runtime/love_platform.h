#ifndef LOVE_PLATFORM_H
#define LOVE_PLATFORM_H
#include <stdint.h>

enum { EV_QUIT, EV_KEYDOWN, EV_KEYUP, EV_MOUSEDOWN, EV_MOUSEUP, EV_MOUSEMOVE, EV_WHEEL, EV_TEXT };

typedef struct {
  int type;
  int x, y, button, repeat;
  char key[24];
} LEvent;

int plat_open(int w, int h, const char *title);
void plat_resize(int w, int h);
void plat_close(void);
int plat_poll(LEvent *e);
void plat_present(const uint32_t *px, int w, int h);
double plat_time(void);
void plat_sleep(double seconds);
void plat_set_title(const char *title);
int plat_headless(void);
int plat_frame_limit(void);
#endif
