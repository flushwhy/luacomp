#include "lr.h"
#include "lr_plugin.h"
#include <ctype.h>

static Closure next_fn, ipairs_iter_fn;

NATIVE(b_print) {
  for (int32_t i = 0; i < n; i++) {
    LStr *s = lr_tostr(&a[i]);
    if (i) putchar('\t');
    fwrite(s->data, 1, (size_t)s->len, stdout);
  }
  putchar('\n');
  return 0;
}

NATIVE(b_type) {
  if (n < 1) lr_error("bad argument #1 to 'type' (value expected)");
  return ret1(str_v(str_cstr(lr_typename(&a[0]))));
}

NATIVE(b_tostring) { return ret1(str_v(lr_tostr(arg_at(a, n, 0)))); }

static int digit_value(int c) {
  if (isdigit(c)) return c - '0';
  if (isalpha(c)) return tolower(c) - 'a' + 10;
  return 99;
}

NATIVE(b_tonumber) {
  const Value *v = arg_at(a, n, 0);
  if (arg_at(a, n, 1)->tag == T_NIL) {
    Value out;
    if (is_num(v)) return ret1(*v);
    if (v->tag == T_STR && lr_str2num(v->v.s->data, (size_t)v->v.s->len, &out)) return ret1(out);
    return ret1(nil_v());
  }
  int64_t base = lr_checkint(a, n, 1, "tonumber");
  LStr *s = lr_checkstr(a, n, 0, "tonumber");
  const char *p = s->data, *end = p + s->len;
  while (p < end && isspace((unsigned char)*p)) p++;
  int neg = 0;
  if (p < end && *p == '-') { neg = 1; p++; }
  if (p >= end) return ret1(nil_v());
  int64_t acc = 0;
  for (; p < end && !isspace((unsigned char)*p); p++) {
    int d = digit_value((unsigned char)*p);
    if (d >= base) return ret1(nil_v());
    acc = acc * base + d;
  }
  while (p < end && isspace((unsigned char)*p)) p++;
  if (p < end) return ret1(nil_v());
  return ret1(LUA51 ? flt_v((double)(neg ? -acc : acc)) : int_v(neg ? -acc : acc));
}

NATIVE(b_next) {
  Table *t = lr_checktable(a, n, 0, "next");
  Value key = *arg_at(a, n, 1), val;
  if (!table_next(t, &key, &val)) return ret1(nil_v());
  return ret2(key, val);
}

static int32_t b_ipairs_iter(Closure *self, Value *a, int32_t n);

int32_t lr_forin(const Value *f, const Value *s, Value *ctl, Value *k, Value *v) {
  if (f->tag == T_FUNC && s->tag == T_TABLE) {
    LFunc fn = f->v.f->fn;
    if (fn == b_next) {
      Value key = *ctl, val;
      if (!table_next(s->v.t, &key, &val)) return 0;
      *ctl = key; *k = key; *v = val;
      return 1;
    }
    if (fn == b_ipairs_iter && !s->v.t->meta) {
      int64_t i = (ctl->tag == T_INT ? ctl->v.i : (int64_t)ctl->v.d) + 1;
      const Value *e = table_getint(s->v.t, i);
      if (e->tag == T_NIL) return 0;
      *ctl = NUMI(i); *k = *ctl; *v = *e;
      return 1;
    }
  }
  Value args[2] = { *s, *ctl };
  int32_t n = lr_call(f, args, 2);
  *k = n > 0 ? lr_R[0] : nil_v();
  *v = n > 1 ? lr_R[1] : nil_v();
  if (k->tag == T_NIL) return 0;
  *ctl = *k;
  return 1;
}

NATIVE(b_pairs) {
  const Value *t = arg_at(a, n, 0);
  if (t->tag != T_TABLE) lr_error("bad argument #1 to 'pairs' (table expected, got %s)", lr_typename(t));
  Value tv = *t;
  lr_R[0] = fn_v(&next_fn); lr_R[1] = tv; lr_R[2] = nil_v();
  return 3;
}

