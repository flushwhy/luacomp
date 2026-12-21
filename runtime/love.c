/* LÖVE-compatible subset: software renderer, input, timing, main loop. */
#include "lr.h"
#include <ctype.h>
#include "love_platform.h"
#define STB_IMAGE_IMPLEMENTATION
#define STBI_NO_HDR
#include "stb_image.h"
#define STB_TRUETYPE_IMPLEMENTATION
#include "stb_truetype.h"
#include "font_data.h"

void open_love_audio(Table *love);
void audio_init(void);
void audio_frame(void);
void audio_shutdown(void);

/* ---------- state ---------- */

static uint32_t *fb;
static int W = 800, H = 600, opened, quit_flag, exit_code;
static char win_title[256] = "Untitled";
static double bg[4] = { 0, 0, 0, 1 }, col[4] = { 1, 1, 1, 1 };
static int cr = 255, cg = 255, cb = 255, ca = 255;
static double line_w = 1, point_size = 1;
static char line_style[16] = "smooth", line_join[16] = "miter";
static int blend_mode, alpha_mode = 1;
static double start_time, last_dt, fps;
static char keys_down[64][24];
static int nkeys, mouse_x, mouse_y, mouse_buttons;

typedef struct { double a, b, c, d, tx, ty; } Mat;
static Mat M = { 1, 0, 0, 1, 0, 0 };
static Mat mstack[64];
static int msp;

static void ensure_fb(void) { if (!fb) fb = calloc((size_t)W * (size_t)H, 4); }
static int to_byte(double v) { v = v < 0 ? 0 : v > 1 ? 1 : v; return (int)(v * 255.0 + 0.5); }

static void set_color(const double *c) {
  for (int i = 0; i < 4; i++) col[i] = c[i];
  cr = to_byte(c[0]); cg = to_byte(c[1]); cb = to_byte(c[2]); ca = to_byte(c[3]);
}

/* ---------- pixels and shapes (device space) ---------- */

enum { BLEND_ALPHA, BLEND_ADD, BLEND_SUBTRACT, BLEND_MULTIPLY, BLEND_SCREEN, BLEND_REPLACE };
static const char *blend_names[] = { "alpha", "add", "subtract", "multiply", "screen", "replace" };

static int clamp255(int v) { return v < 0 ? 0 : v > 255 ? 255 : v; }

static int blend_channel(int dst, int src, int a) {
  int sa = alpha_mode ? a : 255;
  switch (blend_mode) {
    case BLEND_ADD: return clamp255(dst + src * sa / 255);
    case BLEND_SUBTRACT: return clamp255(dst - src * sa / 255);
    case BLEND_MULTIPLY: return clamp255(dst * (255 - sa) / 255 + dst * src * sa / (255 * 255));
    case BLEND_SCREEN: return clamp255(dst + src * (255 - dst) * sa / (255 * 255));
    case BLEND_REPLACE: return a ? src : dst;
    default: return clamp255(dst + (src - dst) * sa / 255);
  }
}

static inline void blend_px(int x, int y, int r, int g, int b, int a) {
  uint32_t *p = &fb[y * W + x];
  uint32_t d = *p;
  int dr = (d >> 16) & 255, dg = (d >> 8) & 255, db = d & 255;
  int da = (d >> 24) & 255;
  int outa = a + da * (255 - a) / 255;
  if (blend_mode == BLEND_ALPHA) {
    /* Store straight RGBA. This matters when a translucent canvas is later
       sampled: premultiplied RGB would be multiplied by alpha a second time. */
    if (outa) {
      double keep = da * (255 - a) / 255.0;
      dr = clamp255((int)((r * a + dr * keep) / outa + 0.5));
      dg = clamp255((int)((g * a + dg * keep) / outa + 0.5));
      db = clamp255((int)((b * a + db * keep) / outa + 0.5));
    } else dr = dg = db = 0;
  } else {
    dr = blend_channel(dr, r, a);
    dg = blend_channel(dg, g, a);
    db = blend_channel(db, b, a);
  }
  *p = (uint32_t)((outa << 24) | (dr << 16) | (dg << 8) | db);
}

static void span(int y, int x0, int x1) {
  if (y < 0 || y >= H) return;
  if (x0 < 0) x0 = 0;
  if (x1 >= W) x1 = W - 1;
  for (int x = x0; x <= x1; x++) blend_px(x, y, cr, cg, cb, ca);
}

static void fill_poly(const double *xy, int n) {
  if (n < 3 || ca == 0) return;
  double ymin = xy[1], ymax = xy[1];
  for (int i = 1; i < n; i++) {
    if (xy[2 * i + 1] < ymin) ymin = xy[2 * i + 1];
    if (xy[2 * i + 1] > ymax) ymax = xy[2 * i + 1];
  }
  int y0 = (int)floor(ymin), y1 = (int)ceil(ymax);
  if (y0 < 0) y0 = 0;
  if (y1 >= H) y1 = H - 1;
  double stack_nodes[64];
  double *nodes = n <= 64 ? stack_nodes : malloc((size_t)n * sizeof(double));
  for (int y = y0; y <= y1; y++) {
    double yc = y + 0.5;
    int k = 0;
    for (int i = 0; i < n; i++) {
      int j = (i + 1) % n;
      double ay = xy[2 * i + 1], by = xy[2 * j + 1];
      if ((ay <= yc && by > yc) || (by <= yc && ay > yc))
        nodes[k++] = xy[2 * i] + (yc - ay) * (xy[2 * j] - xy[2 * i]) / (by - ay);
    }
    for (int i = 1; i < k; i++) {
      double v = nodes[i];
      int j = i - 1;
      while (j >= 0 && nodes[j] > v) { nodes[j + 1] = nodes[j]; j--; }
      nodes[j + 1] = v;
    }
    for (int m = 0; m + 1 < k; m += 2)
      span(y, (int)ceil(nodes[m] - 0.5), (int)ceil(nodes[m + 1] - 0.5) - 1);
  }
  if (nodes != stack_nodes) free(nodes);
}

static void thick_line(double x0, double y0, double x1, double y1, double w, double ext) {
  double dx = x1 - x0, dy = y1 - y0, len = sqrt(dx * dx + dy * dy);
  if (len < 1e-9) return;
  double ux = dx / len, uy = dy / len;
  x0 -= ux * ext; y0 -= uy * ext; x1 += ux * ext; y1 += uy * ext;
  double nx = -uy * w / 2, ny = ux * w / 2;
  double q[8] = { x0 + nx, y0 + ny, x1 + nx, y1 + ny, x1 - nx, y1 - ny, x0 - nx, y0 - ny };
  fill_poly(q, 4);
}

static void circle_fill(double cx, double cy, double r) {
  if (r <= 0 || ca == 0) return;
  int y0 = (int)floor(cy - r), y1 = (int)ceil(cy + r);
  for (int y = y0; y <= y1; y++) {
    double dy = y + 0.5 - cy;
    if (fabs(dy) > r) continue;
    double dx = sqrt(r * r - dy * dy);
    span(y, (int)ceil(cx - dx - 0.5), (int)ceil(cx + dx - 0.5) - 1);
  }
}

