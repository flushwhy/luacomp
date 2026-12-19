#include "lr.h"
#include <ctype.h>
#include <limits.h>
#ifdef _WIN32
#include <malloc.h>
#else
#include <alloca.h>
#endif

Value lr_R0[256];
Value *lr_R = lr_R0;
int32_t lr_Rcap = 256;
Table *lr_G;
Table *lr_strlib;
Value lr_mm[MM_COUNT];
ErrJmp *lr_err_top;
Site *lr_site;
static const char *file_names[1024];
Value lr_errval;
static const Value NILV = { 0 };

#ifdef LR_PROFILE
typedef struct { int64_t id, hits, falls; } ProfileEntry;
static ProfileEntry *profile_rows;
static size_t profile_count, profile_capacity;
static const char *profile_path;
static const char *profile_digest;

static int profile_compare(const void *left, const void *right) {
  int64_t a = ((const ProfileEntry *)left)->id;
  int64_t b = ((const ProfileEntry *)right)->id;
  return a < b ? -1 : a > b ? 1 : 0;
}

void lr_profile_dump(void) {
  if (!profile_path) return;
  FILE *out = fopen(profile_path, "wb");
  if (!out) return;
  qsort(profile_rows, profile_count, sizeof *profile_rows, profile_compare);
  fprintf(out, "luacomp-profile-v1\n%s\n", profile_digest ? profile_digest : "");
  for (size_t i = 0; i < profile_count; i++)
    fprintf(out, "%lld %lld %lld\n", (long long)profile_rows[i].id,
            (long long)profile_rows[i].hits, (long long)profile_rows[i].falls);
  fclose(out);
  free(profile_rows);
  profile_rows = NULL;
  profile_count = profile_capacity = 0;
}

void lr_profile_init(const char *path, const char *source_digest) {
  profile_path = path;
  profile_digest = source_digest;
  atexit(lr_profile_dump);
}

void lr_profile_event(int64_t id, int32_t outcome) {
  for (size_t i = 0; i < profile_count; i++) {
    if (profile_rows[i].id == id) {
      if (outcome == 0) profile_rows[i].hits++;
      else profile_rows[i].falls++;
      return;
    }
  }
  if (profile_count == profile_capacity) {
    size_t capacity = profile_capacity ? profile_capacity * 2 : 64;
    ProfileEntry *rows = realloc(profile_rows, capacity * sizeof *rows);
    if (!rows) return;
    profile_rows = rows;
    profile_capacity = capacity;
  }
  profile_rows[profile_count].id = id;
  profile_rows[profile_count].hits = outcome == 0 ? 1 : 0;
  profile_rows[profile_count].falls = outcome == 0 ? 0 : 1;
  profile_count++;
}
#endif

static const char *mm_names[MM_COUNT] = {
  "__index", "__newindex", "__call", "__unm", "__concat", "__len", "__eq", "__lt", "__le",
  "__tostring", "__metatable", "__add", "__sub", "__mul", "__div", "__mod", "__pow", "__idiv",
  "__gc"
};

void lr_init(void) {
  lr_G = table_new(0, 64);
  lr_frames = lr_co_main.frames;
  lr_co_main.depth = 0;
  lr_depth = 0;
  for (int i = 0; i < MM_COUNT; i++) {
    lr_mm[i] = str_v(str_cstr(mm_names[i]));
    gc_root(&lr_mm[i]);
  }
}

void lr_R_reserve(int32_t n) {
  if (n <= lr_Rcap) return;
  int32_t cap = lr_Rcap;
  while (cap < n) cap *= 2;
  Value *nr = malloc((size_t)cap * sizeof(Value));
  memcpy(nr, lr_R, (size_t)lr_Rcap * sizeof(Value));
  memset(nr + lr_Rcap, 0, (size_t)(cap - lr_Rcap) * sizeof(Value));
  if (lr_R != lr_R0) free(lr_R);
  lr_R = nr;
  lr_Rcap = cap;
}

/* ---------- errors ---------- */

void lr_register_file(int32_t id, const char *name) { if (id >= 0 && id < 1024) file_names[id] = name; }

const char *lr_where(char *buf, size_t cap) {
  buf[0] = 0;
  if (!lr_site) return buf;
  int id = lr_site->line >> 20, line = lr_site->line & 0xFFFFF;
  if (id < 1024 && file_names[id] && line) snprintf(buf, cap, "%s:%d: ", file_names[id], line);
  return buf;
}

ShadowFrame *lr_frames;
int32_t lr_depth;

void lr_push_frame(const char *name) {
  if (lr_depth < LR_TRACE_MAX) {
    lr_frames[lr_depth].name = name;
    lr_frames[lr_depth].site = lr_site;
  }
  lr_depth++;
}

void lr_pop_frame(void) { if (lr_depth > 0) lr_depth--; }

/* Top frame shows the current site (the failing operation); every caller
   frame shows the site captured when it made the call. */
static void trace_pos(const Site *s, char *buf, size_t cap) {
  buf[0] = 0;
  if (!s) return;
  int id = s->line >> 20, line = s->line & 0xFFFFF;
  if (id < 1024 && file_names[id] && line) snprintf(buf, cap, "%s:%d", file_names[id], line);
}

void lr_traceback(FILE *out) {
  if (lr_depth <= 0) return;
  fputs("stack traceback:\n", out);
  for (int32_t i = lr_depth - 1; i >= 0; i--) {
    const Site *s = i == lr_depth - 1 ? lr_site : (const Site *)lr_frames[i].site;
    char pos[96];
    trace_pos(s, pos, sizeof pos);
    fprintf(out, "\t%s: in function '%s'\n", pos[0] ? pos : "[C]", lr_frames[i].name ? lr_frames[i].name : "?");
  }
}

