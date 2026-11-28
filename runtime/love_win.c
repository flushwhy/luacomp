/* Win32 backend: one window, a 32-bit pixel buffer blitted with StretchDIBits.
   Setting any of LOVE_HEADLESS=1, LOVE_FRAMES, LOVE_INPUT, LOVE_SHOT or
   LOVE_SHOT_AT switches to the scripted headless mode used on Linux:
   LOVE_FRAMES=n  LOVE_SHOT=file.ppm
   LOVE_INPUT="space:10-90;left:5-30;click:100,200@20" */
#ifdef _WIN32
#include "love_platform.h"
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#pragma comment(lib, "user32.lib")
#pragma comment(lib, "gdi32.lib")
#pragma comment(lib, "winmm.lib")

static HWND hwnd;
static HDC hdc;
static int W, H;
static LEvent queue[256];
static int qhead, qtail;
static LARGE_INTEGER freq, start;

static int headless, frame, script_inited;
static double fake_time;

typedef struct { char key[24]; int start, end, mx, my, click; } Step;
static Step steps[64];
static int nsteps;

static void push(LEvent e) {
  if (qtail - qhead < 256) queue[qtail++ & 255] = e;
}

static int env_flag(const char *name) {
  const char *s = getenv(name);
  return s && s[0] && strcmp(s, "0") != 0;
}

static int want_headless(void) {
  return env_flag("LOVE_HEADLESS") || getenv("LOVE_FRAMES") || getenv("LOVE_INPUT") ||
         getenv("LOVE_SHOT") || getenv("LOVE_SHOT_AT");
}

static int headless_limit(void) {
  const char *s = getenv("LOVE_FRAMES");
  return s ? atoi(s) : 600;
}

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

static void key_name(WPARAM w, LPARAM l, char *out) {
  out[0] = 0;
  int ext = (l >> 24) & 1;
  if (w >= 'A' && w <= 'Z') { out[0] = (char)(w - 'A' + 'a'); out[1] = 0; return; }
  if (w >= '0' && w <= '9') { out[0] = (char)w; out[1] = 0; return; }
  if (w >= VK_F1 && w <= VK_F12) { sprintf(out, "f%d", (int)(w - VK_F1 + 1)); return; }
  if (w >= VK_NUMPAD0 && w <= VK_NUMPAD9) { sprintf(out, "kp%d", (int)(w - VK_NUMPAD0)); return; }
  const char *name = NULL;
  switch (w) {
    case VK_SPACE: name = "space"; break;
    case VK_RETURN: name = ext ? "kpenter" : "return"; break;
    case VK_ESCAPE: name = "escape"; break;
    case VK_BACK: name = "backspace"; break;
    case VK_TAB: name = "tab"; break;
    case VK_LEFT: name = "left"; break;
    case VK_RIGHT: name = "right"; break;
    case VK_UP: name = "up"; break;
    case VK_DOWN: name = "down"; break;
    case VK_HOME: name = "home"; break;
    case VK_END: name = "end"; break;
    case VK_PRIOR: name = "pageup"; break;
    case VK_NEXT: name = "pagedown"; break;
    case VK_INSERT: name = "insert"; break;
    case VK_DELETE: name = "delete"; break;
    case VK_SHIFT: name = MapVirtualKeyW((l >> 16) & 255, MAPVK_VSC_TO_VK_EX) == VK_RSHIFT ? "rshift" : "lshift"; break;
    case VK_CONTROL: name = ext ? "rctrl" : "lctrl"; break;
    case VK_MENU: name = ext ? "ralt" : "lalt"; break;
    case VK_OEM_COMMA: name = ","; break;
    case VK_OEM_PERIOD: name = "."; break;
    case VK_OEM_MINUS: name = "-"; break;
    case VK_OEM_PLUS: name = "="; break;
    case VK_OEM_1: name = ";"; break;
    case VK_OEM_2: name = "/"; break;
    case VK_OEM_3: name = "`"; break;
    case VK_OEM_4: name = "["; break;
    case VK_OEM_5: name = "\\"; break;
    case VK_OEM_6: name = "]"; break;
    case VK_OEM_7: name = "'"; break;
    case VK_CAPITAL: name = "capslock"; break;
  }
  if (name) strcpy(out, name);
}

static void push_mouse(int type, LPARAM l, int button) {
  LEvent e;
  memset(&e, 0, sizeof e);
  e.type = type;
  e.x = (short)LOWORD(l);
  e.y = (short)HIWORD(l);
  e.button = button;
  push(e);
}

