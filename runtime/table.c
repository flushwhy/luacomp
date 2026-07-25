#include "lr.h"

static const Value NILV = { 0 };

static uint64_t mix64(uint64_t x) {
  x ^= x >> 33;
  x *= 0xff51afd7ed558ccdULL;
  x ^= x >> 33;
  return x;
}

static uint64_t hash_key(const Value *k) {
  switch (k->tag) {
    case T_STR: return k->v.s->hash;
    case T_FLT: { uint64_t u; memcpy(&u, &k->v.d, 8); return mix64(u); }
    default: return mix64((uint64_t)k->v.i ^ ((uint64_t)k->tag << 56));
  }
}

static int key_eq(const Value *a, const Value *b) {
  if (a->tag != b->tag) return 0;
  switch (a->tag) {
    case T_STR:
      return a->v.s == b->v.s ||
             (a->v.s->hash == b->v.s->hash && a->v.s->len == b->v.s->len &&
              memcmp(a->v.s->data, b->v.s->data, (size_t)a->v.s->len) == 0);
    case T_FLT: return a->v.d == b->v.d;
    default: return a->v.i == b->v.i;
  }
}

static Node *find_node(Table *t, const Value *k) {
  if (!t->nsize) return NULL;
  uint64_t mask = (uint64_t)t->nsize - 1;
  uint64_t i = hash_key(k) & mask;
  while (t->nodes[i].key.tag != T_NIL) {
    if (key_eq(&t->nodes[i].key, k)) return &t->nodes[i];
    i = (i + 1) & mask;
  }
  return NULL;
}

Node *table_findnode(Table *t, const Value *k) { return find_node(t, k); }

Node *table_findstr(Table *t, LStr *s) {
  if (!t->nsize) return NULL;
  uint64_t mask = (uint64_t)t->nsize - 1;
  for (uint64_t i = s->hash & mask;; i = (i + 1) & mask) {
    Node *n = &t->nodes[i];
    if (n->key.tag == T_NIL) return NULL;
    if (n->key.tag == T_STR) {
      LStr *k = n->key.v.s;
      if (k == s || (k->hash == s->hash && k->len == s->len && memcmp(k->data, s->data, (size_t)s->len) == 0)) return n;
    }
  }
}

static void resize_hash(Table *t, int64_t size) {
  Node *old = t->nodes;
  int64_t osize = t->nsize;
  t->nodes = calloc((size_t)size, sizeof(Node));
  t->ver++;
  t->nsize = size;
  t->ncount = 0;
  gc_account((size - osize) * (int64_t)sizeof(Node));
  uint64_t mask = (uint64_t)size - 1;
  for (int64_t j = 0; j < osize; j++) {
    if (old[j].key.tag == T_NIL || old[j].val.tag == T_NIL) continue;
    uint64_t i = hash_key(&old[j].key) & mask;
    while (t->nodes[i].key.tag != T_NIL) i = (i + 1) & mask;
    t->nodes[i] = old[j];
    t->ncount++;
  }
  free(old);
}

static void rehash(Table *t) {
  int64_t live = 0;
  for (int64_t i = 0; i < t->nsize; i++) if (t->nodes[i].val.tag != T_NIL) live++;
  int64_t size = 4;
  while (size < (live + 1) * 2) size *= 2;
  resize_hash(t, size);
}

static Node *insert_node(Table *t, const Value *k) {
  if ((t->ncount + 1) * 4 > t->nsize * 3) rehash(t);
  uint64_t mask = (uint64_t)t->nsize - 1;
  uint64_t i = hash_key(k) & mask;
  while (t->nodes[i].key.tag != T_NIL) i = (i + 1) & mask;
  t->nodes[i].key = *k;
  t->ncount++;
  return &t->nodes[i];
}

Table *table_new(int narr, int nhash) {
  Table *t = gc_alloc(sizeof(Table), K_TABLE);
  if (narr > 0) {
    t->arr = calloc((size_t)narr, sizeof(Value));
    t->acap = narr;
    gc_account(narr * (int64_t)sizeof(Value));
  }
  if (nhash > 0) {
    int64_t size = 4;
    while (size * 3 < nhash * 4) size *= 2;
    resize_hash(t, size);
  }
  return t;
}