static void circle_ring(double cx, double cy, double r, double w) {
  double ro = r + w / 2, ri = r - w / 2;
  if (ri < 0) ri = 0;
  int y0 = (int)floor(cy - ro), y1 = (int)ceil(cy + ro);
  for (int y = y0; y <= y1; y++) {
    double dy = y + 0.5 - cy;
    if (fabs(dy) > ro) continue;
    double dxo = sqrt(ro * ro - dy * dy);
    int xo0 = (int)ceil(cx - dxo - 0.5), xo1 = (int)ceil(cx + dxo - 0.5) - 1;
    if (fabs(dy) < ri) {
      double dxi = sqrt(ri * ri - dy * dy);
      span(y, xo0, (int)ceil(cx - dxi - 0.5) - 1);
      span(y, (int)ceil(cx + dxi - 0.5), xo1);
    } else span(y, xo0, xo1);
  }
}

/* ---------- transforms ---------- */

static void xform(double x, double y, double *ox, double *oy) {
  *ox = M.a * x + M.c * y + M.tx;
  *oy = M.b * x + M.d * y + M.ty;
}

static double mscale(void) { return sqrt(fabs(M.a * M.d - M.b * M.c)); }

static Mat mat_mul(Mat p, Mat q) {
  Mat r;
  r.a = p.a * q.a + p.c * q.b;
  r.b = p.b * q.a + p.d * q.b;
  r.c = p.a * q.c + p.c * q.d;
  r.d = p.b * q.c + p.d * q.d;
  r.tx = p.a * q.tx + p.c * q.ty + p.tx;
  r.ty = p.b * q.tx + p.d * q.ty + p.ty;
  return r;
}

static Mat text_mat(double x, double y, double r, double sx, double sy, double ox, double oy) {
  Mat t = { 1, 0, 0, 1, x, y };
  t = mat_mul(t, (Mat){ cos(r), sin(r), -sin(r), cos(r), 0, 0 });
  t = mat_mul(t, (Mat){ sx, 0, 0, sy, 0, 0 });
  return mat_mul(t, (Mat){ 1, 0, 0, 1, -ox, -oy });
}

/* ---------- argument helpers ---------- */

static double num_at(Value *a, int32_t n, int i, const char *fn) { return lr_checknum(a, n, i, fn); }
static double opt_num(Value *a, int32_t n, int i, double def) {
  const Value *v = arg_at(a, n, i);
  return is_num(v) ? tofl(v) : def;
}
static int is_fill(Value *a, int32_t n, const char *fn) { return strcmp(lr_checkstr(a, n, 0, fn)->data, "fill") == 0; }

static int gather_points(Value *a, int32_t n, int from, double **out) {
  double *p = malloc(sizeof(double) * (size_t)(n + 8));
  int count = 0;
  if (n > from && a[from].tag == T_TABLE) {
    Table *t = a[from].v.t;
    int64_t len = table_len(t);
    p = realloc(p, sizeof(double) * (size_t)(len + 8));
    for (int64_t i = 1; i <= len; i++) p[count++] = tofl(table_getint(t, i));
  } else {
    for (int i = from; i < n; i++) p[count++] = tofl(&a[i]);
  }
  *out = p;
  return count / 2;
}

/* ---------- fonts ---------- */

typedef struct { unsigned char *bmp; int w, h, xoff, yoff; float adv; char ready; } Glyph;
typedef struct Font {
  stbtt_fontinfo info;
  const unsigned char *data;
  float size, scale;
  int ascent, descent, gap;
  Glyph g[256];
  struct Font *variants;
  struct Font *next;
} Font;

static Font *cur_font;

static Font *font_new(const unsigned char *data, float size) {
  Font *f = calloc(1, sizeof *f);
  if (!stbtt_InitFont(&f->info, data, 0)) { free(f); return NULL; }
  f->data = data;
  f->size = size;
  f->scale = stbtt_ScaleForMappingEmToPixels(&f->info, size);
  stbtt_GetFontVMetrics(&f->info, &f->ascent, &f->descent, &f->gap);
  return f;
}

static int utf8_next(const unsigned char **p) {
  const unsigned char *s = *p;
  int c = *s++;
  if (c >= 0xF0) { c = ((c & 7) << 18) | ((s[0] & 63) << 12) | ((s[1] & 63) << 6) | (s[2] & 63); s += 3; }
  else if (c >= 0xE0) { c = ((c & 15) << 12) | ((s[0] & 63) << 6) | (s[1] & 63); s += 2; }
  else if (c >= 0xC0) { c = ((c & 31) << 6) | (s[0] & 63); s += 1; }
  *p = s;
  return c;
}

static Glyph *glyph(Font *f, int cp) {
  static Glyph tmp;
  Glyph *g = cp < 256 ? &f->g[cp] : &tmp;
  if (cp < 256 && g->ready) return g;
  if (cp >= 256 && tmp.bmp) { stbtt_FreeBitmap(tmp.bmp, NULL); tmp.bmp = NULL; }
  int adv, lsb;
  stbtt_GetCodepointHMetrics(&f->info, cp, &adv, &lsb);
  g->adv = adv * f->scale;
  g->bmp = stbtt_GetCodepointBitmap(&f->info, f->scale, f->scale, cp, &g->w, &g->h, &g->xoff, &g->yoff);
  g->ready = 1;
  return g;
}

static double line_height(Font *f) { return (f->ascent - f->descent + f->gap) * f->scale; }

static double text_width(Font *f, const char *s) {
  double best = 0, w = 0;
  const unsigned char *p = (const unsigned char *)s;
  while (*p) {
    int cp = utf8_next(&p);
    if (cp == '\n') { if (w > best) best = w; w = 0; continue; }
    w += glyph(f, cp)->adv;
  }
  return w > best ? w : best;
}

static void draw_text(Font *f, const char *s, Mat T) {
  double pen = 0, base = f->ascent * f->scale;
  const unsigned char *p = (const unsigned char *)s;
  while (*p) {
    int cp = utf8_next(&p);
    if (cp == '\n') { pen = 0; base += line_height(f); continue; }
    Glyph *g = glyph(f, cp);
    if (g->bmp) {
      for (int j = 0; j < g->h; j++) {
        for (int i = 0; i < g->w; i++) {
          int cov = g->bmp[j * g->w + i];
          if (!cov) continue;
          double lx = pen + g->xoff + i, ly = base + g->yoff + j;
          int px = (int)floor(T.a * lx + T.c * ly + T.tx + 0.5);
          int py = (int)floor(T.b * lx + T.d * ly + T.ty + 0.5);
          if (px < 0 || px >= W || py < 0 || py >= H) continue;
          blend_px(px, py, cr, cg, cb, cov * ca / 255);
        }
      }
    }
    pen += g->adv;
  }
}

/* ---------- images ---------- */