LStr *lr_traceback_str(int32_t level) {
  if (level < 0) level = 0;
  size_t cap = 256, len = 0;
  char *buf = malloc(cap);
  const char *head = "stack traceback:\n";
  size_t hlen = strlen(head);
  memcpy(buf, head, hlen + 1);
  len = hlen;
  for (int32_t i = lr_depth - 1 - level; i >= 0; i--) {
    const Site *s = i == lr_depth - 1 ? lr_site : (const Site *)lr_frames[i].site;
    char pos[96];
    trace_pos(s, pos, sizeof pos);
    char row[192];
    int n = snprintf(row, sizeof row, "\t%s: in function '%s'\n", pos[0] ? pos : "[C]", lr_frames[i].name ? lr_frames[i].name : "?");
    if (n < 0) n = 0;
    if (len + (size_t)n + 1 > cap) { cap = (len + (size_t)n + 1) * 2; buf = realloc(buf, cap); }
    memcpy(buf + len, row, (size_t)n);
    len += (size_t)n;
  }
  LStr *s = str_new(buf, len);
  free(buf);
  return s;
}

static const char *desc_of(int k, char *buf, size_t cap) {
  const char *d = lr_site ? (k ? lr_site->d1 : lr_site->d0) : NULL;
  if (d) snprintf(buf, cap, " (%s)", d); else buf[0] = 0;
  return buf;
}

NORETURN void lr_throw(Value v) {
  lr_errval = v;
  if (lr_err_top) {
    lr_depth = lr_err_top->depth;
    longjmp(lr_err_top->jb, 1);
  }
  fflush(stdout);
  fputs("lua: ", stderr);
  if (v.tag == T_STR || is_num(&v)) {
    LStr *s = lr_tostr(&v);
    fwrite(s->data, 1, (size_t)s->len, stderr);
  } else fprintf(stderr, "(error object is a %s value)", lr_typename(&v));
  fputc('\n', stderr);
  lr_traceback(stderr);
  exit(1);
}

NORETURN void lr_error(const char *fmt, ...) {
  char buf[512], pos[160];
  lr_where(pos, sizeof pos);
  size_t n = strlen(pos);
  memcpy(buf, pos, n);
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(buf + n, sizeof buf - n, fmt, ap);
  va_end(ap);
  lr_throw(str_v(str_cstr(buf)));
}

const char *lr_typename(const Value *v) {
  switch (v->tag) {
    case T_NIL: return "nil";
    case T_BOOL: return "boolean";
    case T_INT: case T_FLT: return "number";
    case T_STR: return "string";
    case T_TABLE: return "table";
    case T_THREAD: return "thread";
    default: return "function";
  }
}

/* ---------- strings and numbers ---------- */

static uint64_t fnv(const char *s, size_t n) {
  uint64_t h = 0xcbf29ce484222325ULL;
  for (size_t i = 0; i < n; i++) { h ^= (unsigned char)s[i]; h *= 0x100000001b3ULL; }
  return h;
}

LStr *str_new(const char *s, size_t n) {
  LStr *r = gc_alloc(sizeof(LStr) + n + 1, K_STR);
  r->len = (int64_t)n;
  memcpy(r->data, s, n);
  r->data[n] = 0;
  r->hash = fnv(s, n);
  return r;
}

LStr *str_cstr(const char *s) { return str_new(s, strlen(s)); }

int lr_fmt_num(char *buf, size_t cap, const Value *v) {
  if (v->tag == T_INT) return snprintf(buf, cap, "%lld", (long long)v->v.i);
  double d = v->v.d;
  /* NaN has no meaningful sign; keep output stable across libm platforms. */
  if (d != d) return snprintf(buf, cap, "nan");
  if (isinf(d)) return snprintf(buf, cap, "%s", d < 0 ? "-inf" : "inf");
  int n = snprintf(buf, cap, "%.14g", d);
#if !LUA51
  if (buf[strspn(buf, "-0123456789")] == '\0') { buf[n++] = '.'; buf[n++] = '0'; buf[n] = 0; }
#endif
  return n;
}

LStr *lr_tostr(const Value *v) {
  char buf[64];
  switch (v->tag) {
    case T_STR: return v->v.s;
    case T_NIL: return str_cstr("nil");
    case T_BOOL: return str_cstr(v->v.i ? "true" : "false");
    case T_INT: case T_FLT: return str_new(buf, (size_t)lr_fmt_num(buf, sizeof buf, v));
  }
  const Value *mm = lr_getmm(v, MM_TOSTRING);
  if (mm) {
    Value arg = *v;
    if (lr_calln(mm, &arg, 1) > 0 && lr_R[0].tag == T_STR) return lr_R[0].v.s;
    lr_error("'__tostring' must return a string");
  }
  snprintf(buf, sizeof buf, "%s: 0x%llx", lr_typename(v), (unsigned long long)(uintptr_t)v->v.p);
  return str_cstr(buf);
}

int lr_str2num(const char *s, size_t n, Value *out) {
  while (n && isspace((unsigned char)*s)) { s++; n--; }
  while (n && isspace((unsigned char)s[n - 1])) n--;
  if (!n || n > 200) return 0;
  char tmp[208];
  memcpy(tmp, s, n);
  tmp[n] = 0;
  const char *p = tmp + ((tmp[0] == '-' || tmp[0] == '+') ? 1 : 0);
  if (!(isdigit((unsigned char)*p) || (*p == '.' && isdigit((unsigned char)p[1])))) return 0;
  char *end;
#if !LUA51
  if (p[0] == '0' && (p[1] == 'x' || p[1] == 'X') && !strpbrk(p, ".pP")) {
    unsigned long long u = strtoull(p, &end, 16);
    if (*end) return 0;
    *out = int_v(tmp[0] == '-' ? (int64_t)(0 - u) : (int64_t)u);
    return 1;
  }
  if (!strpbrk(p, ".eExXpP")) {
    long long v = strtoll(tmp, &end, 10);
    if (!*end && !(v == LLONG_MAX || v == LLONG_MIN)) { *out = int_v(v); return 1; }
  }
#endif
  double d = strtod(tmp, &end);
  if (*end) return 0;
  *out = flt_v(d);
  return 1;
}

