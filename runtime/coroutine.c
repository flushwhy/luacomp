#if defined(__APPLE__) && !defined(_XOPEN_SOURCE)
#define _XOPEN_SOURCE 700
#endif

#include "lr.h"
#ifdef _WIN32
#include <windows.h>
#else
#include <ucontext.h>
#endif

Coroutine lr_co_main;
Coroutine *lr_co_current = &lr_co_main;

#define STACK_SIZE (1 << 20)

static void co_entry(void);

/* ---------- platform: fibers on Windows, ucontext elsewhere ---------- */

#ifdef _WIN32
static VOID CALLBACK fiber_main(PVOID p) { co_entry(); }
static void plat_init_main(void) {
  lr_co_main.ctx = IsThreadAFiber() ? GetCurrentFiber() : ConvertThreadToFiber(NULL);
}
static void plat_start(Coroutine *c) {
  c->ctx = CreateFiberEx(16384, STACK_SIZE, 0, fiber_main, NULL);
  if (!c->ctx) lr_error("cannot create coroutine");
}
static void plat_switch(Coroutine *from, Coroutine *to) { SwitchToFiber(to->ctx); }
static void plat_free(Coroutine *c) { if (c->ctx) DeleteFiber(c->ctx); }
static void plat_entry_base(Coroutine *c) { c->base = ((NT_TIB *)NtCurrentTeb())->StackBase; }
#else
static void plat_init_main(void) { lr_co_main.ctx = calloc(1, sizeof(ucontext_t)); }
static void plat_start(Coroutine *c) {
  ucontext_t *u = calloc(1, sizeof *u);
  c->stack = malloc(STACK_SIZE);
  if (!u || !c->stack) lr_error("not enough memory for coroutine");
  getcontext(u);
  u->uc_stack.ss_sp = c->stack;
  u->uc_stack.ss_size = STACK_SIZE;
  u->uc_link = NULL;
  makecontext(u, co_entry, 0);
  c->ctx = u;
  c->base = (char *)c->stack + STACK_SIZE;
}
static void plat_switch(Coroutine *from, Coroutine *to) { swapcontext(from->ctx, to->ctx); }
static void plat_free(Coroutine *c) { free(c->ctx); free(c->stack); }
static void plat_entry_base(Coroutine *c) { (void)c; }
#endif

static void ensure_main(void) { if (!lr_co_main.ctx) plat_init_main(); }

/* ---------- gc hooks ---------- */

void lr_co_mark(Coroutine *c, void *probe, void (*scan)(void *, void *)) {
  scan(c, c + 1);
  if (c->xfer) scan(c->xfer, c->xfer + c->nx);
  if (!c->started || c->status == CO_DEAD) return;
  char *lo = c == lr_co_current ? (char *)probe : (char *)c->saved_sp;
  if (lo && c->base) scan(lo, c->base);
#ifndef _WIN32
  if (c->ctx) scan(c->ctx, (char *)c->ctx + sizeof(ucontext_t));
#endif
}

void lr_co_free(Coroutine *c) {
  if (c->ctx && c != &lr_co_main) plat_free(c);
  free(c->xfer);
}

/* ---------- switching ---------- */

static void xfer_set(Coroutine *c, const Value *v, int32_t n) {
  if (n > c->xcap) {
    c->xcap = n + 8;
    c->xfer = realloc(c->xfer, (size_t)c->xcap * sizeof(Value));
  }
  if (n) memmove(c->xfer, v, (size_t)n * sizeof(Value));
  c->nx = n;
}

static void co_switch(Coroutine *from, Coroutine *to) {
  volatile char probe = 0;
  from->saved_sp = (void *)&probe;
#ifdef _WIN32
  setjmp(from->regs);
#endif
  from->err_top = lr_err_top;
  from->depth = lr_depth;
  lr_err_top = to->err_top;
  lr_co_current = to;
  lr_frames = to->frames;
  lr_depth = to->depth;
  to->started = 1;
  plat_switch(from, to);
}

static void co_entry(void) {
  Coroutine *volatile co = lr_co_current;
  plat_entry_base(co);
  ErrJmp j;
  j.prev = NULL;
  j.depth = lr_depth;
  lr_err_top = &j;
  if (setjmp(j.jb) == 0) {
    Value f = co->fn;
    int32_t n = co->nx;
    /* Large transfers overflow the 1MB coroutine stack if copied with
       alloca. The copy must outlive the xfer buffer because yields
       overwrite it, so big argument lists go on the heap. A coroutine
       that throws here leaks this one buffer; it is dead immediately. */
    Value *heap = n > 2048 ? malloc(((size_t)n + 1) * sizeof(Value)) : NULL;
    Value *args = heap ? heap : alloca(((size_t)n + 1) * sizeof(Value));
    if (n) memcpy(args, co->xfer, (size_t)n * sizeof(Value));
    int32_t r = lr_calln(&f, args, n);
    free(heap);
    xfer_set(co, lr_R, r);
    co->failed = 0;
  } else {
    xfer_set(co, &lr_errval, 1);
    co->failed = 1;
  }
  co->status = CO_DEAD;
  co_switch(co, co->resumer);
  abort();
}