typedef struct { unsigned char *rgba; int w, h, packed; } Img;

static void draw_image(Img *im, double qx, double qy, double qw, double qh, Mat T) {
  Mat full = mat_mul(M, T);
  double det = full.a * full.d - full.b * full.c;
  if (fabs(det) < 1e-12) return;
  double xs[4], ys[4], cx[4] = { 0, qw, qw, 0 }, cy[4] = { 0, 0, qh, qh };
  double minx = 1e30, maxx = -1e30, miny = 1e30, maxy = -1e30;
  for (int i = 0; i < 4; i++) {
    xs[i] = full.a * cx[i] + full.c * cy[i] + full.tx;
    ys[i] = full.b * cx[i] + full.d * cy[i] + full.ty;
    if (xs[i] < minx) minx = xs[i];
    if (xs[i] > maxx) maxx = xs[i];
    if (ys[i] < miny) miny = ys[i];
    if (ys[i] > maxy) maxy = ys[i];
  }
  int x0 = (int)floor(minx), x1 = (int)ceil(maxx), y0 = (int)floor(miny), y1 = (int)ceil(maxy);
  if (x0 < 0) x0 = 0;
  if (y0 < 0) y0 = 0;
  if (x1 > W) x1 = W;
  if (y1 > H) y1 = H;
  double ia = full.d / det, ib = -full.b / det, ic = -full.c / det, id = full.a / det;
  for (int y = y0; y < y1; y++) {
    for (int x = x0; x < x1; x++) {
      double dx = x + 0.5 - full.tx, dy = y + 0.5 - full.ty;
      double u = ia * dx + ic * dy, v = ib * dx + id * dy;
      if (u < 0 || v < 0 || u >= qw || v >= qh) continue;
      int sx = (int)(qx + u), sy = (int)(qy + v);
      if (sx < 0 || sy < 0 || sx >= im->w || sy >= im->h) continue;
      int sr, sg, sb, sa;
      if (im->packed) {
        uint32_t p = ((const uint32_t *)im->rgba)[sy * im->w + sx];
        sr = (p >> 16) & 255; sg = (p >> 8) & 255; sb = p & 255; sa = p >> 24;
      } else {
        const unsigned char *s = &im->rgba[(sy * im->w + sx) * 4];
        sr = s[0]; sg = s[1]; sb = s[2]; sa = s[3];
      }
      int a = sa * ca / 255;
      if (a) blend_px(x, y, sr * cr / 255, sg * cg / 255, sb * cb / 255, a);
    }
  }
}

/* ---------- love.graphics ---------- */

NATIVE(g_setColor) {
  double c[4] = { 1, 1, 1, 1 };
  if (n >= 1 && a[0].tag == T_TABLE) {
    for (int i = 0; i < 4; i++) { const Value *v = table_getint(a[0].v.t, i + 1); if (is_num(v)) c[i] = tofl(v); }
  } else {
    for (int i = 0; i < 4 && i < n; i++) c[i] = num_at(a, n, i, "setColor");
  }
  set_color(c);
  return 0;
}

NATIVE(g_getColor) {
  lr_R[0] = flt_v(col[0]); lr_R[1] = flt_v(col[1]); lr_R[2] = flt_v(col[2]); lr_R[3] = flt_v(col[3]);
  return 4;
}

NATIVE(g_setBackgroundColor) {
  double c[4] = { 0, 0, 0, 1 };
  if (n >= 1 && a[0].tag == T_TABLE) {
    for (int i = 0; i < 4; i++) { const Value *v = table_getint(a[0].v.t, i + 1); if (is_num(v)) c[i] = tofl(v); }
  } else for (int i = 0; i < 4 && i < n; i++) c[i] = num_at(a, n, i, "setBackgroundColor");
  for (int i = 0; i < 4; i++) bg[i] = c[i];
  return 0;
}

NATIVE(g_getBackgroundColor) {
  for (int i = 0; i < 4; i++) lr_R[i] = flt_v(bg[i]);
  return 4;
}

NATIVE(g_clear) {
  double c[4] = { bg[0], bg[1], bg[2], 1 };
  if (n >= 1 && a[0].tag == T_TABLE) {
    for (int i = 0; i < 4; i++) { const Value *v = table_getint(a[0].v.t, i + 1); if (is_num(v)) c[i] = tofl(v); }
  } else for (int i = 0; i < 4 && i < n; i++) c[i] = num_at(a, n, i, "clear");
  ensure_fb();
  uint32_t px = (uint32_t)((to_byte(c[3]) << 24) | (to_byte(c[0]) << 16) | (to_byte(c[1]) << 8) | to_byte(c[2]));
  for (int i = 0; i < W * H; i++) fb[i] = px;
  return 0;
}

static void set_name(char *dst, size_t cap, Value *a, int32_t n, const char *fn) {
  const Value *v = arg_at(a, n, 0);
  if (v->tag == T_STR) snprintf(dst, cap, "%s", v->v.s->data);
  else lr_checkstr(a, n, 0, fn);
}

NATIVE(g_setLineWidth) { line_w = num_at(a, n, 0, "setLineWidth"); return 0; }
NATIVE(g_getLineWidth) { return ret1(flt_v(line_w)); }
NATIVE(g_setPointSize) { point_size = num_at(a, n, 0, "setPointSize"); return 0; }
NATIVE(g_getPointSize) { return ret1(flt_v(point_size)); }
NATIVE(g_setLineStyle) { set_name(line_style, sizeof line_style, a, n, "setLineStyle"); return 0; }
NATIVE(g_getLineStyle) { return ret1(str_v(str_cstr(line_style))); }
NATIVE(g_setLineJoin) { set_name(line_join, sizeof line_join, a, n, "setLineJoin"); return 0; }
NATIVE(g_getLineJoin) { return ret1(str_v(str_cstr(line_join))); }

static int blend_from_name(const char *name) {
  for (size_t i = 0; i < sizeof blend_names / sizeof blend_names[0]; i++)
    if (strcmp(name, blend_names[i]) == 0) return (int)i;
  return BLEND_ALPHA;
}

NATIVE(g_setBlendMode) {
  blend_mode = blend_from_name(lr_checkstr(a, n, 0, "setBlendMode")->data);
  const Value *alpha = arg_at(a, n, 1);
  alpha_mode = !(alpha->tag == T_STR && strcmp(alpha->v.s->data, "none") == 0);
  return 0;
}

NATIVE(g_getBlendMode) { return ret1(str_v(str_cstr(blend_names[blend_mode]))); }

static void rect_outline(const double *p, double w) {
  for (int i = 0; i < 4; i++) {
    int j = (i + 1) % 4;
    thick_line(p[2 * i], p[2 * i + 1], p[2 * j], p[2 * j + 1], w, w / 2);
  }
}