const Value *table_getint(Table *t, int64_t k) {
  if ((uint64_t)(k - 1) < (uint64_t)t->alen) return &t->arr[k - 1];
  if (!t->nsize) return &NILV;
  Value key = int_v(k);
  Node *n = find_node(t, &key);
  return n ? &n->val : &NILV;
}

const Value *table_getstr(Table *t, LStr *s) {
  Value key = str_v(s);
  Node *n = find_node(t, &key);
  return n ? &n->val : &NILV;
}

static int float_is_int(double d, int64_t *out) {
  if (d != floor(d) || d < -9223372036854775808.0 || d >= 9223372036854775808.0) return 0;
  *out = (int64_t)d;
  return 1;
}

const Value *table_get(Table *t, const Value *k) {
  int64_t i;
  switch (k->tag) {
    case T_NIL: return &NILV;
    case T_INT: return table_getint(t, k->v.i);
    case T_FLT:
      if (float_is_int(k->v.d, &i)) return table_getint(t, i);
      break;
  }
  Node *n = find_node(t, k);
  return n ? &n->val : &NILV;
}

static void array_append(Table *t, const Value *v) {
  if (t->alen == t->acap) {
    int64_t cap = t->acap ? t->acap * 2 : 4;
    t->arr = realloc(t->arr, (size_t)cap * sizeof(Value));
    memset(t->arr + t->acap, 0, (size_t)(cap - t->acap) * sizeof(Value));
    gc_account((cap - t->acap) * (int64_t)sizeof(Value));
    t->acap = cap;
  }
  t->arr[t->alen++] = *v;
  for (;;) {
    Value next = int_v(t->alen + 1);
    Node *n = find_node(t, &next);
    if (!n || n->val.tag == T_NIL) break;
    if (t->alen == t->acap) { Value tmp = n->val; n->val = nil_v(); array_append(t, &tmp); return; }
    t->arr[t->alen++] = n->val;
    n->val = nil_v();
  }
}

static void hash_set(Table *t, const Value *k, const Value *v) {
  Node *n = find_node(t, k);
  if (n) { n->val = *v; return; }
  if (v->tag == T_NIL) return;
  insert_node(t, k)->val = *v;
}

void table_seti(Table *t, int64_t k, const Value *v) {
  if ((uint64_t)(k - 1) < (uint64_t)t->alen) { t->arr[k - 1] = *v; return; }
  if (k == t->alen + 1 && v->tag != T_NIL) { array_append(t, v); return; }
  Value key = int_v(k);
  hash_set(t, &key, v);
}

void table_set(Table *t, const Value *k, const Value *v) {
  int64_t i;
  switch (k->tag) {
    case T_NIL: lr_error("table index is nil");
    case T_INT: table_seti(t, k->v.i, v); return;
    case T_FLT:
      if (k->v.d != k->v.d) lr_error("table index is NaN");
      if (float_is_int(k->v.d, &i)) { table_seti(t, i, v); return; }
      break;
  }
  hash_set(t, k, v);
}

void table_setstr(Table *t, LStr *s, const Value *v) {
  Value key = str_v(s);
  hash_set(t, &key, v);
}

int64_t table_len(Table *t) {
  while (t->alen > 0 && t->arr[t->alen - 1].tag == T_NIL) t->alen--;
  return t->alen;
}

int table_next(Table *t, Value *key, Value *val) {
  int64_t ai = 0, ni = 0, i;
  if (key->tag != T_NIL) {
    Value k = *key;
    if (k.tag == T_FLT && float_is_int(k.v.d, &i)) k = int_v(i);
    if (k.tag == T_INT && k.v.i >= 1 && k.v.i <= t->alen) ai = k.v.i;
    else {
      Node *n = find_node(t, &k);
      if (n) { ni = (n - t->nodes) + 1; ai = t->alen; }
      else if (k.tag == T_INT && k.v.i >= 1 && k.v.i <= t->acap) ai = t->alen;
      else lr_error("invalid key to 'next'");
    }
  }
  for (; ai < t->alen; ai++) {
    if (t->arr[ai].tag == T_NIL) continue;
    *key = int_v(ai + 1);
    *val = t->arr[ai];
    return 1;
  }
  for (; ni < t->nsize; ni++) {
    if (t->nodes[ni].key.tag == T_NIL || t->nodes[ni].val.tag == T_NIL) continue;
    *key = t->nodes[ni].key;
    *val = t->nodes[ni].val;
    return 1;
  }
  return 0;
}