static int tonum(const Value *v, Value *out) {
  if (is_num(v)) { *out = *v; return 1; }
  if (v->tag == T_STR) return lr_str2num(v->v.s->data, (size_t)v->v.s->len, out);
  return 0;
}

/* ---------- metamethods ---------- */

const Value *lr_getmm(const Value *o, int mm) {
  if (o->tag != T_TABLE || !o->v.t->meta) return NULL;
  const Value *v = table_getstr(o->v.t->meta, lr_mm[mm].v.s);
  return v->tag == T_NIL ? NULL : v;
}

static void call2(Value *r, const Value *f, const Value *x, const Value *y) {
  Value args[2] = { *x, *y };
  int32_t n = lr_calln(f, args, 2);
  *r = n > 0 ? lr_R[0] : nil_v();
}

static int binary_mm(Value *r, int mm, const Value *a, const Value *b) {
  const Value *h = lr_getmm(a, mm);
  if (!h) h = lr_getmm(b, mm);
  if (!h) return 0;
  call2(r, h, a, b);
  return 1;
}

/* ---------- arithmetic ---------- */

enum { OP_ADD, OP_SUB, OP_MUL, OP_DIV, OP_MOD, OP_POW, OP_IDIV };
static const int op_mm[] = { MM_ADD, MM_SUB, MM_MUL, MM_DIV, MM_MOD, MM_POW, MM_IDIV };

static double fmod_lua(double x, double y) {
  double m = fmod(x, y);
  if ((m > 0) ? y < 0 : (m < 0 && y != m)) m += y;
  return m;
}

static void arith_int(int op, Value *r, int64_t x, int64_t y) {
  switch (op) {
    case OP_ADD: *r = int_v((int64_t)((uint64_t)x + (uint64_t)y)); return;
    case OP_SUB: *r = int_v((int64_t)((uint64_t)x - (uint64_t)y)); return;
    case OP_MUL: *r = int_v((int64_t)((uint64_t)x * (uint64_t)y)); return;
    case OP_DIV: *r = flt_v((double)x / (double)y); return;
    case OP_POW: *r = flt_v(pow((double)x, (double)y)); return;
    case OP_IDIV: {
      if (y == 0) lr_error("attempt to divide by zero");
      if (y == -1) { *r = int_v((int64_t)(0 - (uint64_t)x)); return; }
      int64_t q = x / y;
      if ((x % y != 0) && ((x ^ y) < 0)) q--;
      *r = int_v(q);
      return;
    }
    default: {
      if (y == 0) lr_error("attempt to perform 'n%%%%0'");
      if (y == -1) { *r = int_v(0); return; }
      int64_t m = x % y;
      if (m != 0 && (m ^ y) < 0) m += y;
      *r = int_v(m);
    }
  }
}

static void arith_flt(int op, Value *r, double x, double y) {
  switch (op) {
    case OP_ADD: *r = flt_v(x + y); return;
    case OP_SUB: *r = flt_v(x - y); return;
    case OP_MUL: *r = flt_v(x * y); return;
    case OP_DIV: *r = flt_v(x / y); return;
    case OP_POW: *r = flt_v(pow(x, y)); return;
    case OP_IDIV: *r = flt_v(floor(x / y)); return;
    default: *r = flt_v(fmod_lua(x, y));
  }
}

static void arith_num(int op, Value *r, const Value *a, const Value *b) {
#if !LUA51
  if (a->tag == T_INT && b->tag == T_INT) { arith_int(op, r, a->v.i, b->v.i); return; }
#endif
  arith_flt(op, r, tofl(a), tofl(b));
}

NORETURN static void arith_error(const Value *a, const Value *b) {
  Value tmp;
  int k = tonum(a, &tmp) ? 1 : 0;
  char d[96];
  lr_error("attempt to perform arithmetic on a %s value%s", lr_typename(k ? b : a), desc_of(k, d, sizeof d));
}

static __attribute__((noinline)) void arith_slow(int op, Value *r, const Value *a, const Value *b) {
  Value x, y;
  if (tonum(a, &x) && tonum(b, &y)) { arith_num(op, r, &x, &y); return; }
  if (binary_mm(r, op_mm[op], a, b)) return;
  arith_error(a, b);
}

static inline void arith(int op, Value *r, const Value *a, const Value *b) {
  if (is_num(a) && is_num(b)) arith_num(op, r, a, b);
  else arith_slow(op, r, a, b);
}

void lr_add(Value *r, const Value *a, const Value *b) {
#if !LUA51
  if (a->tag == T_INT && b->tag == T_INT) { *r = int_v((int64_t)((uint64_t)a->v.i + (uint64_t)b->v.i)); return; }
#endif
  if (a->tag == T_FLT && b->tag == T_FLT) { *r = flt_v(a->v.d + b->v.d); return; }
  arith(OP_ADD, r, a, b);
}