static int rounded_points(double x, double y, double w, double h, double rx, double ry, double *out) {
  if (rx > w / 2) rx = w / 2;
  if (ry > h / 2) ry = h / 2;
  double cxs[4] = { x + w - rx, x + w - rx, x + rx, x + rx };
  double cys[4] = { y + ry, y + h - ry, y + h - ry, y + ry };
  double start[4] = { -M_PI / 2, 0, M_PI / 2, M_PI };
  int k = 0;
  for (int c = 0; c < 4; c++) {
    for (int s = 0; s <= 8; s++) {
      double t = start[c] + (M_PI / 2) * s / 8.0;
      xform(cxs[c] + cos(t) * rx, cys[c] + sin(t) * ry, &out[2 * k], &out[2 * k + 1]);
      k++;
    }
  }
  return k;
}

NATIVE(g_rectangle) {
  int fill = is_fill(a, n, "rectangle");
  double x = num_at(a, n, 1, "rectangle"), y = num_at(a, n, 2, "rectangle");
  double w = num_at(a, n, 3, "rectangle"), h = num_at(a, n, 4, "rectangle");
  double rx = opt_num(a, n, 5, 0), ry = opt_num(a, n, 6, rx);
  ensure_fb();
  double s = mscale();
  if (rx > 0 || ry > 0) {
    double pts[80];
    int k = rounded_points(x, y, w, h, rx, ry, pts);
    if (fill) fill_poly(pts, k);
    else for (int i = 0; i < k; i++) { int j = (i + 1) % k; thick_line(pts[2 * i], pts[2 * i + 1], pts[2 * j], pts[2 * j + 1], line_w * s, 0); }
    return 0;
  }
  double p[8];
  xform(x, y, &p[0], &p[1]);
  xform(x + w, y, &p[2], &p[3]);
  xform(x + w, y + h, &p[4], &p[5]);
  xform(x, y + h, &p[6], &p[7]);
  if (fill) fill_poly(p, 4);
  else rect_outline(p, line_w * s);
  return 0;
}

NATIVE(g_circle) {
  int fill = is_fill(a, n, "circle");
  double x = num_at(a, n, 1, "circle"), y = num_at(a, n, 2, "circle"), r = num_at(a, n, 3, "circle");
  double cx, cy, s = mscale();
  ensure_fb();
  xform(x, y, &cx, &cy);
  if (fill) circle_fill(cx, cy, r * s);
  else circle_ring(cx, cy, r * s, line_w * s);
  return 0;
}

NATIVE(g_ellipse) {
  int fill = is_fill(a, n, "ellipse");
  double x = num_at(a, n, 1, "ellipse"), y = num_at(a, n, 2, "ellipse");
  double rx = num_at(a, n, 3, "ellipse"), ry = num_at(a, n, 4, "ellipse");
  double pts[128];
  ensure_fb();
  for (int i = 0; i < 48; i++) {
    double t = 2 * M_PI * i / 48.0;
    xform(x + cos(t) * rx, y + sin(t) * ry, &pts[2 * i], &pts[2 * i + 1]);
  }
  if (fill) fill_poly(pts, 48);
  else for (int i = 0; i < 48; i++) { int j = (i + 1) % 48; thick_line(pts[2 * i], pts[2 * i + 1], pts[2 * j], pts[2 * j + 1], line_w * mscale(), 0); }
  return 0;
}

NATIVE(g_line) {
  double *p;
  int count = gather_points(a, n, 0, &p);
  double s = mscale(), w = line_w * s;
  ensure_fb();
  for (int i = 0; i < count; i++) xform(p[2 * i], p[2 * i + 1], &p[2 * i], &p[2 * i + 1]);
  for (int i = 0; i + 1 < count; i++) thick_line(p[2 * i], p[2 * i + 1], p[2 * i + 2], p[2 * i + 3], w, 0);
  if (w > 2) for (int i = 1; i + 1 < count; i++) circle_fill(p[2 * i], p[2 * i + 1], w / 2);
  free(p);
  return 0;
}

NATIVE(g_polygon) {
  int fill = is_fill(a, n, "polygon");
  double *p;
  int count = gather_points(a, n, 1, &p);
  ensure_fb();
  for (int i = 0; i < count; i++) xform(p[2 * i], p[2 * i + 1], &p[2 * i], &p[2 * i + 1]);
  if (fill) fill_poly(p, count);
  else for (int i = 0; i < count; i++) { int j = (i + 1) % count; thick_line(p[2 * i], p[2 * i + 1], p[2 * j], p[2 * j + 1], line_w * mscale(), 0); }
  free(p);
  return 0;
}

NATIVE(g_points) {
  double *p;
  int count = gather_points(a, n, 0, &p);
  ensure_fb();
  double s = point_size * mscale();
  for (int i = 0; i < count; i++) {
    double x, y;
    xform(p[2 * i], p[2 * i + 1], &x, &y);
    double q[8] = { x - s / 2, y - s / 2, x + s / 2, y - s / 2, x + s / 2, y + s / 2, x - s / 2, y + s / 2 };
    fill_poly(q, 4);
  }
  free(p);
  return 0;
}

NATIVE(g_print) {
  LStr *s = lr_checkstr(a, n, 0, "print");
  double x = opt_num(a, n, 1, 0), y = opt_num(a, n, 2, 0), r = opt_num(a, n, 3, 0);
  double sx = opt_num(a, n, 4, 1), sy = opt_num(a, n, 5, sx);
  double ox = opt_num(a, n, 6, 0), oy = opt_num(a, n, 7, 0);
  ensure_fb();
  draw_text(cur_font, s->data, mat_mul(M, text_mat(x, y, r, sx, sy, ox, oy)));
  return 0;
}

static char *dup_n(const char *s, size_t n) {
  char *r = malloc(n + 1);
  memcpy(r, s, n);
  r[n] = 0;
  return r;
}

static void wrap_lines(Font *f, const char *text, double limit, char ***out, int *count) {
  char **lines = NULL;
  int n = 0, cap = 0;
  const char *p = text;
  char *line = calloc(strlen(text) + 2, 1);
  line[0] = 0;
  while (*p) {
    const char *e = p;
    while (*e && *e != ' ' && *e != '\n') e++;
    char *word = dup_n(p, (size_t)(e - p));
    char *trial = calloc(strlen(line) + strlen(word) + 2, 1);
    sprintf(trial, "%s%s%s", line, line[0] ? " " : "", word);
    int force = (*e == '\n');
    if (text_width(f, trial) > limit && line[0]) {
      if (n == cap) { cap = cap ? cap * 2 : 8; lines = realloc(lines, sizeof(char *) * (size_t)cap); }
      lines[n++] = strdup(line);
      strcpy(line, word);
    } else strcpy(line, trial);
    free(trial);
    free(word);
    if (force) {
      if (n == cap) { cap = cap ? cap * 2 : 8; lines = realloc(lines, sizeof(char *) * (size_t)cap); }
      lines[n++] = strdup(line);
      line[0] = 0;
    }
    p = *e ? e + 1 : e;
  }
  if (line[0] || n == 0) {
    if (n == cap) { cap = cap ? cap * 2 : 8; lines = realloc(lines, sizeof(char *) * (size_t)cap); }
    lines[n++] = strdup(line);
  }
  free(line);
  *out = lines;
  *count = n;
}