NATIVE(b_ipairs_iter) {
  int64_t i = lr_checkint(a, n, 1, "ipairs") + 1;
  Value key = LUA51 ? flt_v((double)i) : int_v(i), val;
  const Value *tbl = arg_at(a, n, 0);
  if (LUA51 && tbl->tag == T_TABLE) val = *table_get(tbl->v.t, &key);
  else lr_index(&val, tbl, &key);
  if (val.tag == T_NIL) return ret1(nil_v());
  return ret2(key, val);
}

NATIVE(b_ipairs) {
  Value tv = *arg_at(a, n, 0);
  if (tv.tag != T_TABLE) lr_error("bad argument #1 to 'ipairs' (table expected, got %s)", lr_typename(&tv));
  lr_R[0] = fn_v(&ipairs_iter_fn); lr_R[1] = tv; lr_R[2] = LUA51 ? flt_v(0) : int_v(0);
  return 3;
}

int32_t lr_ipairs_fast(const Value *f, const Value *s, const Value *c) {
  if (f->tag != T_FUNC || s->tag != T_TABLE || s->v.t->meta) return 0;
  if (f->v.f->fn != b_ipairs_iter) return 0;
  if (c->tag == T_INT) return c->v.i == 0;
  if (c->tag == T_FLT) return c->v.d == 0.0;
  return 0;
}

NATIVE(b_select) {
  const Value *first = arg_at(a, n, 0);
  if (first->tag == T_STR && first->v.s->data[0] == '#') return ret1(LUA51 ? flt_v(n - 1) : int_v(n - 1));
  int64_t i = lr_checkint(a, n, 0, "select");
  if (i < 0) i = n + i; else if (i > n) i = n;
  if (i < 1) lr_error("bad argument #1 to 'select' (index out of range)");
  int32_t count = n - (int32_t)i;
  lr_R_reserve(count);
  memmove(lr_R, a + i, (size_t)count * sizeof(Value));
  return count;
}

NATIVE(b_rawget) {
  Table *t = lr_checktable(a, n, 0, "rawget");
  return ret1(*table_get(t, arg_at(a, n, 1)));
}

NATIVE(b_rawset) {
  Table *t = lr_checktable(a, n, 0, "rawset");
  table_set(t, arg_at(a, n, 1), arg_at(a, n, 2));
  return ret1(a[0]);
}

NATIVE(b_rawequal) {
  const Value *x = arg_at(a, n, 0), *y = arg_at(a, n, 1);
  Value r;
  lr_eq(&r, x, y);
  return ret1(r);
}

NATIVE(b_rawlen) {
  const Value *v = arg_at(a, n, 0);
  if (v->tag == T_STR) return ret1(int_v(v->v.s->len));
  return ret1(int_v(table_len(lr_checktable(a, n, 0, "rawlen"))));
}

NATIVE(b_setmetatable) {
  Table *t = lr_checktable(a, n, 0, "setmetatable");
  const Value *m = arg_at(a, n, 1);
  if (m->tag != T_NIL && m->tag != T_TABLE) lr_error("bad argument #2 to 'setmetatable' (nil or table expected)");
  t->meta = m->tag == T_TABLE ? m->v.t : NULL;
  return ret1(a[0]);
}

NATIVE(b_getmetatable) {
  const Value *v = arg_at(a, n, 0);
  if (v->tag == T_STR && lr_strlib) return ret1(nil_v());
  if (v->tag != T_TABLE || !v->v.t->meta) return ret1(nil_v());
  Value m = tab_v(v->v.t->meta);
  const Value *guard = table_getstr(v->v.t->meta, lr_mm[MM_METATABLE].v.s);
  return ret1(guard->tag != T_NIL ? *guard : m);
}

static Value with_position(Value v) {
  if (v.tag != T_STR) return v;
  char pos[160];
  lr_where(pos, sizeof pos);
  size_t pl = strlen(pos);
  char *buf = malloc(pl + (size_t)v.v.s->len + 1);
  memcpy(buf, pos, pl);
  memcpy(buf + pl, v.v.s->data, (size_t)v.v.s->len + 1);
  v = str_v(str_new(buf, pl + (size_t)v.v.s->len));
  free(buf);
  return v;
}

NATIVE(b_assert) {
  if (n >= 1 && truthy_v(&a[0])) {
    lr_R_reserve(n);
    memmove(lr_R, a, (size_t)n * sizeof(Value));
    return n;
  }
  lr_throw(with_position(n >= 2 ? a[1] : str_v(str_cstr("assertion failed!"))));
}

