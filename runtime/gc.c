#include "lr.h"

#if defined(__has_include)
#  if __has_include(<valgrind/memcheck.h>)
#    include <valgrind/memcheck.h>
#    define LR_HAVE_VALGRIND_CLIENT 1
#  endif
#endif
#ifndef LR_HAVE_VALGRIND_CLIENT
#  define VALGRIND_MAKE_MEM_DEFINED(addr, len) ((void)0)
#endif

typedef struct GCHdr {
  struct GCHdr *next;
  uint16_t kind;
  uint16_t mark;
  uint32_t size;
} GCHdr;

#define HDR(p) ((GCHdr *)(p) - 1)

/* Conservative stack scanning deliberately reads pointer-sized stack words,
   including ASan's stack redzones. Do not instrument the raw-word loader. */
#if defined(__has_attribute)
#  if __has_attribute(no_sanitize)
#    define LR_NO_ASAN __attribute__((no_sanitize("address")))
#  endif
#endif
#ifndef LR_NO_ASAN
#  define LR_NO_ASAN
#endif

static GCHdr *all_objs;
static void **set;
static size_t set_cap, set_n;
static int64_t bytes, live_ext, threshold = 8 << 20;
static void *gc_probe;
static Value *roots[64];
static int nroots;
static void **mstack;
static size_t msp, mcap;
int gc_stopped = 1;

static size_t hash_ptr(void *p) {
  uint64_t x = (uint64_t)(uintptr_t)p;
  x ^= x >> 33;
  x *= 0xff51afd7ed558ccdULL;
  x ^= x >> 33;
  return (size_t)x;
}

static void set_insert(void *p);

static void set_grow(size_t ncap) {
  void **old = set;
  size_t ocap = set_cap;
  set = calloc(ncap, sizeof(void *));
  set_cap = ncap;
  set_n = 0;
  for (size_t i = 0; i < ocap; i++) if (old[i]) set_insert(old[i]);
  free(old);
}

static void set_insert(void *p) {
  if ((set_n + 1) * 2 > set_cap) set_grow(set_cap ? set_cap * 2 : 4096);
  size_t i = hash_ptr(p) & (set_cap - 1);
  while (set[i]) i = (i + 1) & (set_cap - 1);
  set[i] = p;
  set_n++;
}

static int set_has(void *p) {
  if (!set_cap) return 0;
  size_t i = hash_ptr(p) & (set_cap - 1);
  while (set[i]) {
    if (set[i] == p) return 1;
    i = (i + 1) & (set_cap - 1);
  }
  return 0;
}

void gc_init(void *base) {
  lr_co_main.base = base;
  lr_co_main.started = 1;
  lr_co_main.status = CO_RUNNING;
  gc_stopped = 0;
}
void gc_root(Value *v) { roots[nroots++] = v; }
void gc_account(int64_t d) { bytes += d; }
int64_t gc_bytes(void) { return bytes; }

void *gc_alloc(size_t size, int kind) {
  if (!gc_stopped && bytes > threshold) gc_collect();
  GCHdr *h = calloc(1, sizeof(GCHdr) + size);
  if (!h) { fputs("lua: not enough memory\n", stderr); exit(1); }
  h->kind = (uint16_t)kind;
  h->size = (uint32_t)size;
  h->next = all_objs;
  all_objs = h;
  void *p = h + 1;
  set_insert(p);
  bytes += (int64_t)(sizeof(GCHdr) + size);
  return p;
}

static void mark_ptr(void *p) {
  if (!p || !set_has(p)) return;
  GCHdr *h = HDR(p);
  /* mark bit 1 = live this cycle; bit 2 = finalizer already ran. */
  if (h->mark & 1) return;
  h->mark |= 1;
  if (msp == mcap) {
    mcap = mcap ? mcap * 2 : 1024;
    mstack = realloc(mstack, mcap * sizeof(void *));
  }
  mstack[msp++] = p;
}

static void mark_val(const Value *v) { if (v->tag >= T_STR) mark_ptr(v->v.p); }

static void LR_NO_ASAN scan_range(void *lo, void *hi) {
  char *q = (char *)((uintptr_t)lo & ~(uintptr_t)7);
  char *end = (char *)hi;
  if (end > q) VALGRIND_MAKE_MEM_DEFINED(q, (size_t)(end - q));
  for (; q + sizeof(void *) <= end; q += sizeof(void *)) mark_ptr(*(void **)q);
}

static void mark_table(Table *t) {
  for (int64_t i = 0; i < t->alen; i++) mark_val(&t->arr[i]);
  for (int64_t i = 0; i < t->nsize; i++) {
    if (t->nodes[i].key.tag == T_NIL) continue;
    mark_val(&t->nodes[i].key);
    mark_val(&t->nodes[i].val);
  }
  mark_ptr(t->meta);
  live_ext += t->acap * (int64_t)sizeof(Value) + t->nsize * (int64_t)sizeof(Node);
}