NATIVE(g_printf) {
  LStr *s = lr_checkstr(a, n, 0, "printf");
  double x = num_at(a, n, 1, "printf"), y = num_at(a, n, 2, "printf"), limit = num_at(a, n, 3, "printf");
  const char *align = arg_at(a, n, 4)->tag == T_STR ? a[4].v.s->data : "left";
  double r = opt_num(a, n, 5, 0), sx = opt_num(a, n, 6, 1), sy = opt_num(a, n, 7, sx);
  double ox = opt_num(a, n, 8, 0), oy = opt_num(a, n, 9, 0);
  char **lines;
  int count;
  ensure_fb();
  Font *base = cur_font;
  wrap_lines(base, s->data, limit, &lines, &count);
  Mat T = mat_mul(M, text_mat(x, y, r, sx, sy, ox, oy));
  for (int i = 0; i < count; i++) {
    double w = text_width(base, lines[i]), off = 0;
    if (strcmp(align, "center") == 0) off = (limit - w) / 2;
    else if (strcmp(align, "right") == 0) off = limit - w;
    Mat line = mat_mul(T, (Mat){ 1, 0, 0, 1, off, i * line_height(base) });
    draw_text(base, lines[i], line);
    free(lines[i]);
  }
  free(lines);
  return 0;
}

NATIVE(g_push) { if (msp < 64) mstack[msp++] = M; return 0; }
NATIVE(g_pop) { if (msp > 0) M = mstack[--msp]; return 0; }
NATIVE(g_origin) { M = (Mat){ 1, 0, 0, 1, 0, 0 }; return 0; }
NATIVE(g_translate) { M = mat_mul(M, (Mat){ 1, 0, 0, 1, num_at(a, n, 0, "translate"), num_at(a, n, 1, "translate") }); return 0; }
NATIVE(g_scale) {
  double sx = num_at(a, n, 0, "scale");
  M = mat_mul(M, (Mat){ sx, 0, 0, opt_num(a, n, 1, sx), 0, 0 });
  return 0;
}
NATIVE(g_rotate) {
  double r = num_at(a, n, 0, "rotate");
  M = mat_mul(M, (Mat){ cos(r), sin(r), -sin(r), cos(r), 0, 0 });
  return 0;
}

NATIVE(g_getWidth) { return ret1(NUMI(W)); }
NATIVE(g_getHeight) { return ret1(NUMI(H)); }
NATIVE(g_getDimensions) { return ret2(NUMI(W), NUMI(H)); }

NATIVE(g_fontnew) {
  const unsigned char *data = font_default;
  const Value *path = arg_at(a, n, 0);
  if (path->tag == T_STR) {
    FILE *fp = fopen(path->v.s->data, "rb");
    if (!fp) return ret1(nil_v());
    fseek(fp, 0, SEEK_END);
    long len = ftell(fp);
    fseek(fp, 0, SEEK_SET);
    unsigned char *buf = malloc((size_t)len);
    if (fread(buf, 1, (size_t)len, fp) != (size_t)len) { fclose(fp); free(buf); return ret1(nil_v()); }
    fclose(fp);
    data = buf;
  }
  Font *f = font_new(data, (float)opt_num(a, n, 1, 12));
  if (!f) return ret1(nil_v());
  return ret1(int_v((int64_t)(intptr_t)f));
}

static Font *font_arg(Value *a, int32_t n) { return (Font *)(intptr_t)lr_checkint(a, n, 0, "font"); }
NATIVE(g_setfont) { cur_font = font_arg(a, n); return 0; }
NATIVE(g_fontwidth) { return ret1(NUMF(text_width(font_arg(a, n), lr_checkstr(a, n, 1, "getWidth")->data))); }
NATIVE(g_fontheight) { Font *f = font_arg(a, n); return ret1(NUMF(floor(line_height(f) + 0.5))); }
NATIVE(g_fontlineheight) { Font *f = font_arg(a, n); return ret1(NUMF(line_height(f))); }
NATIVE(g_fontascent) { Font *f = font_arg(a, n); return ret1(NUMF(f->ascent * f->scale)); }

NATIVE(g_imgnew) {
  int w, h, comp;
  unsigned char *px = stbi_load(lr_checkstr(a, n, 0, "newImage")->data, &w, &h, &comp, 4);
  if (!px) return ret1(nil_v());
  Img *im = malloc(sizeof *im);
  im->rgba = px; im->w = w; im->h = h; im->packed = 0;
  lr_R[0] = int_v((int64_t)(intptr_t)im); lr_R[1] = int_v(w); lr_R[2] = int_v(h);
  return 3;
}

static void draw_with(Img *im, Value *a, int32_t n) {
  double qx = num_at(a, n, 1, "draw"), qy = num_at(a, n, 2, "draw"), qw = num_at(a, n, 3, "draw"), qh = num_at(a, n, 4, "draw");
  double x = num_at(a, n, 5, "draw"), y = num_at(a, n, 6, "draw"), r = num_at(a, n, 7, "draw");
  double sx = num_at(a, n, 8, "draw"), sy = num_at(a, n, 9, "draw"), ox = num_at(a, n, 10, "draw"), oy = num_at(a, n, 11, "draw");
  ensure_fb();
  Mat T = mat_mul((Mat){ 1, 0, 0, 1, x, y }, (Mat){ cos(r), sin(r), -sin(r), cos(r), 0, 0 });
  T = mat_mul(T, (Mat){ sx, 0, 0, sy, 0, 0 });
  T = mat_mul(T, (Mat){ 1, 0, 0, 1, -ox, -oy });
  draw_image(im, qx, qy, qw, qh, T);
}

NATIVE(g_drawimg) {
  Img *im = (Img *)(intptr_t)lr_checkint(a, n, 0, "draw");
  draw_with(im, a, n);
  return 0;
}

/* ---------- canvases (offscreen RGBA render targets) ---------- */

typedef struct { uint32_t *px; int w, h; } Surf;
static Surf *canvases[256];
static int ncanvases;
static Surf *cur_canvas;
static uint32_t *screen_px;
static int screen_w, screen_h;

static int canvas_handle(Value *a, int32_t n, int i, const char *fn) {
  Table *t = lr_checktable(a, n, i, fn);
  const Value *h = table_getstr(t, str_cstr("_h"));
  if (h->tag != T_INT || h->v.i < 0 || h->v.i >= ncanvases) {
    const Value *released = table_getstr(t, str_cstr("_released"));
    if (truthy_v(released)) lr_error("attempt to use a released canvas");
    lr_error("bad argument #%d to '%s' (canvas expected)", i + 1, fn);
  }
  return (int)h->v.i;
}

static Surf *canvas_arg(Value *a, int32_t n, int i, const char *fn) {
  int h = canvas_handle(a, n, i, fn);
  if (!canvases[h]) lr_error("attempt to use a released canvas");
  return canvases[h];
}

