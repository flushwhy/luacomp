#include "lr.h"
#include <ctype.h>
#include <time.h>

#define NUM(x) (LUA51 ? flt_v((double)(x)) : int_v((int64_t)(x)))

static Table *new_lib(const char *name) {
  Table *t = table_new(0, 16);
  Value v = tab_v(t);
  table_setstr(lr_G, str_cstr(name), &v);
  return t;
}

static void set_field(Table *t, const char *name, Value v) { table_setstr(t, str_cstr(name), &v); }

/* ---------- table ---------- */

NATIVE(t_insert) {
  Table *t = lr_checktable(a, n, 0, "insert");
  int64_t len = table_len(t);
  if (n == 2) { table_seti(t, len + 1, &a[1]); return 0; }
  if (n != 3) lr_error("wrong number of arguments to 'insert'");
  int64_t pos = lr_checkint(a, n, 1, "insert");
  if (pos < 1 || pos > len + 1) lr_error("bad argument #2 to 'insert' (position out of bounds)");
  for (int64_t i = len; i >= pos; i--) table_seti(t, i + 1, table_getint(t, i));
  table_seti(t, pos, &a[2]);
  return 0;
}

NATIVE(t_remove) {
  Table *t = lr_checktable(a, n, 0, "remove");
  int64_t len = table_len(t);
  int64_t pos = lr_optint(a, n, 1, len, "remove");
  if (n >= 2 && len + 1 != pos && (pos < 1 || pos > len + 1) && !(len == 0 && pos == 0))
    lr_error("bad argument #2 to 'remove' (position out of bounds)");
  Value removed = *table_getint(t, pos);
  for (int64_t i = pos; i < len; i++) table_seti(t, i, table_getint(t, i + 1));
  if (pos <= len) table_seti(t, len, &(Value){ 0 });
  return ret1(removed);
}

NATIVE(t_concat) {
  Table *t = lr_checktable(a, n, 0, "concat");
  LStr *sep = arg_at(a, n, 1)->tag == T_NIL ? NULL : lr_checkstr(a, n, 1, "concat");
  int64_t i = lr_optint(a, n, 2, 1, "concat");
  int64_t j = arg_at(a, n, 3)->tag == T_NIL ? table_len(t) : lr_checkint(a, n, 3, "concat");
  size_t cap = 64, len = 0;
  char *buf = malloc(cap);
  for (int64_t k = i; k <= j; k++) {
    const Value *v = table_getint(t, k);
    if (v->tag != T_STR && !is_num(v)) {
      free(buf);
      lr_error("invalid value (at index %lld) in table for 'concat'", (long long)k);
    }
    LStr *s = lr_tostr(v);
    size_t need = len + (size_t)s->len + (sep ? (size_t)sep->len : 0) + 1;
    if (need > cap) { cap = need * 2; buf = realloc(buf, cap); }
    memcpy(buf + len, s->data, (size_t)s->len);
    len += (size_t)s->len;
    if (sep && k < j) { memcpy(buf + len, sep->data, (size_t)sep->len); len += (size_t)sep->len; }
  }
  Value r = str_v(str_new(buf, len));
  free(buf);
  return ret1(r);
}

NATIVE(t_pack) {
  Table *t = table_new(n, 1);
  for (int32_t i = 0; i < n; i++) table_seti(t, i + 1, &a[i]);
  Value cnt = NUM(n);
  table_setstr(t, str_cstr("n"), &cnt);
  return ret1(tab_v(t));
}

NATIVE(t_unpack) {
  Table *t = lr_checktable(a, n, 0, "unpack");
  int64_t i = lr_optint(a, n, 1, 1, "unpack");
  int64_t j = arg_at(a, n, 2)->tag == T_NIL ? table_len(t) : lr_checkint(a, n, 2, "unpack");
  if (i > j) return 0;
  if (j - i >= 1000000) lr_error("too many results to unpack");
  int32_t count = (int32_t)(j - i + 1);
  lr_R_reserve(count);
  for (int32_t k = 0; k < count; k++) lr_R[k] = *table_getint(t, i + k);
  return count;
}