static void drain(void) {
  while (msp) {
    void *p = mstack[--msp];
    switch (HDR(p)->kind) {
      case K_TABLE: mark_table(p); break;
      case K_BOX: mark_val(p); break;
      case K_CO: lr_co_mark(p, gc_probe, scan_range); break;
      case K_CLOSURE: {
        Closure *c = p;
        for (int64_t i = 0; i < c->nup; i++) mark_ptr(c->up[i]);
        break;
      }
    }
  }
}

static __attribute__((noinline)) void mark_all(void) {
  volatile char probe = 0;
  mark_ptr(lr_G);
  mark_ptr(lr_strlib);
  for (int i = 0; i < nroots; i++) mark_val(roots[i]);
  for (int32_t i = 0; i < lr_Rcap; i++) mark_val(&lr_R[i]);
  mark_val(&lr_errval);
  gc_probe = (void *)&probe;
  lr_co_mark(&lr_co_main, gc_probe, scan_range);
  for (Coroutine *c = lr_co_current; c; c = c->resumer) mark_ptr(c);
  drain();
}

static void free_obj(GCHdr *h) {
  if (h->kind == K_CO) lr_co_free((Coroutine *)(h + 1));
  if (h->kind == K_TABLE) {
    Table *t = (Table *)(h + 1);
    free(t->arr);
    free(t->nodes);
  }
  free(h);
}

/* ---------- __gc finalizers ---------- */

/* Unmarked tables whose metatable has __gc are queued instead of freed.
   The finalized bit (mark & 2) guarantees one invocation per object, so a
   resurrected object is later freed silently instead of looping. */
static Table **finq;
static size_t finq_n, finq_cap;

static void finq_push(Table *t) {
  if (finq_n == finq_cap) {
    finq_cap = finq_cap ? finq_cap * 2 : 16;
    finq = realloc(finq, finq_cap * sizeof *finq);
  }
  finq[finq_n++] = t;
}

static int finalizable(Table *t) {
  return t->meta && truthy_v(table_getstr(t->meta, lr_mm[MM_GC].v.s));
}

void gc_collect(void) {
  if (gc_stopped) return;
  jmp_buf regs;
  setjmp(regs);
  live_ext = 0;
  mark_all();
  /* Keep finalizable tables' metatables (and their __gc closures) alive for
     this cycle; the free pass below must not read a freed metatable. */
  for (GCHdr *h = all_objs; h; h = h->next)
    if (!(h->mark & 1) && h->kind == K_TABLE) {
      Table *t = (Table *)(h + 1);
      if (!(h->mark & 2) && finalizable(t)) {
        if (t->meta) mark_ptr(t->meta);
        drain();
      }
    }
  GCHdr **pp = &all_objs;
  int64_t live = 0;
  size_t count = 0;
  while (*pp) {
    GCHdr *h = *pp;
    if (h->mark & 1) { h->mark &= ~1; live += (int64_t)(sizeof(GCHdr) + h->size); count++; pp = &h->next; }
    else if (h->kind == K_TABLE && !(h->mark & 2) && finalizable((Table *)(h + 1))) {
      h->mark |= 2;
      finq_push((Table *)(h + 1));
      live += (int64_t)(sizeof(GCHdr) + h->size);
      count++;
      pp = &h->next;
    }
    else { *pp = h->next; free_obj(h); }
  }
  size_t cap = 4096;
  while (cap < count * 4) cap *= 2;
  free(set);
  set = calloc(cap, sizeof(void *));
  set_cap = cap;
  set_n = 0;
  for (GCHdr *h = all_objs; h; h = h->next) set_insert(h + 1);
  bytes = live + live_ext;
  threshold = bytes * 2 > (8 << 20) ? bytes * 2 : (8 << 20);
  (void)regs;

  /* Run queued finalizers with collection suspended. lr_R is preserved so
     results pending between a call and its store survive the finalizers. */
  int was_stopped = gc_stopped;
  gc_stopped = 1;
  size_t rbytes = (size_t)lr_Rcap * sizeof(Value);
  Value *saved_R = finq_n ? malloc(rbytes) : NULL;
  if (saved_R) memcpy(saved_R, lr_R, rbytes);
  for (size_t i = 0; i < finq_n; i++) {
    Table *t = finq[i];
    Value obj = tab_v(t);
    Value fn = *table_getstr(t->meta, lr_mm[MM_GC].v.s);
    ErrJmp j;
    j.prev = lr_err_top;
    lr_err_top = &j;
    if (setjmp(j.jb) == 0) {
      lr_calln(&fn, &obj, 1);
      lr_err_top = j.prev;
    } else {
      lr_err_top = j.prev;
      LStr *s = lr_tostr(&lr_errval);
      fflush(stdout);
      fprintf(stderr, "lua: error in __gc metamethod: %s\n", s->data);
    }
  }
  finq_n = 0;
  if (saved_R) { memcpy(lr_R, saved_R, rbytes); free(saved_R); }
  gc_stopped = was_stopped;
}