NATIVE(b_error) {
  Value v = *arg_at(a, n, 0);
  if (lr_optint(a, n, 1, 1, "error") > 0) v = with_position(v);
  lr_throw(v);
}

NATIVE(b_pcall) {
  if (n < 1) lr_error("bad argument #1 to 'pcall' (value expected)");
  ErrJmp j;
  j.prev = lr_err_top;
  j.depth = lr_depth;
  lr_err_top = &j;
  if (setjmp(j.jb) == 0) {
    int32_t r = lr_calln(&a[0], a + 1, n - 1);
    lr_err_top = j.prev;
    lr_R_reserve(r + 1);
    memmove(lr_R + 1, lr_R, (size_t)r * sizeof(Value));
    lr_R[0] = bool_v(1);
    return r + 1;
  }
  lr_err_top = j.prev;
  return ret2(bool_v(0), lr_errval);
}

NATIVE(b_xpcall) {
  if (n < 2) lr_error("bad argument #2 to 'xpcall' (value expected)");
  ErrJmp j;
  j.prev = lr_err_top;
  j.depth = lr_depth;
  lr_err_top = &j;
  if (setjmp(j.jb) == 0) {
    int32_t r = lr_calln(&a[0], a + 2, n - 2);
    lr_err_top = j.prev;
    lr_R_reserve(r + 1);
    memmove(lr_R + 1, lr_R, (size_t)r * sizeof(Value));
    lr_R[0] = bool_v(1);
    return r + 1;
  }
  lr_err_top = j.prev;
  Value err = lr_errval, handler = a[1];
  int32_t r = lr_calln(&handler, &err, 1);
  Value first = r > 0 ? lr_R[0] : nil_v();
  return ret2(bool_v(0), first);
}