NATIVE(t_getn) { return ret1(NUM(table_len(lr_checktable(a, n, 0, "getn")))); }

static int sort_less(const Value *comp, const Value *x, const Value *y) {
  if (comp->tag == T_NIL) return lr_less(x, y);
  if (comp->tag == T_FUNC) {
    FastCompare compare = lr_lookup_fast(comp->v.f);
    if (compare) {
      int32_t fast_result = compare((Value *)x, (Value *)y);
      if (fast_result) return fast_result == 2;
    }
  }
  Value args[2] = { *x, *y };
  int32_t r = lr_calln(comp, args, 2);
  return r > 0 && truthy_v(&lr_R[0]);
}

static void merge_sort(Value *v, Value *tmp, int64_t lo, int64_t hi, const Value *comp) {
  if (hi - lo < 2) return;
  int64_t mid = (lo + hi) / 2;
  merge_sort(v, tmp, lo, mid, comp);
  merge_sort(v, tmp, mid, hi, comp);
  int64_t i = lo, j = mid, k = lo;
  while (i < mid && j < hi) tmp[k++] = sort_less(comp, &v[j], &v[i]) ? v[j++] : v[i++];
  while (i < mid) tmp[k++] = v[i++];
  while (j < hi) tmp[k++] = v[j++];
  memcpy(v + lo, tmp + lo, (size_t)(hi - lo) * sizeof(Value));
}

NATIVE(t_sort) {
  Table *t = lr_checktable(a, n, 0, "sort");
  Value comp = *arg_at(a, n, 1);
  int64_t len = table_len(t);
  if (len < 2) return 0;
  Value *vals = malloc((size_t)len * sizeof(Value) * 2);
  for (int64_t i = 0; i < len; i++) vals[i] = *table_getint(t, i + 1);
  merge_sort(vals, vals + len, 0, len, &comp);
  for (int64_t i = 0; i < len; i++) table_seti(t, i + 1, &vals[i]);
  free(vals);
  return 0;
}

void open_table(void) {
  Table *t = new_lib("table");
  lib_register(t, "insert", t_insert);
  lib_register(t, "remove", t_remove);
  lib_register(t, "concat", t_concat);
  lib_register(t, "sort", t_sort);
  lib_register(t, "unpack", t_unpack);
  lib_register(t, "getn", t_getn);
#if !LUA51
  lib_register(t, "pack", t_pack);
#endif
}

/* ---------- math ---------- */

static Value float_to_num(double d) {
#if LUA51
  return flt_v(d);
#else
  if (d >= -9223372036854775808.0 && d < 9223372036854775808.0) return int_v((int64_t)d);
  return flt_v(d);
#endif
}