static int canvas_free_handle(int h) {
  Surf *s = (h >= 0 && h < ncanvases) ? canvases[h] : NULL;
  if (!s) return 0;
  if (cur_canvas == s) {
    fb = screen_px;
    W = screen_w;
    H = screen_h;
    cur_canvas = NULL;
  }
  free(s->px);
  free(s);
  canvases[h] = NULL;
  return 1;
}

NATIVE(g_setcanvas) {
  const Value *v = arg_at(a, n, 0);
  if (v->tag == T_NIL) {
    if (cur_canvas) { fb = screen_px; W = screen_w; H = screen_h; cur_canvas = NULL; }
    return 0;
  }
  Surf *s = canvas_arg(a, n, 0, "setCanvas");
  if (cur_canvas == s) return 0;
  if (!cur_canvas) { screen_px = fb; screen_w = W; screen_h = H; }
  fb = s->px; W = s->w; H = s->h; cur_canvas = s;
  return 0;
}

NATIVE(g_drawcanvas) {
  int64_t h = lr_checkint(a, n, 0, "draw");
  if (h < 0 || h >= ncanvases || !canvases[h]) lr_error("bad argument #1 to 'draw' (canvas expected)");
  Surf *s = canvases[h];
  if (s == cur_canvas) lr_error("cannot draw a canvas onto itself");
  Img im = { (unsigned char *)s->px, s->w, s->h, 1 };
  draw_with(&im, a, n);
  return 0;
}

NATIVE(canvas_getPixel) {
  Surf *s = canvas_arg(a, n, 0, "getPixel");
  int64_t x = lr_checkint(a, n, 1, "getPixel"), y = lr_checkint(a, n, 2, "getPixel");
  if (x < 0 || y < 0 || x >= s->w || y >= s->h) lr_error("pixel coordinates out of bounds");
  uint32_t p = s->px[y * s->w + x];
  lr_R[0] = NUMF(((p >> 16) & 255) / 255.0);
  lr_R[1] = NUMF(((p >> 8) & 255) / 255.0);
  lr_R[2] = NUMF((p & 255) / 255.0);
  lr_R[3] = NUMF(((p >> 24) & 255) / 255.0);
  return 4;
}

NATIVE(canvas_getWidth) { return ret1(NUMI(canvas_arg(a, n, 0, "getWidth")->w)); }
NATIVE(canvas_getHeight) { return ret1(NUMI(canvas_arg(a, n, 0, "getHeight")->h)); }
NATIVE(canvas_getDimensions) { Surf *s = canvas_arg(a, n, 0, "getDimensions"); return ret2(NUMI(s->w), NUMI(s->h)); }

NATIVE(canvas_release) {
  const Value *v = arg_at(a, n, 0);
  if (v->tag != T_TABLE) return ret1(bool_v(0));
  Table *t = v->v.t;
  const Value *handle = table_getstr(t, str_cstr("_h"));
  if (handle->tag != T_INT || handle->v.i < 0 || handle->v.i >= ncanvases)
    return ret1(bool_v(0));
  int released = canvas_free_handle((int)handle->v.i);
  if (released) {
    Value nil = nil_v(), yes = bool_v(1);
    table_setstr(t, str_cstr("_h"), &nil);
    table_setstr(t, str_cstr("_released"), &yes);
  }
  return ret1(bool_v(released));
}

NATIVE(canvas_gc) {
  const Value *v = arg_at(a, n, 0);
  if (v->tag != T_TABLE) return 0;
  const Value *handle = table_getstr(v->v.t, str_cstr("_h"));
  if (handle->tag == T_INT && handle->v.i >= 0 && handle->v.i < ncanvases)
    canvas_free_handle((int)handle->v.i);
  return 0;
}

static Table *canvas_new(int w, int h) {
  if (w <= 0 || h <= 0 || (size_t)w > SIZE_MAX / (size_t)h / sizeof(uint32_t))
    lr_error("bad canvas dimensions");
  int handle = 0;
  while (handle < ncanvases && canvases[handle]) handle++;
  if (handle == 256) lr_error("too many canvases");
  Surf *s = calloc(1, sizeof *s);
  if (!s) lr_error("could not allocate canvas");
  s->w = w; s->h = h;
  s->px = calloc((size_t)w * (size_t)h, sizeof(uint32_t));
  if (!s->px) { free(s); lr_error("could not allocate canvas pixels"); }
  canvases[handle] = s;
  if (handle == ncanvases) ncanvases++;
  Table *t = table_new(0, 8);
  lib_register(t, "getPixel", canvas_getPixel);
  lib_register(t, "getWidth", canvas_getWidth);
  lib_register(t, "getHeight", canvas_getHeight);
  lib_register(t, "getDimensions", canvas_getDimensions);
  Value v = int_v(handle);
  table_setstr(t, str_cstr("_h"), &v);
  Value yes = bool_v(1);
  table_setstr(t, str_cstr("_iscanvas"), &yes);
  Value wv = NUMI(w), hv = NUMI(h);
  table_setstr(t, str_cstr("_w"), &wv);
  table_setstr(t, str_cstr("_hh"), &hv);
  return t;
}

NATIVE(g_canvasnew) {
  int64_t w = lr_checkint(a, n, 0, "newCanvas"), h = lr_checkint(a, n, 1, "newCanvas");
  if (w > INT_MAX || h > INT_MAX) lr_error("bad canvas dimensions");
  return ret1(tab_v(canvas_new((int)w, (int)h)));
}

/* ---------- keyboard, mouse, timer, window, misc ---------- */

NATIVE(k_isDown) {
  for (int32_t i = 0; i < n; i++) {
    if (a[i].tag != T_STR) continue;
    for (int k = 0; k < nkeys; k++) if (strcmp(keys_down[k], a[i].v.s->data) == 0) return ret1(bool_v(1));
  }
  return ret1(bool_v(0));
}

NATIVE(noop) { return 0; }
NATIVE(m_getPosition) { return ret2(NUMI(mouse_x), NUMI(mouse_y)); }
NATIVE(m_getX) { return ret1(NUMI(mouse_x)); }
NATIVE(m_getY) { return ret1(NUMI(mouse_y)); }
NATIVE(m_isDown) {
  for (int32_t i = 0; i < n; i++) if (is_num(&a[i]) && (mouse_buttons & (1 << ((int)tofl(&a[i]) - 1)))) return ret1(bool_v(1));
  return ret1(bool_v(0));
}

NATIVE(t_getTime) { return ret1(flt_v(plat_time() - start_time)); }
NATIVE(t_getDelta) { return ret1(flt_v(last_dt)); }
NATIVE(t_getFPS) { return ret1(NUMI((int)(fps + 0.5))); }
NATIVE(t_sleep) { plat_sleep(num_at(a, n, 0, "sleep")); return 0; }

NATIVE(w_setTitle) {
  snprintf(win_title, sizeof win_title, "%s", lr_checkstr(a, n, 0, "setTitle")->data);
  if (opened) plat_set_title(win_title);
  return 0;
}
NATIVE(w_getTitle) { return ret1(str_v(str_cstr(win_title))); }