NATIVE(b_unpack) {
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

NATIVE(b_collectgarbage) {
  const Value *opt = arg_at(a, n, 0);
  if (opt->tag == T_STR && strcmp(opt->v.s->data, "count") == 0) return ret1(flt_v((double)gc_bytes() / 1024.0));
  gc_collect();
  return ret1(int_v(0));
}

NATIVE(b_traceback) {
  const Value *m = arg_at(a, n, 0);
  int32_t level = (int32_t)lr_optint(a, n, 1, 0, "traceback");
  LStr *tb = lr_traceback_str(level);
  if (m->tag == T_STR) {
    LStr *msg = m->v.s;
    char *buf = malloc((size_t)msg->len + (size_t)tb->len + 1);
    memcpy(buf, msg->data, (size_t)msg->len);
    memcpy(buf + msg->len, tb->data, (size_t)tb->len);
    LStr *r = str_new(buf, (size_t)msg->len + (size_t)tb->len);
    free(buf);
    return ret1(str_v(r));
  }
  return ret1(str_v(tb));
}

NATIVE(b_unsupported) { lr_error("this function needs a Lua interpreter and is not supported in compiled code"); }

static Table *pkg_loaded, *pkg_preload;

void lr_register_module(const Value *name, const Value *loader) { table_set(pkg_preload, name, loader); }

NATIVE(b_require) {
  LStr *name = lr_checkstr(a, n, 0, "require");
  Value key = str_v(name);
  if (truthy_v(table_get(pkg_loaded, &key))) return ret1(*table_get(pkg_loaded, &key));
  const Value *found = table_get(pkg_preload, &key);
  if (found->tag == T_NIL)
    lr_error("module '%s' not found: modules are bundled at compile time, "
             "so require needs a string literal and a file next to the main script", name->data);
  Value loader = *found;
  int32_t r = lr_calln(&loader, &key, 1);
  Value result = r > 0 ? lr_R[0] : nil_v();
  if (result.tag != T_NIL) table_set(pkg_loaded, &key, &result);
  else if (table_get(pkg_loaded, &key)->tag == T_NIL) { Value yes = bool_v(1); table_set(pkg_loaded, &key, &yes); }
  return ret1(*table_get(pkg_loaded, &key));
}

void open_package(void) {
  Table *pkg = table_new(0, 8);
  pkg_loaded = table_new(0, 16);
  pkg_preload = table_new(0, 16);
  Value v = tab_v(pkg_loaded);
  table_setstr(pkg, str_cstr("loaded"), &v);
  v = tab_v(pkg_preload);
  table_setstr(pkg, str_cstr("preload"), &v);
  v = str_v(str_cstr("./?.lua;./?/init.lua"));
  table_setstr(pkg, str_cstr("path"), &v);
  v = tab_v(pkg);
  table_setstr(lr_G, str_cstr("package"), &v);
  const char *libs[] = { "_G", "string", "table", "math", "os", "io", "bit", "coroutine", "package" };
  for (size_t i = 0; i < sizeof libs / sizeof *libs; i++) {
    LStr *k = str_cstr(libs[i]);
    const Value *lib = table_getstr(lr_G, k);
    if (lib->tag != T_NIL) table_setstr(pkg_loaded, k, lib);
  }
}

void open_base(void) {
  next_fn.fn = b_next;
  ipairs_iter_fn.fn = b_ipairs_iter;
  Table *g = lr_G;
  lib_register(g, "print", b_print);
  lib_register(g, "type", b_type);
  lib_register(g, "tostring", b_tostring);
  lib_register(g, "tonumber", b_tonumber);
  lib_register(g, "next", b_next);
  lib_register(g, "pairs", b_pairs);
  lib_register(g, "ipairs", b_ipairs);
  lib_register(g, "select", b_select);
  lib_register(g, "rawget", b_rawget);
  lib_register(g, "rawset", b_rawset);
  lib_register(g, "rawequal", b_rawequal);
  lib_register(g, "rawlen", b_rawlen);
  lib_register(g, "setmetatable", b_setmetatable);
  lib_register(g, "getmetatable", b_getmetatable);
  lib_register(g, "assert", b_assert);
  lib_register(g, "error", b_error);
  lib_register(g, "pcall", b_pcall);
  lib_register(g, "xpcall", b_xpcall);
  lib_register(g, "collectgarbage", b_collectgarbage);
  lib_register(g, "load", b_unsupported);
  lib_register(g, "loadstring", b_unsupported);
  lib_register(g, "dofile", b_unsupported);
  lib_register(g, "require", b_require);
#if LUA51
  lib_register(g, "unpack", b_unpack);
#endif
  Value self = tab_v(g);
  table_setstr(g, str_cstr("_G"), &self);
  Table *dbg = table_new(0, 2);
  lib_register(dbg, "traceback", b_traceback);
  Value dv = tab_v(dbg);
  table_setstr(g, str_cstr("debug"), &dv);
  Value ver = str_v(str_cstr(LUA51 ? "Lua 5.1" : "Lua 5.4"));
  table_setstr(g, str_cstr("_VERSION"), &ver);
}

extern int32_t lua_main(Closure *self, Value *args, int32_t nargs);

LrPlugin *lr_plugins;

static void lr_plugins_open(void) {
  for (LrPlugin *p = lr_plugins; p; p = p->next) p->open();
}

void lr_plugin_mix(int16_t *out, int frames) {
  for (LrPlugin *p = lr_plugins; p; p = p->next) if (p->audio_mix) p->audio_mix(out, frames);
}

int main(int argc, char **argv) {
  gc_init((char *)__builtin_frame_address(0) + 256);
  lr_init();
  open_base();
  open_string();
  open_table();
  open_math();
  open_os_io();
  open_coroutine();
#ifdef LR_LOVE
  open_love();
#endif
  open_package();
  lr_plugins_open();
  Table *argt = table_new(argc, 0);
  Value *vals = malloc(sizeof(Value) * (size_t)(argc + 1));
  for (int i = 0; i < argc; i++) {
    Value s = str_v(str_cstr(argv[i]));
    table_set(argt, &(Value){ T_INT, { .i = i } }, &s);
    if (i > 0) vals[i - 1] = s;
  }
  Value at = tab_v(argt);
  table_setstr(lr_G, str_cstr("arg"), &at);
  lua_main(NULL, vals, argc > 0 ? argc - 1 : 0);
  free(vals);
#ifdef LR_LOVE
  lr_love_run();
#endif
  fflush(stdout);
  return 0;
}