void lr_sub(Value *r, const Value *a, const Value *b) {
#if !LUA51
  if (a->tag == T_INT && b->tag == T_INT) { *r = int_v((int64_t)((uint64_t)a->v.i - (uint64_t)b->v.i)); return; }
#endif
  if (a->tag == T_FLT && b->tag == T_FLT) { *r = flt_v(a->v.d - b->v.d); return; }
  arith(OP_SUB, r, a, b);
}

void lr_mul(Value *r, const Value *a, const Value *b) {
#if !LUA51
  if (a->tag == T_INT && b->tag == T_INT) { *r = int_v((int64_t)((uint64_t)a->v.i * (uint64_t)b->v.i)); return; }
#endif
  if (a->tag == T_FLT && b->tag == T_FLT) { *r = flt_v(a->v.d * b->v.d); return; }
  arith(OP_MUL, r, a, b);
}

void lr_div(Value *r, const Value *a, const Value *b) { arith(OP_DIV, r, a, b); }
void lr_mod(Value *r, const Value *a, const Value *b) { arith(OP_MOD, r, a, b); }
void lr_pow(Value *r, const Value *a, const Value *b) { arith(OP_POW, r, a, b); }
void lr_idiv(Value *r, const Value *a, const Value *b) { arith(OP_IDIV, r, a, b); }

void lr_neg(Value *r, const Value *a) {
  Value x;
  if (a->tag == T_INT && !LUA51) { *r = int_v((int64_t)(0 - (uint64_t)a->v.i)); return; }
  if (a->tag == T_FLT) { *r = flt_v(-a->v.d); return; }
  if (tonum(a, &x)) { *r = x.tag == T_INT ? flt_v(-(double)x.v.i) : flt_v(-x.v.d); if (x.tag == T_INT && !LUA51) *r = int_v(-x.v.i); return; }
  const Value *h = lr_getmm(a, MM_UNM);
  if (h) { call2(r, h, a, a); return; }
  char d[96];
  lr_error("attempt to perform arithmetic on a %s value%s", lr_typename(a), desc_of(0, d, sizeof d));
}

void lr_not(Value *r, const Value *a) { *r = bool_v(!truthy_v(a)); }

void lr_len(Value *r, const Value *a) {
  if (a->tag == T_STR) { *r = int_v(a->v.s->len); return; }
  const Value *h = lr_getmm(a, MM_LEN);
  if (h) { call2(r, h, a, a); return; }
  if (a->tag == T_TABLE) { *r = int_v(table_len(a->v.t)); return; }
  char d[96];
  lr_error("attempt to get length of a %s value%s", lr_typename(a), desc_of(0, d, sizeof d));
}

static Value len_as_number(const Value *v) {
  Value r;
  lr_len(&r, v);
  if (!is_num(&r)) lr_error("'for' limit must be a number");
  return r;
}

int64_t lr_len_i(const Value *v) {
  if (v->tag == T_TABLE && !v->v.t->meta) return table_len(v->v.t);
  Value r = len_as_number(v);
  return r.tag == T_INT ? r.v.i : (int64_t)r.v.d;
}

double lr_len_d(const Value *v) {
  if (v->tag == T_TABLE && !v->v.t->meta) return (double)table_len(v->v.t);
  Value r = len_as_number(v);
  return tofl(&r);
}

/* ---------- bitwise (5.4) ---------- */

static int64_t to_bits(const Value *v) {
  Value x;
  if (!tonum(v, &x)) lr_error("attempt to perform bitwise operation on a %s value", lr_typename(v));
  if (x.tag == T_INT) return x.v.i;
  if (x.v.d != floor(x.v.d) || fabs(x.v.d) >= 9.3e18) lr_error("number has no integer representation");
  return (int64_t)x.v.d;
}

void lr_band(Value *r, const Value *a, const Value *b) { *r = int_v(to_bits(a) & to_bits(b)); }
void lr_bor(Value *r, const Value *a, const Value *b) { *r = int_v(to_bits(a) | to_bits(b)); }
void lr_bxor(Value *r, const Value *a, const Value *b) { *r = int_v(to_bits(a) ^ to_bits(b)); }
void lr_bnot(Value *r, const Value *a) { *r = int_v(~to_bits(a)); }

static int64_t shift_left(int64_t x, int64_t n) {
  if (n <= -64 || n >= 64) return 0;
  return n >= 0 ? (int64_t)((uint64_t)x << n) : (int64_t)((uint64_t)x >> -n);
}
void lr_shl(Value *r, const Value *a, const Value *b) { *r = int_v(shift_left(to_bits(a), to_bits(b))); }
void lr_shr(Value *r, const Value *a, const Value *b) { *r = int_v(shift_left(to_bits(a), -to_bits(b))); }

/* ---------- concat, equality, comparison ---------- */

static int piece(const Value *v, char *buf, const char **p, int64_t *len) {
  if (v->tag == T_STR) { *p = v->v.s->data; *len = v->v.s->len; return 1; }
  if (is_num(v)) { *len = lr_fmt_num(buf, 64, v); *p = buf; return 1; }
  return 0;
}

void lr_concat(Value *r, const Value *a, const Value *b) {
  char b1[64], b2[64];
  const char *p1, *p2;
  int64_t l1, l2;
  if (!piece(a, b1, &p1, &l1) || !piece(b, b2, &p2, &l2)) {
    if (binary_mm(r, MM_CONCAT, a, b)) return;
    int k = piece(a, b1, &p1, &l1) ? 1 : 0;
    char d[96];
    lr_error("attempt to concatenate a %s value%s", lr_typename(k ? b : a), desc_of(k, d, sizeof d));
  }
  LStr *s = gc_alloc(sizeof(LStr) + (size_t)(l1 + l2) + 1, K_STR);
  s->len = l1 + l2;
  memcpy(s->data, p1, (size_t)l1);
  memcpy(s->data + l1, p2, (size_t)l2);
  s->data[l1 + l2] = 0;
  s->hash = fnv(s->data, (size_t)s->len);
  *r = str_v(s);
}