static int do_resume(Coroutine *co, Value *args, int32_t n) {
  ensure_main();
  Coroutine *me = lr_co_current;
  xfer_set(co, args, n);
  co->resumer = me;
  me->status = CO_NORMAL;
  co->status = CO_RUNNING;
  if (!co->ctx) plat_start(co);
  co_switch(me, co);
  me->status = CO_RUNNING;
  return !co->failed;
}

/* ---------- library ---------- */

static Coroutine *check_co(Value *a, int32_t n, int i, const char *fn) {
  const Value *v = arg_at(a, n, i);
  if (v->tag != T_THREAD) lr_error("bad argument #%d to '%s' (coroutine expected)", i + 1, fn);
  return v->v.p;
}

static Coroutine *new_co(const Value *f) {
  if (f->tag != T_FUNC) lr_error("bad argument #1 to 'create' (function expected)");
  Coroutine *c = gc_alloc(sizeof(Coroutine), K_CO);
  c->fn = *f;
  c->status = CO_SUSPENDED;
  c->depth = 0;
  return c;
}

static int32_t return_values(Coroutine *co, int with_flag, int ok) {
  int off = with_flag ? 1 : 0;
  lr_R_reserve(co->nx + off);
  if (with_flag) lr_R[0] = bool_v(ok);
  memcpy(lr_R + off, co->xfer, (size_t)co->nx * sizeof(Value));
  return co->nx + off;
}

static const char *resume_problem(Coroutine *co) {
  if (co->status == CO_SUSPENDED) return NULL;
  return co->status == CO_DEAD ? "cannot resume dead coroutine" : "cannot resume non-suspended coroutine";
}

NATIVE(co_create) { return ret1(thr_v(new_co(arg_at(a, n, 0)))); }

NATIVE(co_resume) {
  Coroutine *co = check_co(a, n, 0, "resume");
  const char *problem = resume_problem(co);
  if (problem) return ret2(bool_v(0), str_v(str_cstr(problem)));
  int ok = do_resume(co, a + 1, n - 1);
  return return_values(co, 1, ok);
}

NATIVE(co_yield) {
  Coroutine *me = lr_co_current;
  if (me == &lr_co_main) lr_error("attempt to yield from outside a coroutine");
  xfer_set(me, a, n);
  me->status = CO_SUSPENDED;
  co_switch(me, me->resumer);
  return return_values(me, 0, 0);
}

NATIVE(co_wrapped) {
  Coroutine *co = self->up[0]->v.p;
  const char *problem = resume_problem(co);
  if (problem) lr_error("%s", problem);
  if (!do_resume(co, a, n)) lr_throw(co->xfer[0]);
  return return_values(co, 0, 0);
}

NATIVE(co_wrap) {
  Coroutine *co = new_co(arg_at(a, n, 0));
  Closure *c = lr_closure_new(co_wrapped, 1);
  c->up[0] = lr_box_new();
  *c->up[0] = thr_v(co);
  return ret1(fn_v(c));
}

NATIVE(co_status) {
  Coroutine *co = check_co(a, n, 0, "status");
  static const char *names[] = { "suspended", "running", "normal", "dead" };
  return ret1(str_v(str_cstr(names[co->status])));
}

NATIVE(co_running) {
#if LUA51
  if (lr_co_current == &lr_co_main) return ret1(nil_v());
  return ret1(thr_v(lr_co_current));
#else
  return ret2(thr_v(lr_co_current), bool_v(lr_co_current == &lr_co_main));
#endif
}

NATIVE(co_isyieldable) { return ret1(bool_v(lr_co_current != &lr_co_main)); }

NATIVE(co_close) {
  Coroutine *co = check_co(a, n, 0, "close");
  if (co->status != CO_SUSPENDED && co->status != CO_DEAD) lr_error("cannot close a %s coroutine", co->status == CO_RUNNING ? "running" : "normal");
  co->status = CO_DEAD;
  return ret1(bool_v(1));
}

void open_coroutine(void) {
  Table *t = table_new(0, 8);
  Value v = tab_v(t);
  table_setstr(lr_G, str_cstr("coroutine"), &v);
  lib_register(t, "create", co_create);
  lib_register(t, "resume", co_resume);
  lib_register(t, "yield", co_yield);
  lib_register(t, "status", co_status);
  lib_register(t, "wrap", co_wrap);
  lib_register(t, "running", co_running);
#if !LUA51
  lib_register(t, "isyieldable", co_isyieldable);
  lib_register(t, "close", co_close);
#endif
}