NATIVE(w_setMode) {
  int w = (int)num_at(a, n, 0, "setMode"), h = (int)num_at(a, n, 1, "setMode");
  if (w > 0 && h > 0 && (w != W || h != H)) {
    W = w; H = h;
    free(fb);
    fb = NULL;
    ensure_fb();
    if (opened) plat_resize(W, H);
  }
  return ret1(bool_v(1));
}

NATIVE(w_getMode) { lr_R[0] = NUMI(W); lr_R[1] = NUMI(H); lr_R[2] = tab_v(table_new(0, 0)); return 3; }
NATIVE(one) { return ret1(flt_v(1)); }
NATIVE(ev_quit) { quit_flag = 1; return 0; }
NATIVE(sys_getOS) {
#ifdef _WIN32
  return ret1(str_v(str_cstr("Windows")));
#else
  return ret1(str_v(str_cstr("Linux")));
#endif
}

NATIVE(fs_read) {
  FILE *fp = fopen(lr_checkstr(a, n, 0, "read")->data, "rb");
  if (!fp) return ret2(nil_v(), str_v(str_cstr("Could not open file")));
  fseek(fp, 0, SEEK_END);
  long len = ftell(fp);
  fseek(fp, 0, SEEK_SET);
  char *buf = malloc((size_t)len + 1);
  size_t got = fread(buf, 1, (size_t)len, fp);
  fclose(fp);
  Value s = str_v(str_new(buf, got));
  free(buf);
  return ret1(s);
}

NATIVE(fs_exists) {
  FILE *fp = fopen(lr_checkstr(a, n, 0, "exists")->data, "rb");
  if (fp) fclose(fp);
  return ret1(bool_v(fp != NULL));
}

/* ---------- registration ---------- */

static Table *sub_table(Table *parent, const char *name) {
  Table *t = table_new(0, 32);
  Value v = tab_v(t);
  table_setstr(parent, str_cstr(name), &v);
  return t;
}

void open_love(void) {
  Table *love = table_new(0, 16);
  Value lv = tab_v(love);
  table_setstr(lr_G, str_cstr("love"), &lv);

  Table *g = sub_table(love, "graphics");
  lib_register(g, "setColor", g_setColor); lib_register(g, "getColor", g_getColor);
  lib_register(g, "setBackgroundColor", g_setBackgroundColor); lib_register(g, "getBackgroundColor", g_getBackgroundColor);
  lib_register(g, "clear", g_clear); lib_register(g, "rectangle", g_rectangle);
  lib_register(g, "circle", g_circle); lib_register(g, "ellipse", g_ellipse);
  lib_register(g, "line", g_line); lib_register(g, "polygon", g_polygon); lib_register(g, "points", g_points);
  lib_register(g, "print", g_print); lib_register(g, "printf", g_printf);
  lib_register(g, "setLineWidth", g_setLineWidth); lib_register(g, "getLineWidth", g_getLineWidth);
  lib_register(g, "setLineStyle", g_setLineStyle); lib_register(g, "getLineStyle", g_getLineStyle);
  lib_register(g, "setLineJoin", g_setLineJoin); lib_register(g, "getLineJoin", g_getLineJoin);
  lib_register(g, "setPointSize", g_setPointSize); lib_register(g, "getPointSize", g_getPointSize);
  lib_register(g, "setBlendMode", g_setBlendMode); lib_register(g, "getBlendMode", g_getBlendMode);
  lib_register(g, "push", g_push); lib_register(g, "pop", g_pop); lib_register(g, "origin", g_origin);
  lib_register(g, "translate", g_translate); lib_register(g, "scale", g_scale); lib_register(g, "rotate", g_rotate);
  lib_register(g, "getWidth", g_getWidth); lib_register(g, "getHeight", g_getHeight);
  lib_register(g, "getDimensions", g_getDimensions);
  lib_register(g, "getDPIScale", one);
  lib_register(g, "setDefaultFilter", noop);
  lib_register(g, "_fontnew", g_fontnew); lib_register(g, "_setfont", g_setfont);
  lib_register(g, "_fontwidth", g_fontwidth); lib_register(g, "_fontheight", g_fontheight);
  lib_register(g, "_fontlineheight", g_fontlineheight); lib_register(g, "_fontascent", g_fontascent);
  lib_register(g, "_imgnew", g_imgnew); lib_register(g, "_drawimg", g_drawimg);
  lib_register(g, "_canvasnew", g_canvasnew); lib_register(g, "_setcanvas", g_setcanvas);
  lib_register(g, "_drawcanvas", g_drawcanvas); lib_register(g, "_canvasrelease", canvas_release);
  lib_register(g, "_canvasgc", canvas_gc);

  Table *k = sub_table(love, "keyboard");
  lib_register(k, "isDown", k_isDown); lib_register(k, "isScancodeDown", k_isDown);
  lib_register(k, "setKeyRepeat", noop);

  Table *m = sub_table(love, "mouse");
  lib_register(m, "getPosition", m_getPosition); lib_register(m, "getX", m_getX); lib_register(m, "getY", m_getY);
  lib_register(m, "isDown", m_isDown); lib_register(m, "setVisible", noop);

  Table *t = sub_table(love, "timer");
  lib_register(t, "getTime", t_getTime); lib_register(t, "getDelta", t_getDelta);
  lib_register(t, "getFPS", t_getFPS); lib_register(t, "sleep", t_sleep);

  Table *w = sub_table(love, "window");
  lib_register(w, "setTitle", w_setTitle); lib_register(w, "getTitle", w_getTitle);
  lib_register(w, "setMode", w_setMode); lib_register(w, "getMode", w_getMode);
  lib_register(w, "getDPIScale", one); lib_register(w, "setFullscreen", noop);
  lib_register(w, "getWidth", g_getWidth); lib_register(w, "getHeight", g_getHeight);
  lib_register(w, "getDimensions", g_getDimensions);

  Table *e = sub_table(love, "event");
  lib_register(e, "quit", ev_quit);
  open_love_audio(love);
  Table *s = sub_table(love, "system");
  lib_register(s, "getOS", sys_getOS);
  Table *fs = sub_table(love, "filesystem");
  lib_register(fs, "read", fs_read); lib_register(fs, "exists", fs_exists);
}

/* ---------- main loop ---------- */

static struct { const char *name; Value v; } interned[32];
static int ninterned;

static const Value *field(Table *t, const char *name) {
  for (int i = 0; i < ninterned; i++) if (interned[i].name == name) return table_getstr(t, interned[i].v.v.s);
  interned[ninterned].name = name;
  interned[ninterned].v = str_v(str_cstr(name));
  gc_root(&interned[ninterned].v);
  return table_getstr(t, interned[ninterned++].v.v.s);
}

static Table *love_table(void) {
  const Value *v = field(lr_G, "love");
  return v->tag == T_TABLE ? v->v.t : NULL;
}