static int int_flt_eq(int64_t i, double d) {
  return d == floor(d) && d >= -9223372036854775808.0 && d < 9223372036854775808.0 && (int64_t)d == i;
}

static int raw_eq(const Value *a, const Value *b) {
  if (a->tag == b->tag) {
    switch (a->tag) {
      case T_NIL: return 1;
      case T_FLT: return a->v.d == b->v.d;
      case T_STR:
        return a->v.s == b->v.s || (a->v.s->len == b->v.s->len && a->v.s->hash == b->v.s->hash &&
               memcmp(a->v.s->data, b->v.s->data, (size_t)a->v.s->len) == 0);
      default: return a->v.i == b->v.i;
    }
  }
  if (a->tag == T_INT && b->tag == T_FLT) return int_flt_eq(a->v.i, b->v.d);
  if (a->tag == T_FLT && b->tag == T_INT) return int_flt_eq(b->v.i, a->v.d);
  return 0;
}

int lr_equals(const Value *a, const Value *b) {
  if (raw_eq(a, b)) return 1;
  if (a->tag != T_TABLE || b->tag != T_TABLE) return 0;
  Value r;
  if (!binary_mm(&r, MM_EQ, a, b)) return 0;
  return truthy_v(&r);
}

void lr_eq(Value *r, const Value *a, const Value *b) { *r = bool_v(lr_equals(a, b)); }
void lr_ne(Value *r, const Value *a, const Value *b) { *r = bool_v(!lr_equals(a, b)); }

static int lt_if(int64_t i, double f) {
  if (f != f) return 0;
  if (f >= 9223372036854775808.0) return 1;
  if (f <= -9223372036854775808.0) return 0;
  return i < (int64_t)ceil(f);
}
static int le_if(int64_t i, double f) {
  if (f != f) return 0;
  if (f >= 9223372036854775808.0) return 1;
  if (f < -9223372036854775808.0) return 0;
  return i <= (int64_t)floor(f);
}
static int lt_fi(double f, int64_t i) {
  if (f != f) return 0;
  if (f >= 9223372036854775808.0) return 0;
  if (f < -9223372036854775808.0) return 1;
  return (int64_t)floor(f) < i;
}
static int le_fi(double f, int64_t i) {
  if (f != f) return 0;
  if (f >= 9223372036854775808.0) return 0;
  if (f < -9223372036854775808.0) return 1;
  return (int64_t)ceil(f) <= i;
}

static int str_cmp(const LStr *a, const LStr *b) {
  int64_t n = a->len < b->len ? a->len : b->len;
  int c = memcmp(a->data, b->data, (size_t)n);
  if (c) return c;
  return a->len < b->len ? -1 : a->len > b->len;
}

NORETURN static void compare_error(const Value *a, const Value *b) {
  const char *t1 = lr_typename(a), *t2 = lr_typename(b);
  if (strcmp(t1, t2) == 0) lr_error("attempt to compare two %s values", t1);
  lr_error("attempt to compare %s with %s", t1, t2);
}

static int order(const Value *a, const Value *b, int is_le) {
  if (a->tag == T_INT && b->tag == T_INT) return is_le ? a->v.i <= b->v.i : a->v.i < b->v.i;
  if (a->tag == T_FLT && b->tag == T_FLT) return is_le ? a->v.d <= b->v.d : a->v.d < b->v.d;
  if (a->tag == T_INT && b->tag == T_FLT) return is_le ? le_if(a->v.i, b->v.d) : lt_if(a->v.i, b->v.d);
  if (a->tag == T_FLT && b->tag == T_INT) return is_le ? le_fi(a->v.d, b->v.i) : lt_fi(a->v.d, b->v.i);
  if (a->tag == T_STR && b->tag == T_STR) { int c = str_cmp(a->v.s, b->v.s); return is_le ? c <= 0 : c < 0; }
  Value r;
  if (binary_mm(&r, is_le ? MM_LE : MM_LT, a, b)) return truthy_v(&r);
  compare_error(a, b);
}

int lr_less(const Value *a, const Value *b) { return order(a, b, 0); }
void lr_lt(Value *r, const Value *a, const Value *b) { *r = bool_v(order(a, b, 0)); }
void lr_le(Value *r, const Value *a, const Value *b) { *r = bool_v(order(a, b, 1)); }

int32_t lr_truthy(const Value *v) { return truthy_v(v); }
int32_t lr_isnil(const Value *v) { return v->tag == T_NIL; }

/* ---------- indexing ---------- */

static void index_slow(Value *dst, const Value *obj, const Value *key) {
  Value cur = *obj;
  for (int depth = 0; depth < 100; depth++) {
    const Value *h;
    if (cur.tag == T_TABLE) {
      const Value *v = table_get(cur.v.t, key);
      if (v->tag != T_NIL) { *dst = *v; return; }
      h = lr_getmm(&cur, MM_INDEX);
      if (!h) { *dst = nil_v(); return; }
    } else if (cur.tag == T_STR && lr_strlib) {
      *dst = *table_get(lr_strlib, key);
      return;
    } else {
      char d[96];
      lr_error("attempt to index a %s value%s", lr_typename(&cur), depth == 0 ? desc_of(0, d, sizeof d) : "");
    }
    if (h->tag == T_FUNC) { call2(dst, h, &cur, key); return; }
    cur = *h;
  }
  lr_error("'__index' chain too long; possible loop");
}