static LRESULT CALLBACK wndproc(HWND h, UINT m, WPARAM w, LPARAM l) {
  LEvent e;
  memset(&e, 0, sizeof e);
  switch (m) {
    case WM_CLOSE: e.type = EV_QUIT; push(e); return 0;
    case WM_SYSKEYDOWN: if (w == VK_F4) break;
    case WM_KEYDOWN:
      e.type = EV_KEYDOWN;
      e.repeat = (l >> 30) & 1;
      key_name(w, l, e.key);
      if (e.key[0]) push(e);
      return 0;
    case WM_SYSKEYUP:
    case WM_KEYUP:
      e.type = EV_KEYUP;
      key_name(w, l, e.key);
      if (e.key[0]) push(e);
      return 0;
    case WM_CHAR:
      if (w >= 32 && w < 127) { e.type = EV_TEXT; e.key[0] = (char)w; push(e); }
      return 0;
    case WM_LBUTTONDOWN: SetCapture(h); push_mouse(EV_MOUSEDOWN, l, 1); return 0;
    case WM_LBUTTONUP: ReleaseCapture(); push_mouse(EV_MOUSEUP, l, 1); return 0;
    case WM_RBUTTONDOWN: push_mouse(EV_MOUSEDOWN, l, 2); return 0;
    case WM_RBUTTONUP: push_mouse(EV_MOUSEUP, l, 2); return 0;
    case WM_MBUTTONDOWN: push_mouse(EV_MOUSEDOWN, l, 3); return 0;
    case WM_MBUTTONUP: push_mouse(EV_MOUSEUP, l, 3); return 0;
    case WM_MOUSEMOVE: push_mouse(EV_MOUSEMOVE, l, 0); return 0;
    case WM_MOUSEWHEEL:
      e.type = EV_WHEEL;
      e.y = (short)HIWORD(w) / WHEEL_DELTA;
      push(e);
      return 0;
  }
  return DefWindowProcW(h, m, w, l);
}

static void wide(const char *s, wchar_t *out, int cap) { MultiByteToWideChar(CP_UTF8, 0, s, -1, out, cap); }

int plat_open(int w, int h, const char *title) {
  W = w; H = h;
  qhead = qtail = 0;
  headless = want_headless();
  if (headless) {
    frame = 0;
    fake_time = 0;
    if (!script_inited) { script_inited = 1; parse_script(); }
    emit_for_frame();
    return 1;
  }

  SetProcessDPIAware();
  timeBeginPeriod(1);
  QueryPerformanceFrequency(&freq);
  QueryPerformanceCounter(&start);
  WNDCLASSW wc;
  memset(&wc, 0, sizeof wc);
  wc.lpfnWndProc = wndproc;
  wc.hInstance = GetModuleHandleW(NULL);
  wc.hCursor = LoadCursorW(NULL, (LPCWSTR)IDC_ARROW);
  wc.lpszClassName = L"luacomp_love";
  RegisterClassW(&wc);
  DWORD style = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX;
  RECT r = { 0, 0, w, h };
  AdjustWindowRect(&r, style, FALSE);
  wchar_t wt[256];
  wide(title, wt, 256);
  hwnd = CreateWindowExW(0, L"luacomp_love", wt, style, CW_USEDEFAULT, CW_USEDEFAULT,
                         r.right - r.left, r.bottom - r.top, NULL, NULL, wc.hInstance, NULL);
  if (!hwnd) return 0;
  hdc = GetDC(hwnd);
  ShowWindow(hwnd, SW_SHOW);
  return 1;
}

void plat_resize(int w, int h) {
  W = w; H = h;
  if (headless || !hwnd) return;
  DWORD style = (DWORD)GetWindowLongW(hwnd, GWL_STYLE);
  RECT r = { 0, 0, w, h };
  AdjustWindowRect(&r, style, FALSE);
  SetWindowPos(hwnd, NULL, 0, 0, r.right - r.left, r.bottom - r.top, SWP_NOMOVE | SWP_NOZORDER);
}

void plat_close(void) {
  if (hwnd) DestroyWindow(hwnd);
  hwnd = NULL;
  hdc = NULL;
  qhead = qtail = 0;
}

int plat_poll(LEvent *out) {
  if (headless) {
    if (qhead == qtail) return 0;
    *out = queue[qhead++ & 255];
    return 1;
  }
  MSG msg;
  while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
  }
  if (qhead == qtail) return 0;
  *out = queue[qhead++ & 255];
  return 1;
}

void plat_present(const uint32_t *px, int w, int h) {
  if (headless) {
    int limit = headless_limit();
    frame++;
    fake_time += 1.0 / 60.0;
    const char *every = getenv("LOVE_SHOT_AT");
    if (every && getenv("LOVE_SHOT") && frame == atoi(every)) save_ppm(px, w, h);
    if (frame >= limit) save_ppm(px, w, h);
    emit_for_frame();
    return;
  }
  BITMAPINFO bmi;
  memset(&bmi, 0, sizeof bmi);
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = w;
  bmi.bmiHeader.biHeight = -h;
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;
  StretchDIBits(hdc, 0, 0, w, h, 0, 0, w, h, px, &bmi, DIB_RGB_COLORS, SRCCOPY);
}

double plat_time(void) {
  if (headless) return fake_time;
  LARGE_INTEGER now;
  QueryPerformanceCounter(&now);
  return (double)(now.QuadPart - start.QuadPart) / (double)freq.QuadPart;
}

void plat_sleep(double seconds) {
  if (headless) return;
  Sleep((DWORD)(seconds * 1000.0));
}

void plat_set_title(const char *title) {
  if (headless) return;
  wchar_t wt[256];
  wide(title, wt, 256);
  if (hwnd) SetWindowTextW(hwnd, wt);
}

int plat_headless(void) { return headless; }
int plat_frame_limit(void) { return headless ? headless_limit() : 0; }
#endif
