#ifndef LR_H
#define LR_H
#include <math.h>
#include <setjmp.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <malloc.h>
#else
#include <alloca.h>
#endif

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

#ifndef LUA51
#define LUA51 0
#endif

#define NORETURN __attribute__((noreturn, noinline, cold))

enum { T_NIL, T_BOOL, T_INT, T_FLT, T_STR, T_TABLE, T_FUNC, T_THREAD };
enum { K_STR, K_TABLE, K_CLOSURE, K_BOX, K_CO };
enum { CO_SUSPENDED, CO_RUNNING, CO_NORMAL, CO_DEAD };

typedef struct LStr LStr;
typedef struct Table Table;
typedef struct Closure Closure;
typedef struct Value Value;

struct LStr { int64_t len; uint64_t hash; char data[]; };

struct Value {
  int64_t tag;
  union { int64_t i; double d; LStr *s; Table *t; Closure *f; void *p; } v;
};

typedef int32_t (*FixedCall)(Closure *self, Value *args);
typedef int32_t (*LFunc)(Closure *self, Value *args, int32_t nargs);
struct Closure {
  LFunc fn;
  int64_t nup;
  FixedCall fixed_call;
  int64_t fixed_arity;
  Value *up[];
};
typedef int32_t (*FastCompare)(Value *left, Value *right);

void lr_register_fast(Closure *closure, FastCompare compare);
FastCompare lr_lookup_fast(Closure *closure);
void lr_register_call(Closure *closure, int32_t arity, FixedCall call);

typedef struct { Value key, val; } Node;
struct Table {
  Value *arr;
  int64_t alen, acap;
  Node *nodes;
  int64_t nsize, ncount;
  uint64_t ver;
  Table *meta;
};

static inline Value nil_v(void) { Value v; v.tag = T_NIL; v.v.i = 0; return v; }
static inline Value bool_v(int b) { Value v; v.tag = T_BOOL; v.v.i = b != 0; return v; }
static inline Value int_v(int64_t i) { Value v; v.tag = T_INT; v.v.i = i; return v; }
static inline Value flt_v(double d) { Value v; v.tag = T_FLT; v.v.d = d; return v; }
static inline Value str_v(LStr *s) { Value v; v.tag = T_STR; v.v.s = s; return v; }
static inline Value tab_v(Table *t) { Value v; v.tag = T_TABLE; v.v.t = t; return v; }
static inline Value fn_v(Closure *f) { Value v; v.tag = T_FUNC; v.v.f = f; return v; }
static inline Value thr_v(void *c) { Value v; v.tag = T_THREAD; v.v.p = c; return v; }

#define NUMI(x) (LUA51 ? flt_v((double)(x)) : int_v((int64_t)(x)))
#define NUMF(x) flt_v((double)(x))
static inline int is_num(const Value *v) { return v->tag == T_INT || v->tag == T_FLT; }
static inline double tofl(const Value *v) { return v->tag == T_INT ? (double)v->v.i : v->v.d; }
static inline int truthy_v(const Value *v) { return v->tag > T_BOOL || (v->tag == T_BOOL && v->v.i); }

/* gc.c */
void gc_init(void *stack_base);
void *gc_alloc(size_t size, int kind);
void gc_collect(void);
void gc_account(int64_t delta);
void gc_root(Value *v);
int64_t gc_bytes(void);
extern int gc_stopped;

/* table.c */
Table *table_new(int narr, int nhash);
Table *lr_table_from_data(const uint8_t *data);
const Value *table_get(Table *t, const Value *key);
const Value *table_getint(Table *t, int64_t k);
const Value *table_getstr(Table *t, LStr *k);
Node *table_findnode(Table *t, const Value *key);
Node *table_findstr(Table *t, LStr *s);
void table_set(Table *t, const Value *key, const Value *val);
void table_seti(Table *t, int64_t k, const Value *val);
void table_setstr(Table *t, LStr *k, const Value *val);
int64_t table_len(Table *t);
int table_next(Table *t, Value *key, Value *val);

/* value.c */
enum { MM_INDEX, MM_NEWINDEX, MM_CALL, MM_UNM, MM_CONCAT, MM_LEN, MM_EQ, MM_LT, MM_LE,
       MM_TOSTRING, MM_METATABLE, MM_ADD, MM_SUB, MM_MUL, MM_DIV, MM_MOD, MM_POW, MM_IDIV,
       MM_GC, MM_COUNT };

typedef struct ErrJmp { jmp_buf jb; struct ErrJmp *prev; int32_t depth; } ErrJmp;

/* Shadow call stack for tracebacks. One 64-frame array per coroutine;
   the active array is swapped on coroutine switches. */