void lr_index(Value *dst, const Value *obj, const Value *key) {
  if (obj->tag == T_TABLE) {
    Table *t = obj->v.t;
    const Value *v = NULL;
    if (key->tag == T_STR) {
      Node *n = table_findstr(t, key->v.s);
      if (n && n->val.tag != T_NIL) v = &n->val;
    } else {
      const Value *found = table_get(t, key);
      if (found->tag != T_NIL) v = found;
    }
    if (v) { *dst = *v; return; }
    if (!t->meta) { *dst = nil_v(); return; }
  }
  index_slow(dst, obj, key);
}

static void setindex_slow(const Value *obj, const Value *key, const Value *val) {
  Value cur = *obj;
  for (int depth = 0; depth < 100; depth++) {
    if (cur.tag != T_TABLE) {
      char d[96];
      lr_error("attempt to index a %s value%s", lr_typename(&cur), depth == 0 ? desc_of(0, d, sizeof d) : "");
    }
    const Value *h = lr_getmm(&cur, MM_NEWINDEX);
    if (!h || table_get(cur.v.t, key)->tag != T_NIL) { table_set(cur.v.t, key, val); return; }
    if (h->tag == T_FUNC) {
      Value args[3] = { cur, *key, *val };
      lr_calln(h, args, 3);
      return;
    }
    cur = *h;
  }
  lr_error("'__newindex' chain too long; possible loop");
}

void lr_setindex(const Value *obj, const Value *key, const Value *val) {
  if (obj->tag == T_TABLE && !obj->v.t->meta) {
    if (key->tag == T_STR) {
      Node *n = table_findstr(obj->v.t, key->v.s);
      if (n) { n->val = *val; return; }
    }
    table_set(obj->v.t, key, val);
    return;
  }
  setindex_slow(obj, key, val);
}

struct GCache { uint64_t ver; Node *node; };

void lr_getglobal_c(Value *dst, const Value *key, GCache *c) {
  Table *g = lr_G;
  if (c->ver == g->ver + 1 && !g->meta) { *dst = c->node->val; return; }
  Node *n = g->meta ? NULL : table_findnode(g, key);
  if (n) { c->ver = g->ver + 1; c->node = n; *dst = n->val; return; }
  lr_index(dst, &(Value){ T_TABLE, { .t = g } }, key);
}

void lr_setglobal_c(const Value *key, const Value *val, GCache *c) {
  Table *g = lr_G;
  if (c->ver == g->ver + 1 && !g->meta) { c->node->val = *val; return; }
  lr_setindex(&(Value){ T_TABLE, { .t = g } }, key, val);
  Node *n = g->meta ? NULL : table_findnode(g, key);
  if (n) { c->ver = g->ver + 1; c->node = n; }
}

/* Typed global read: the guard reads the live node value, so writes through
   rawset, _G, or another alias are visible even without a version change. On a
   hit the raw payload is returned; on any miss the full value is written to
   dst and the caller takes the generic path for coercion, metatables, errors. */
int32_t lr_getglobal_typed(Value *dst, const Value *key, GCache *c, int64_t expected_tag, int64_t *out) {
  Table *g = lr_G;
  if (c->ver == g->ver + 1 && !g->meta && c->node->val.tag == expected_tag) {
    *out = c->node->val.v.i;
    return 1;
  }
  lr_getglobal_c(dst, key, c);
  return 0;
}

void lr_geti(Value *dst, const Value *obj, int64_t i) {
  if (obj->tag == T_TABLE) {
    Table *t = obj->v.t;
    if ((uint64_t)(i - 1) < (uint64_t)t->alen) {
      const Value *v = &t->arr[i - 1];
      if (v->tag != T_NIL || !t->meta) { *dst = *v; return; }
    }
  }
  Value k = int_v(i);
  lr_index(dst, obj, &k);
}

void lr_getd(Value *dst, const Value *obj, double d) {
  int64_t i = (int64_t)d;
  if ((double)i == d) { lr_geti(dst, obj, i); return; }
  Value k = flt_v(d);
  lr_index(dst, obj, &k);
}

void lr_seti(const Value *obj, int64_t i, const Value *val) {
  if (obj->tag == T_TABLE && !obj->v.t->meta && (uint64_t)(i - 1) < (uint64_t)obj->v.t->alen) {
    obj->v.t->arr[i - 1] = *val;
    return;
  }
  Value k = int_v(i);
  lr_setindex(obj, &k, val);
}

void lr_setd(const Value *obj, double d, const Value *val) {
  int64_t i = (int64_t)d;
  if ((double)i == d) { lr_seti(obj, i, val); return; }
  Value k = flt_v(d);
  lr_setindex(obj, &k, val);
}

void lr_getglobal(Value *dst, const Value *key) { lr_index(dst, &(Value){ T_TABLE, { .t = lr_G } }, key); }
void lr_setglobal(const Value *key, const Value *val) { lr_setindex(&(Value){ T_TABLE, { .t = lr_G } }, key, val); }

/* ---------- calls and returns ---------- */

static int32_t call_slow(const Value *f, Value *args, int32_t n, int named) {
  const Value *h = lr_getmm(f, MM_CALL);
  if (!h) {
    char d[96];
    lr_error("attempt to call a %s value%s", lr_typename(f), named ? desc_of(0, d, sizeof d) : "");
  }
  Value *heap = n > 2048 ? malloc(((size_t)n + 1) * sizeof(Value)) : NULL;
  Value *buf = heap ? heap : alloca(((size_t)n + 1) * sizeof(Value));
  buf[0] = *f;
  if (n) memcpy(buf + 1, args, (size_t)n * sizeof(Value));
  int32_t r = lr_calln(h, buf, n + 1);
  free(heap);
  return r;
}