#define MATH1(name, expr) \
  NATIVE(m_##name) { double x = lr_checknum(a, n, 0, #name); return ret1(flt_v(expr)); }

MATH1(sqrt, sqrt(x))
MATH1(sin, sin(x))
MATH1(cos, cos(x))
MATH1(tan, tan(x))
MATH1(asin, asin(x))
MATH1(acos, acos(x))
MATH1(exp, exp(x))
MATH1(sinh, sinh(x))
MATH1(cosh, cosh(x))
MATH1(tanh, tanh(x))
MATH1(log10, log10(x))
MATH1(deg, x * (180.0 / 3.14159265358979323846))
MATH1(rad, x * (3.14159265358979323846 / 180.0))

NATIVE(m_floor) {
  const Value *v = arg_at(a, n, 0);
  if (v->tag == T_INT) return ret1(*v);
  return ret1(float_to_num(floor(lr_checknum(a, n, 0, "floor"))));
}

NATIVE(m_ceil) {
  const Value *v = arg_at(a, n, 0);
  if (v->tag == T_INT) return ret1(*v);
  return ret1(float_to_num(ceil(lr_checknum(a, n, 0, "ceil"))));
}

NATIVE(m_abs) {
  const Value *v = arg_at(a, n, 0);
  if (v->tag == T_INT) return ret1(int_v(v->v.i < 0 ? (int64_t)(0 - (uint64_t)v->v.i) : v->v.i));
  return ret1(flt_v(fabs(lr_checknum(a, n, 0, "abs"))));
}

NATIVE(m_atan) {
  double y = lr_checknum(a, n, 0, "atan");
  double x = arg_at(a, n, 1)->tag == T_NIL ? 1.0 : lr_checknum(a, n, 1, "atan");
  return ret1(flt_v(atan2(y, x)));
}

NATIVE(m_log) {
  double x = lr_checknum(a, n, 0, "log");
  if (arg_at(a, n, 1)->tag == T_NIL) return ret1(flt_v(log(x)));
  double b = lr_checknum(a, n, 1, "log");
  return ret1(flt_v(b == 2.0 ? log2(x) : b == 10.0 ? log10(x) : log(x) / log(b)));
}

NATIVE(m_pow) { return ret1(flt_v(pow(lr_checknum(a, n, 0, "pow"), lr_checknum(a, n, 1, "pow")))); }
NATIVE(m_fmod) {
  const Value *x = arg_at(a, n, 0), *y = arg_at(a, n, 1);
  if (x->tag == T_INT && y->tag == T_INT) {
    if (y->v.i == 0) lr_error("bad argument #2 to 'fmod' (zero)");
    return ret1(y->v.i == -1 ? int_v(0) : int_v(x->v.i % y->v.i));
  }
  return ret1(flt_v(fmod(lr_checknum(a, n, 0, "fmod"), lr_checknum(a, n, 1, "fmod"))));
}

NATIVE(m_modf) {
  double x = lr_checknum(a, n, 0, "modf"), ip;
  double fp = isinf(x) ? 0.0 : modf(x, &ip);
  if (isinf(x)) ip = x;
  return ret2(LUA51 ? flt_v(ip) : flt_v(ip), flt_v(fp));
}

static Value pick_extreme(Value *a, int32_t n, int want_max, const char *fn) {
  lr_checknum(a, n, 0, fn);
  Value best = a[0];
  for (int32_t i = 1; i < n; i++) {
    lr_checknum(a, n, i, fn);
    int better = want_max ? lr_less(&best, &a[i]) : lr_less(&a[i], &best);
    if (better) best = a[i];
  }
  return best;
}

NATIVE(m_max) { return ret1(pick_extreme(a, n, 1, "max")); }
NATIVE(m_min) { return ret1(pick_extreme(a, n, 0, "min")); }

NATIVE(m_tointeger) {
  const Value *v = arg_at(a, n, 0);
  if (v->tag == T_INT) return ret1(*v);
  if (v->tag == T_FLT && v->v.d == floor(v->v.d) && fabs(v->v.d) < 9.2e18) return ret1(int_v((int64_t)v->v.d));
  return ret1(nil_v());
}

NATIVE(m_type) {
  const Value *v = arg_at(a, n, 0);
  if (v->tag == T_NIL && n == 0) lr_error("bad argument #1 to 'type' (value expected)");
  if (v->tag == T_INT) return ret1(str_v(str_cstr("integer")));
  if (v->tag == T_FLT) return ret1(str_v(str_cstr("float")));
  return ret1(nil_v());
}

static uint64_t rng_state = 0x2545F4914F6CDD1DULL;
static uint64_t rng_next(void) {
  rng_state ^= rng_state >> 12;
  rng_state ^= rng_state << 25;
  rng_state ^= rng_state >> 27;
  return rng_state * 0x2545F4914F6CDD1DULL;
}

NATIVE(m_random) {
  double r = (double)(rng_next() >> 11) / 9007199254740992.0;
  if (n == 0) return ret1(flt_v(r));
  int64_t lo = 1, hi;
  if (n == 1) hi = lr_checkint(a, n, 0, "random");
  else { lo = lr_checkint(a, n, 0, "random"); hi = lr_checkint(a, n, 1, "random"); }
  if (lo > hi) lr_error("bad argument #%d to 'random' (interval is empty)", n == 1 ? 1 : 2);
  return ret1(NUM(lo + (int64_t)(r * (double)(hi - lo + 1))));
}

NATIVE(m_randomseed) {
  rng_state = (uint64_t)lr_checknum(a, n, 0, "randomseed") * 0x9E3779B97F4A7C15ULL + 1;
  for (int i = 0; i < 8; i++) rng_next();
  return 0;
}

void open_math(void) {
  Table *t = new_lib("math");
  lib_register(t, "sqrt", m_sqrt); lib_register(t, "sin", m_sin); lib_register(t, "cos", m_cos);
  lib_register(t, "tan", m_tan); lib_register(t, "asin", m_asin); lib_register(t, "acos", m_acos);
  lib_register(t, "atan", m_atan); lib_register(t, "exp", m_exp); lib_register(t, "log", m_log);
  lib_register(t, "floor", m_floor); lib_register(t, "ceil", m_ceil); lib_register(t, "abs", m_abs);
  lib_register(t, "max", m_max); lib_register(t, "min", m_min); lib_register(t, "fmod", m_fmod);
  lib_register(t, "modf", m_modf); lib_register(t, "random", m_random);
  lib_register(t, "randomseed", m_randomseed); lib_register(t, "deg", m_deg); lib_register(t, "rad", m_rad);
  set_field(t, "pi", flt_v(3.14159265358979323846));
  set_field(t, "huge", flt_v(HUGE_VAL));
#if LUA51
  lib_register(t, "pow", m_pow); lib_register(t, "atan2", m_atan); lib_register(t, "log10", m_log10);
  lib_register(t, "sinh", m_sinh); lib_register(t, "cosh", m_cosh); lib_register(t, "tanh", m_tanh);
#else
  lib_register(t, "tointeger", m_tointeger); lib_register(t, "type", m_type);
  set_field(t, "maxinteger", int_v(INT64_MAX));
  set_field(t, "mininteger", int_v(INT64_MIN));
#endif
}

/* ---------- os and io ---------- */

NATIVE(os_time) { return ret1(NUM((int64_t)time(NULL))); }
NATIVE(os_clock) { return ret1(flt_v((double)clock() / CLOCKS_PER_SEC)); }
NATIVE(os_difftime) { return ret1(flt_v(lr_checknum(a, n, 0, "difftime") - lr_checknum(a, n, 1, "difftime"))); }

NATIVE(os_getenv) {
  const char *v = getenv(lr_checkstr(a, n, 0, "getenv")->data);
  return ret1(v ? str_v(str_cstr(v)) : nil_v());
}

NATIVE(os_date) {
  const char *fmt = arg_at(a, n, 0)->tag == T_NIL ? "%c" : lr_checkstr(a, n, 0, "date")->data;
  time_t t = arg_at(a, n, 1)->tag == T_NIL ? time(NULL) : (time_t)lr_checkint(a, n, 1, "date");
  if (*fmt == '!') fmt++;
  char buf[256];
  size_t len = strftime(buf, sizeof buf, fmt, localtime(&t));
  return ret1(str_v(str_new(buf, len)));
}

NATIVE(os_exit) {
  fflush(stdout);
  const Value *c = arg_at(a, n, 0);
  exit(c->tag == T_BOOL ? (c->v.i ? 0 : 1) : (c->tag == T_NIL ? 0 : (int)lr_checkint(a, n, 0, "exit")));
}

static Value stdout_table;

static void write_values(Value *a, int32_t n, int from) {
  for (int32_t i = from; i < n; i++) {
    if (!is_num(&a[i]) && a[i].tag != T_STR) lr_error("bad argument #%d to 'write' (string expected, got %s)", i + 1 - from, lr_typename(&a[i]));
    char buf[64];
    if (a[i].tag == T_FLT) {
      int len = lr_fmt_num(buf, sizeof buf, &a[i]);
      if (len > 2 && buf[len - 2] == '.' && buf[len - 1] == '0') len -= 2;
      fwrite(buf, 1, (size_t)len, stdout);
      continue;
    }
    LStr *s = lr_tostr(&a[i]);
    fwrite(s->data, 1, (size_t)s->len, stdout);
  }
}

NATIVE(io_write) { write_values(a, n, 0); return ret1(stdout_table); }
NATIVE(file_write) { write_values(a, n, 1); return ret1(stdout_table); }

NATIVE(io_read) {
  const Value *f = arg_at(a, n, 0);
  const char *fmt = f->tag == T_STR ? f->v.s->data : "l";
  if (*fmt == '*') fmt++;
  if (*fmt == 'n') {
    double d;
    if (scanf("%lf", &d) != 1) return ret1(nil_v());
    return ret1(flt_v(d));
  }
  if (*fmt == 'a') {
    size_t cap = 256, len = 0;
    char *buf = malloc(cap);
    int c;
    while ((c = getchar()) != EOF) { if (len + 1 >= cap) buf = realloc(buf, cap *= 2); buf[len++] = (char)c; }
    Value r = str_v(str_new(buf, len));
    free(buf);
    return ret1(r);
  }
  char line[4096];
  if (!fgets(line, sizeof line, stdin)) return ret1(nil_v());
  size_t len = strlen(line);
  if (*fmt == 'l' && len && line[len - 1] == '\n') len--;
  return ret1(str_v(str_new(line, len)));
}

NATIVE(io_open) { return ret2(nil_v(), str_v(str_cstr("io.open is not supported yet"))); }

#if LUA51
static int32_t bits32(Value *a, int32_t n, int i, const char *fn) {
  return (int32_t)(uint32_t)(int64_t)lr_checknum(a, n, i, fn);
}

#define BITOP(name, expr) \
  NATIVE(bit_##name) { \
    int32_t r = bits32(a, n, 0, #name); \
    for (int32_t i = 1; i < n; i++) { int32_t x = bits32(a, n, i, #name); r = (expr); } \
    return ret1(flt_v((double)r)); \
  }

BITOP(band, r & x)
BITOP(bor, r | x)
BITOP(bxor, r ^ x)
NATIVE(bit_bnot) { return ret1(flt_v((double)(~bits32(a, n, 0, "bnot")))); }
NATIVE(bit_tobit) { return ret1(flt_v((double)bits32(a, n, 0, "tobit"))); }
NATIVE(bit_lshift) { return ret1(flt_v((double)(int32_t)((uint32_t)bits32(a, n, 0, "lshift") << (bits32(a, n, 1, "lshift") & 31)))); }
NATIVE(bit_rshift) { return ret1(flt_v((double)(int32_t)((uint32_t)bits32(a, n, 0, "rshift") >> (bits32(a, n, 1, "rshift") & 31)))); }
NATIVE(bit_arshift) { return ret1(flt_v((double)(bits32(a, n, 0, "arshift") >> (bits32(a, n, 1, "arshift") & 31)))); }

static void open_bit(void) {
  Table *t = new_lib("bit");
  lib_register(t, "band", bit_band); lib_register(t, "bor", bit_bor);
  lib_register(t, "bxor", bit_bxor); lib_register(t, "bnot", bit_bnot);
  lib_register(t, "tobit", bit_tobit); lib_register(t, "lshift", bit_lshift);
  lib_register(t, "rshift", bit_rshift); lib_register(t, "arshift", bit_arshift);
}
#endif

void open_os_io(void) {
  Table *os = new_lib("os");
  lib_register(os, "time", os_time); lib_register(os, "clock", os_clock);
  lib_register(os, "difftime", os_difftime); lib_register(os, "getenv", os_getenv);
  lib_register(os, "date", os_date); lib_register(os, "exit", os_exit);
  Table *io = new_lib("io");
  Table *out = table_new(0, 4);
  stdout_table = tab_v(out);
  gc_root(&stdout_table);
  lib_register(out, "write", file_write);
  lib_register(io, "write", io_write);
  lib_register(io, "read", io_read);
  lib_register(io, "open", io_open);
  set_field(io, "stdout", stdout_table);
  set_field(io, "stderr", stdout_table);
#if LUA51
  open_bit();
#endif
}