typedef struct { const char *name; const void *site; } ShadowFrame;
#define LR_TRACE_MAX 64

typedef struct Coroutine Coroutine;
struct Coroutine {
  Value fn;
  int status, failed, started;
  Value *xfer;
  int32_t nx, xcap;
  Coroutine *resumer;
  ErrJmp *err_top;
  void *saved_sp, *base, *ctx, *stack;
  jmp_buf regs;
  ShadowFrame frames[LR_TRACE_MAX];
  int32_t depth;
};

extern Coroutine lr_co_main;
extern Coroutine *lr_co_current;
void lr_co_mark(Coroutine *c, void *probe, void (*scan)(void *, void *));
void lr_co_free(Coroutine *c);
void open_coroutine(void);

extern Value *lr_R;
extern int32_t lr_Rcap;
extern Table *lr_G;
extern Table *lr_strlib;
extern Value lr_mm[MM_COUNT];
extern ErrJmp *lr_err_top;
extern Value lr_errval;

void lr_init(void);
void lr_register_file(int32_t id, const char *name);
Closure *lr_closure_new(LFunc fn, int32_t nup);
Value *lr_box_new(void);
void lr_eq(Value *r, const Value *a, const Value *b);
void lr_R_reserve(int32_t n);
LStr *str_new(const char *s, size_t n);
LStr *str_cstr(const char *s);
LStr *lr_tostr(const Value *v);
int lr_str2num(const char *s, size_t n, Value *out);
int lr_fmt_num(char *buf, size_t cap, const Value *v);
const char *lr_typename(const Value *v);
const Value *lr_getmm(const Value *o, int mm);
int lr_equals(const Value *a, const Value *b);
int lr_less(const Value *a, const Value *b);
int32_t lr_calln(const Value *f, Value *args, int32_t n);
int32_t lr_call(const Value *f, Value *args, int32_t n);

typedef struct { int32_t line, pad; const char *d0, *d1; } Site;
extern Site *lr_site;
const char *lr_where(char *buf, size_t cap);

/* Shadow call stack (emitted code calls lr_push_frame on entry and
   lr_pop_frame before ret). lr_depth is restored on longjmp. */
extern ShadowFrame *lr_frames;
extern int32_t lr_depth;
void lr_push_frame(const char *name);
void lr_pop_frame(void);
void lr_traceback(FILE *out);
LStr *lr_traceback_str(int32_t level);
void lr_index(Value *dst, const Value *obj, const Value *key);
void lr_setindex(const Value *obj, const Value *key, const Value *val);
int64_t lr_len_i(const Value *v);
double lr_len_d(const Value *v);
int32_t lr_ipairs_fast(const Value *f, const Value *s, const Value *c);
NORETURN void lr_throw(Value v);
NORETURN void lr_error(const char *fmt, ...);

/* cached global access (GCache is private to value.c) */
typedef struct GCache GCache;
void lr_getglobal_c(Value *dst, const Value *key, GCache *c);
void lr_setglobal_c(const Value *key, const Value *val, GCache *c);
int32_t lr_getglobal_typed(Value *dst, const Value *key, GCache *c, int64_t expected_tag, int64_t *out);

int64_t lr_checkint(Value *a, int32_t n, int i, const char *fn);
int64_t lr_optint(Value *a, int32_t n, int i, int64_t def, const char *fn);
double lr_checknum(Value *a, int32_t n, int i, const char *fn);
LStr *lr_checkstr(Value *a, int32_t n, int i, const char *fn);
Table *lr_checktable(Value *a, int32_t n, int i, const char *fn);

/* natives */
#define NATIVE(name) static int32_t name(Closure *self, Value *a, int32_t n)
static inline const Value *arg_at(Value *a, int32_t n, int i) {
  static const Value nilv = { 0 };
  return i < n ? &a[i] : &nilv;
}
static inline int32_t ret0(void) { return 0; }
static inline int32_t ret1(Value x) { lr_R[0] = x; return 1; }
static inline int32_t ret2(Value x, Value y) { lr_R[0] = x; lr_R[1] = y; return 2; }
void lib_register(Table *t, const char *name, LFunc f);
Closure *lib_function(LFunc f);

void lr_register_module(const Value *name, const Value *loader);
void open_base(void);
void open_love(void);
void lr_love_boot(void);
void lr_love_run(void);
void open_package(void);
void open_string(void);
void open_table(void);
void open_math(void);
void open_os_io(void);

#ifdef LR_PROFILE
void lr_profile_init(const char *path, const char *source_digest);
void lr_profile_event(int64_t id, int32_t outcome);
#else
#define lr_profile_init(path, source_digest) ((void)0)
#define lr_profile_event(id, outcome) ((void)0)
#endif
#endif