/* Closure layout stays unchanged. Fast comparison entries live in a small
   side table so table.sort can find a specialized comparator with one tight
   pointer lookup and fall back to the ordinary call path on any miss. */
#define FAST_TABLE_SIZE 256
static Closure *fast_keys[FAST_TABLE_SIZE];
static FastCompare fast_values[FAST_TABLE_SIZE];

static size_t fast_slot(Closure *closure) {
  uint64_t bits = (uint64_t)(uintptr_t)closure;
  bits ^= bits >> 33;
  bits *= 0xff51afd7ed558ccdULL;
  bits ^= bits >> 33;
  return (size_t)bits & (FAST_TABLE_SIZE - 1);
}

void lr_register_fast(Closure *closure, FastCompare compare) {
  if (!closure || !compare) return;
  size_t slot = fast_slot(closure);
  for (size_t probe = 0; probe < FAST_TABLE_SIZE; probe++) {
    size_t index = (slot + probe) & (FAST_TABLE_SIZE - 1);
    if (!fast_keys[index] || fast_keys[index] == closure) {
      fast_keys[index] = closure;
      fast_values[index] = compare;
      return;
    }
  }
}

FastCompare lr_lookup_fast(Closure *closure) {
  size_t slot = fast_slot(closure);
  for (size_t probe = 0; probe < FAST_TABLE_SIZE; probe++) {
    size_t index = (slot + probe) & (FAST_TABLE_SIZE - 1);
    if (!fast_keys[index]) return NULL;
    if (fast_keys[index] == closure) return fast_values[index];
  }
  return NULL;
}

/* Constant no-upvalue closures can carry a fixed-arity entry next to their
   generic body. The adapter consumes only the declared arguments; extra
   arguments are ignored exactly as the generic body ignores them. Missing
   arguments stay on the generic path because lr_arg supplies nil padding. */
void lr_register_call(Closure *closure, int32_t arity, FixedCall call) {
  if (!closure || !call || arity < 0) return;
  closure->fixed_call = call;
  closure->fixed_arity = arity;
}

static int32_t call_dispatch(const Value *f, Value *args, int32_t n, int named) {
  if (f->tag == T_FUNC) {
    Closure *closure = f->v.f;
    if (closure->fixed_call && n >= closure->fixed_arity)
      return closure->fixed_call(closure, args);
    return closure->fn(closure, args, n);
  }
  return call_slow(f, args, n, named);
}

int32_t lr_calln(const Value *f, Value *args, int32_t n) {
  Site *saved = lr_site;
  lr_site = NULL;
  int32_t r = call_dispatch(f, args, n, 0);
  lr_site = saved;
  return r;
}

int32_t lr_call(const Value *f, Value *args, int32_t n) {
  return call_dispatch(f, args, n, 1);
}

int32_t lr_call_ext(const Value *f, Value *fixed, int32_t k, const Value *extra, int32_t m) {
  int32_t total = k + m;
  if (total > 200000) lr_error("too many arguments");
  Value *heap = total > 2048 ? malloc(((size_t)total + 1) * sizeof(Value)) : NULL;
  Value *buf = heap ? heap : alloca(((size_t)total + 1) * sizeof(Value));
  if (k) memcpy(buf, fixed, (size_t)k * sizeof(Value));
  if (m) memcpy(buf + k, extra ? extra : lr_R, (size_t)m * sizeof(Value));
  int32_t r = lr_calln(f, buf, total);
  free(heap);
  return r;
}

int32_t lr_ret_array(const Value *arr, int32_t k) {
  lr_R_reserve(k);
  if (k) memmove(lr_R, arr, (size_t)k * sizeof(Value));
  return k;
}

int32_t lr_ret_spread(const Value *arr, int32_t k, const Value *extra, int32_t m) {
  lr_R_reserve(k + m);
  if (!extra) memmove(lr_R + k, lr_R, (size_t)m * sizeof(Value));
  else if (m) memmove(lr_R + k, extra, (size_t)m * sizeof(Value));
  if (k) memcpy(lr_R, arr, (size_t)k * sizeof(Value));
  return k + m;
}

void lr_first(Value *dst, int32_t n) { *dst = n > 0 ? lr_R[0] : nil_v(); }
void lr_result(Value *dst, int32_t n, int32_t i) { *dst = i < n ? lr_R[i] : nil_v(); }
void lr_va_get(Value *dst, const Value *va, int32_t nva, int32_t i) { *dst = i < nva ? va[i] : nil_v(); }
void lr_arg(Value *dst, const Value *args, int32_t nargs, int32_t i) { *dst = i < nargs ? args[i] : nil_v(); }

Value *lr_box_new(void) { return gc_alloc(sizeof(Value), K_BOX); }

Closure *lr_closure_new(LFunc fn, int32_t nup) {
  Closure *c = gc_alloc(sizeof(Closure) + (size_t)nup * sizeof(Value *), K_CLOSURE);
  c->fn = fn;
  c->nup = nup;
  c->fixed_call = NULL;
  c->fixed_arity = 0;
  return c;
}

Closure *lib_function(LFunc f) {
  Closure *c = calloc(1, sizeof(Closure));
  c->fn = f;
  return c;
}

void lib_register(Table *t, const char *name, LFunc f) {
  Value v = fn_v(lib_function(f));
  table_setstr(t, str_cstr(name), &v);
}

/* ---------- table constructors ---------- */

Table *lr_table_new(int32_t narr, int32_t nhash) { return table_new(narr, nhash); }
void lr_table_seti(Table *t, int64_t i, const Value *v) { table_seti(t, i, v); }
void lr_table_rawset(Table *t, const Value *k, const Value *v) { if (v->tag != T_NIL) table_set(t, k, v); }