static void run_module(const char *name) {
  const Value *pkg = field(lr_G, "package");
  if (pkg->tag != T_TABLE) return;
  const Value *pre = field(pkg->v.t, "preload");
  if (pre->tag != T_TABLE) return;
  LStr *key = str_cstr(name);
  const Value *loader = table_getstr(pre->v.t, key);
  if (loader->tag != T_FUNC) return;
  Value f = *loader, arg = str_v(key);
  lr_calln(&f, &arg, 1);
}

void lr_love_boot(void) {
  run_module("__love_prelude");
  run_module("conf");
}

static void report_error(void) {
  fflush(stdout);
  if (lr_errval.tag == T_STR || is_num(&lr_errval)) fprintf(stderr, "Error: %s\n", lr_tostr(&lr_errval)->data);
  else fprintf(stderr, "Error: (error object is a %s value)\n", lr_typename(&lr_errval));
  quit_flag = 1;
  exit_code = 1;
}

static int call_protected(Value f, Value *args, int n) {
  ErrJmp j;
  j.prev = lr_err_top;
  lr_err_top = &j;
  if (setjmp(j.jb) == 0) {
    lr_calln(&f, args, n);
    lr_err_top = j.prev;
    return 1;
  }
  lr_err_top = j.prev;
  report_error();
  return 0;
}

static void callback(const char *name, Value *args, int n) {
  Table *love = love_table();
  if (!love) return;
  const Value *f = field(love, name);
  if (f->tag == T_FUNC) call_protected(*f, args, n);
}

static void key_set(const char *key, int down) {
  for (int i = 0; i < nkeys; i++) {
    if (strcmp(keys_down[i], key) != 0) continue;
    if (!down) { memmove(keys_down[i], keys_down[i + 1], (size_t)(nkeys - i - 1) * 24); nkeys--; }
    return;
  }
  if (down && nkeys < 64) snprintf(keys_down[nkeys++], 24, "%s", key);
}

static void dispatch(const LEvent *e) {
  Value args[5];
  switch (e->type) {
    case EV_QUIT: quit_flag = 1; break;
    case EV_KEYDOWN:
      key_set(e->key, 1);
      args[0] = str_v(str_cstr(e->key)); args[1] = args[0]; args[2] = bool_v(e->repeat);
      callback("keypressed", args, 3);
      break;
    case EV_KEYUP:
      key_set(e->key, 0);
      args[0] = str_v(str_cstr(e->key)); args[1] = args[0];
      callback("keyreleased", args, 2);
      break;
    case EV_TEXT:
      args[0] = str_v(str_cstr(e->key));
      callback("textinput", args, 1);
      break;
    case EV_MOUSEDOWN:
    case EV_MOUSEUP:
      mouse_x = e->x; mouse_y = e->y;
      if (e->type == EV_MOUSEDOWN) mouse_buttons |= 1 << (e->button - 1);
      else mouse_buttons &= ~(1 << (e->button - 1));
      args[0] = NUMI(e->x); args[1] = NUMI(e->y); args[2] = NUMI(e->button); args[3] = bool_v(0); args[4] = NUMI(1);
      callback(e->type == EV_MOUSEDOWN ? "mousepressed" : "mousereleased", args, 5);
      break;
    case EV_MOUSEMOVE: {
      int dx = e->x - mouse_x, dy = e->y - mouse_y;
      mouse_x = e->x; mouse_y = e->y;
      args[0] = NUMI(e->x); args[1] = NUMI(e->y); args[2] = NUMI(dx); args[3] = NUMI(dy); args[4] = bool_v(0);
      callback("mousemoved", args, 5);
      break;
    }
    case EV_WHEEL:
      args[0] = NUMI(0); args[1] = NUMI(e->y);
      callback("wheelmoved", args, 2);
      break;
  }
}

static void read_conf(void) {
  Table *love = love_table();
  if (!love) return;
  const Value *conf = field(love, "conf");
  if (conf->tag != T_FUNC) return;
  Table *t = table_new(0, 8), *win = table_new(0, 8);
  Value tv = tab_v(t), wv = tab_v(win);
  Value title = str_v(str_cstr("Untitled")), w = NUMI(800), h = NUMI(600);
  table_setstr(win, str_cstr("title"), &title);
  table_setstr(win, str_cstr("width"), &w);
  table_setstr(win, str_cstr("height"), &h);
  table_setstr(t, str_cstr("window"), &wv);
  if (!call_protected(*conf, &tv, 1)) return;
  const Value *wt = table_getstr(t, str_cstr("window"));
  if (wt->tag != T_TABLE) return;
  const Value *vt = table_getstr(wt->v.t, str_cstr("title")), *vw = table_getstr(wt->v.t, str_cstr("width")),
              *vh = table_getstr(wt->v.t, str_cstr("height"));
  if (vt->tag == T_STR) snprintf(win_title, sizeof win_title, "%s", vt->v.s->data);
  if (is_num(vw) && is_num(vh)) {
    int nw = (int)tofl(vw), nh = (int)tofl(vh);
    if (cur_canvas) { free(screen_px); screen_px = NULL; screen_w = nw; screen_h = nh; }
    else { free(fb); fb = NULL; screen_px = NULL; W = nw; H = nh; screen_w = W; screen_h = H; }
  }
}

void lr_love_run(void) {
  if (!love_table()) return;
  read_conf();
  ensure_fb();
  if (!plat_open(W, H, win_title)) { fprintf(stderr, "Error: could not open window\n"); exit(1); }
  opened = 1;
  audio_init();
  start_time = plat_time();
  cur_font = cur_font ? cur_font : font_new(font_default, 12);
  const Value *argv = field(lr_G, "arg");
  Value arg = *argv;
  callback("load", &arg, 1);
  double last = plat_time(), fps_t = last;
  int frames = 0, limit = plat_frame_limit(), total = 0;
  while (!quit_flag) {
    LEvent e;
    while (plat_poll(&e)) dispatch(&e);
    if (quit_flag) break;
    double now = plat_time();
    double dt = plat_headless() ? 1.0 / 60.0 : now - last;
    if (dt > 0.1) dt = 0.1;
    last = now;
    last_dt = dt;
    Value vdt = flt_v(dt);
    callback("update", &vdt, 1);
    M = (Mat){ 1, 0, 0, 1, 0, 0 };
    msp = 0;
    Value black[3] = { flt_v(bg[0]), flt_v(bg[1]), flt_v(bg[2]) };
    g_clear(NULL, black, 3);
    callback("draw", NULL, 0);
    plat_present(fb, W, H);
    audio_frame();
    total++;
    frames++;
    if (now - fps_t >= 1.0) { fps = frames / (now - fps_t); frames = 0; fps_t = now; }
    if (plat_headless()) { if (total >= limit) quit_flag = 1; }
    else while (plat_time() - now < 1.0 / 60.0 - 0.0015) plat_sleep(0.001);
  }
  callback("quit", NULL, 0);
  audio_shutdown();
  plat_close();
  fflush(stdout);
  if (exit_code) exit(exit_code);
}