void lr_table_append_multi(Table *t, int64_t start, int32_t n) {
  for (int32_t i = 0; i < n; i++) table_seti(t, start + i, &lr_R[i]);
}

void lr_table_append_va(Table *t, int64_t start, const Value *va, int32_t n) {
  for (int32_t i = 0; i < n; i++) table_seti(t, start + i, &va[i]);
}

/* ---------- numeric for ---------- */

#define TWO63 9223372036854775808.0

NORETURN static void for_error(const char *what, const Value *v) {
#if LUA51
  lr_error("'for' %s must be a number", what);
#else
  lr_error("bad 'for' %s (number expected, got %s)", what, lr_typename(v));
#endif
}

void lr_for_prep(Value *idx, Value *lim, Value *st) {
  if (!is_num(idx)) for_error("initial", idx);
  if (!is_num(lim)) for_error("limit", lim);
  if (!is_num(st)) for_error("step", st);
  if (idx->tag == T_INT && st->tag == T_INT) {
    if (st->v.i == 0) lr_error("'for' step is zero");
    if (lim->tag != T_FLT) return;
    double f = lim->v.d;
    if (f != f) { idx->tag = T_NIL; return; }
    if (st->v.i > 0) {
      f = floor(f);
      if (f >= TWO63) lim->v.i = INT64_MAX;
      else if (f < -TWO63) { idx->tag = T_NIL; return; }
      else lim->v.i = (int64_t)f;
    } else {
      f = ceil(f);
      if (f < -TWO63) lim->v.i = INT64_MIN;
      else if (f >= TWO63) { idx->tag = T_NIL; return; }
      else lim->v.i = (int64_t)f;
    }
    lim->tag = T_INT;
    return;
  }
  double i = tofl(idx), l = tofl(lim), s = tofl(st);
  if (s == 0) lr_error("'for' step is zero");
  *idx = flt_v(i); *lim = flt_v(l); *st = flt_v(s);
}

int64_t lr_forlimit(const Value *lim, int64_t step, int32_t *skip) {
  if (lim->tag == T_INT) return lim->v.i;
  if (lim->tag != T_FLT) for_error("limit", lim);
  double f = lim->v.d;
  if (f != f) { *skip = 1; return 0; }
  if (step > 0) {
    f = floor(f);
    if (f >= TWO63) return INT64_MAX;
    if (f < -TWO63) { *skip = 1; return 0; }
    return (int64_t)f;
  }
  f = ceil(f);
  if (f < -TWO63) return INT64_MIN;
  if (f >= TWO63) { *skip = 1; return 0; }
  return (int64_t)f;
}

double lr_forlimit_d(const Value *lim) {
  if (!is_num(lim)) for_error("limit", lim);
  return tofl(lim);
}

int64_t lr_idiv_i(int64_t x, int64_t y) { Value r; arith_int(OP_IDIV, &r, x, y); return r.v.i; }
int64_t lr_mod_i(int64_t x, int64_t y) { Value r; arith_int(OP_MOD, &r, x, y); return r.v.i; }
double lr_mod_f(double x, double y) { return fmod_lua(x, y); }

int32_t lr_for_check(const Value *idx, const Value *lim, const Value *st) {
  if (idx->tag == T_INT) return st->v.i > 0 ? idx->v.i <= lim->v.i : idx->v.i >= lim->v.i;
  if (idx->tag == T_FLT) return st->v.d > 0 ? idx->v.d <= lim->v.d : idx->v.d >= lim->v.d;
  return 0;
}

void lr_for_step(Value *idx, const Value *st) {
  if (idx->tag == T_INT) {
    int64_t next;
    if (__builtin_add_overflow(idx->v.i, st->v.i, &next)) idx->tag = T_NIL;
    else idx->v.i = next;
  } else if (idx->tag == T_FLT) idx->v.d += st->v.d;
}

/* ---------- argument checks for natives ---------- */

NORETURN static void arg_error(int i, const char *fn, const char *want, const Value *got) {
  lr_error("bad argument #%d to '%s' (%s expected, got %s)", i + 1, fn, want,
           got->tag == T_NIL ? "no value" : lr_typename(got));
}

double lr_checknum(Value *a, int32_t n, int i, const char *fn) {
  const Value *v = arg_at(a, n, i);
  Value x;
  if (!tonum(v, &x)) arg_error(i, fn, "number", v);
  return tofl(&x);
}

int64_t lr_checkint(Value *a, int32_t n, int i, const char *fn) {
  const Value *v = arg_at(a, n, i);
  Value x;
  if (!tonum(v, &x)) arg_error(i, fn, "number", v);
  if (x.tag == T_INT) return x.v.i;
#if LUA51
  return (int64_t)x.v.d;
#else
  if (x.v.d != floor(x.v.d) || fabs(x.v.d) >= 9.3e18) lr_error("bad argument #%d to '%s' (number has no integer representation)", i + 1, fn);
  return (int64_t)x.v.d;
#endif
}

int64_t lr_optint(Value *a, int32_t n, int i, int64_t def, const char *fn) {
  return arg_at(a, n, i)->tag == T_NIL ? def : lr_checkint(a, n, i, fn);
}

LStr *lr_checkstr(Value *a, int32_t n, int i, const char *fn) {
  const Value *v = arg_at(a, n, i);
  if (v->tag == T_STR) return v->v.s;
  if (is_num(v)) return lr_tostr(v);
  arg_error(i, fn, "string", v);
}

Table *lr_checktable(Value *a, int32_t n, int i, const char *fn) {
  const Value *v = arg_at(a, n, i);
  if (v->tag != T_TABLE) arg_error(i, fn, "table", v);
  return v->v.t;
}
