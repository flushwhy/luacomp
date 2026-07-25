#include "lr.h"
#include <ctype.h>

#define NUM(x) (LUA51 ? flt_v((double)(x)) : int_v((int64_t)(x)))

typedef struct { char *p; size_t n, cap; } Buf;

static void buf_add(Buf *b, const char *s, size_t len) {
  if (b->n + len + 1 > b->cap) {
    b->cap = (b->n + len + 1) * 2;
    b->p = realloc(b->p, b->cap);
  }
  memcpy(b->p + b->n, s, len);
  b->n += len;
}

static void buf_putc(Buf *b, char c) { buf_add(b, &c, 1); }

static Value buf_result(Buf *b) {
  Value v = str_v(str_new(b->p ? b->p : "", b->n));
  free(b->p);
  return v;
}

static int64_t rel_pos(int64_t pos, int64_t len) {
  if (pos >= 0) return pos;
  if (-pos > len) return 0;
  return len + pos + 1;
}

/* ---------- basic functions ---------- */

NATIVE(s_len) { return ret1(NUM(lr_checkstr(a, n, 0, "len")->len)); }

NATIVE(s_sub) {
  LStr *s = lr_checkstr(a, n, 0, "sub");
  int64_t start = rel_pos(lr_optint(a, n, 1, 1, "sub"), s->len);
  int64_t end = rel_pos(lr_optint(a, n, 2, -1, "sub"), s->len);
  if (start < 1) start = 1;
  if (end > s->len) end = s->len;
  if (start > end) return ret1(str_v(str_new("", 0)));
  return ret1(str_v(str_new(s->data + start - 1, (size_t)(end - start + 1))));
}

NATIVE(s_upper) {
  LStr *s = lr_checkstr(a, n, 0, "upper");
  LStr *r = str_new(s->data, (size_t)s->len);
  for (int64_t i = 0; i < r->len; i++) r->data[i] = (char)toupper((unsigned char)r->data[i]);
  Value v = str_v(str_new(r->data, (size_t)r->len));
  return ret1(v);
}

NATIVE(s_lower) {
  LStr *s = lr_checkstr(a, n, 0, "lower");
  Buf b = { 0 };
  for (int64_t i = 0; i < s->len; i++) buf_putc(&b, (char)tolower((unsigned char)s->data[i]));
  return ret1(buf_result(&b));
}

NATIVE(s_reverse) {
  LStr *s = lr_checkstr(a, n, 0, "reverse");
  Buf b = { 0 };
  for (int64_t i = s->len - 1; i >= 0; i--) buf_putc(&b, s->data[i]);
  return ret1(buf_result(&b));
}

NATIVE(s_rep) {
  LStr *s = lr_checkstr(a, n, 0, "rep");
  int64_t count = lr_checkint(a, n, 1, "rep");
  LStr *sep = arg_at(a, n, 2)->tag == T_NIL ? NULL : lr_checkstr(a, n, 2, "rep");
  Buf b = { 0 };
  for (int64_t i = 0; i < count; i++) {
    buf_add(&b, s->data, (size_t)s->len);
    if (sep && i + 1 < count) buf_add(&b, sep->data, (size_t)sep->len);
  }
  return ret1(buf_result(&b));
}

NATIVE(s_byte) {
  LStr *s = lr_checkstr(a, n, 0, "byte");
  int64_t i = rel_pos(lr_optint(a, n, 1, 1, "byte"), s->len);
  int64_t j = rel_pos(lr_optint(a, n, 2, i, "byte"), s->len);
  if (i < 1) i = 1;
  if (j > s->len) j = s->len;
  if (i > j) return 0;
  lr_R_reserve((int32_t)(j - i + 1));
  for (int64_t k = i; k <= j; k++) lr_R[k - i] = NUM((unsigned char)s->data[k - 1]);
  return (int32_t)(j - i + 1);
}

NATIVE(s_char) {
  Buf b = { 0 };
  for (int32_t i = 0; i < n; i++) {
    int64_t c = lr_checkint(a, n, i, "char");
    if (c < 0 || c > 255) lr_error("bad argument #%d to 'char' (value out of range)", i + 1);
    buf_putc(&b, (char)c);
  }
  return ret1(buf_result(&b));
}

/* ---------- format ---------- */

static void add_quoted(Buf *b, LStr *s) {
  buf_putc(b, '"');
  for (int64_t i = 0; i < s->len; i++) {
    unsigned char c = (unsigned char)s->data[i];
    if (c == '"' || c == '\\') { buf_putc(b, '\\'); buf_putc(b, (char)c); }
    else if (c == '\n') buf_add(b, "\\n", 2);
    else if (c == '\r') buf_add(b, "\\r", 2);
    else if (c == 0) buf_add(b, "\\0", 2);
    else buf_putc(b, (char)c);
  }
  buf_putc(b, '"');
}

static void add_formatted(Buf *b, const char *spec, ...) {
  va_list ap, ap2;
  va_start(ap, spec);
  va_copy(ap2, ap);
  int len = vsnprintf(NULL, 0, spec, ap);
  va_end(ap);
  char *tmp = malloc((size_t)len + 1);
  vsnprintf(tmp, (size_t)len + 1, spec, ap2);
  va_end(ap2);
  buf_add(b, tmp, (size_t)len);
  free(tmp);
}

static void format_integer(Buf *b, char *spec, int sl, char conv, int64_t v) {
  spec[sl++] = 'l'; spec[sl++] = 'l'; spec[sl++] = conv; spec[sl] = 0;
  add_formatted(b, spec, (long long)v);
}

NATIVE(s_format) {
  LStr *fmt = lr_checkstr(a, n, 0, "format");
  const char *p = fmt->data, *end = p + fmt->len;
  Buf b = { 0 };
  int argi = 1;
  while (p < end) {
    if (*p != '%') { buf_putc(&b, *p++); continue; }
    p++;
    if (*p == '%') { buf_putc(&b, '%'); p++; continue; }
    char spec[40];
    int sl = 0;
    spec[sl++] = '%';
    while (*p && strchr("-+ #0", *p) && sl < 10) spec[sl++] = *p++;
    while (isdigit((unsigned char)*p) && sl < 16) spec[sl++] = *p++;
    if (*p == '.') { spec[sl++] = *p++; while (isdigit((unsigned char)*p) && sl < 24) spec[sl++] = *p++; }
    char conv = *p++;
    switch (conv) {
      case 'd': case 'i': format_integer(&b, spec, sl, 'd', lr_checkint(a, n, argi++, "format")); break;
      case 'u': format_integer(&b, spec, sl, 'u', lr_checkint(a, n, argi++, "format")); break;
      case 'x': case 'X': case 'o': format_integer(&b, spec, sl, conv, lr_checkint(a, n, argi++, "format")); break;
      case 'c': buf_putc(&b, (char)lr_checkint(a, n, argi++, "format")); break;
      case 'e': case 'E': case 'f': case 'F': case 'g': case 'G': case 'a': case 'A':
        spec[sl++] = conv; spec[sl] = 0;
        add_formatted(&b, spec, lr_checknum(a, n, argi++, "format"));
        break;
      case 's': {
        LStr *s = lr_tostr(arg_at(a, n, argi++));
        spec[sl++] = 's'; spec[sl] = 0;
        if (sl == 2) buf_add(&b, s->data, (size_t)s->len);
        else add_formatted(&b, spec, s->data);
        break;
      }
      case 'q': add_quoted(&b, lr_checkstr(a, n, argi++, "format")); break;
      default: lr_error("invalid conversion '%%%c' to 'format'", conv);
    }
  }
  return ret1(buf_result(&b));
}

/* ---------- pattern matching ---------- */

#define L_ESC '%'
#define MAXCAP 32
#define CAP_UNFINISHED (-1)
#define CAP_POSITION (-2)

typedef struct {
  const char *src_init, *src_end, *p_end;
  int matchdepth, level;
  struct { const char *init; ptrdiff_t len; } capture[MAXCAP];
} MatchState;

static const char *do_match(MatchState *ms, const char *s, const char *p);

static int check_capture(MatchState *ms, int l) {
  l -= '1';
  if (l < 0 || l >= ms->level || ms->capture[l].len == CAP_UNFINISHED)
    lr_error("invalid capture index %%%d", l + 1);
  return l;
}

static int capture_to_close(MatchState *ms) {
  for (int level = ms->level - 1; level >= 0; level--)
    if (ms->capture[level].len == CAP_UNFINISHED) return level;
  lr_error("invalid pattern capture");
}

static const char *class_end(MatchState *ms, const char *p) {
  switch (*p++) {
    case L_ESC:
      if (p == ms->p_end) lr_error("malformed pattern (ends with '%%')");
      return p + 1;
    case '[':
      if (*p == '^') p++;
      do {
        if (p == ms->p_end) lr_error("malformed pattern (missing ']')");
        if (*(p++) == L_ESC && p < ms->p_end) p++;
      } while (*p != ']');
      return p + 1;
    default: return p;
  }
}

static int match_class(int c, int cl) {
  int res;
  switch (tolower(cl)) {
    case 'a': res = isalpha(c); break;
    case 'c': res = iscntrl(c); break;
    case 'd': res = isdigit(c); break;
    case 'g': res = isgraph(c); break;
    case 'l': res = islower(c); break;
    case 'p': res = ispunct(c); break;
    case 's': res = isspace(c); break;
    case 'u': res = isupper(c); break;
    case 'w': res = isalnum(c); break;
    case 'x': res = isxdigit(c); break;
    default: return cl == c;
  }
  return isupper(cl) ? !res : res;
}

static int match_bracket_class(int c, const char *p, const char *ec) {
  int sig = 1;
  if (*(p + 1) == '^') { sig = 0; p++; }
  while (++p < ec) {
    if (*p == L_ESC) { p++; if (match_class(c, (unsigned char)*p)) return sig; }
    else if (*(p + 1) == '-' && p + 2 < ec) {
      p += 2;
      if ((unsigned char)*(p - 2) <= c && c <= (unsigned char)*p) return sig;
    } else if ((unsigned char)*p == c) return sig;
  }
  return !sig;
}

static int single_match(MatchState *ms, const char *s, const char *p, const char *ep) {
  if (s >= ms->src_end) return 0;
  int c = (unsigned char)*s;
  switch (*p) {
    case '.': return 1;
    case L_ESC: return match_class(c, (unsigned char)*(p + 1));
    case '[': return match_bracket_class(c, p, ep - 1);
    default: return (unsigned char)*p == c;
  }
}

static const char *match_balance(MatchState *ms, const char *s, const char *p) {
  if (p >= ms->p_end - 1) lr_error("malformed pattern (missing arguments to '%%b')");
  if (s >= ms->src_end || *s != *p) return NULL;
  int b = *p, e = *(p + 1), cont = 1;
  while (++s < ms->src_end) {
    if (*s == e) { if (--cont == 0) return s + 1; }
    else if (*s == b) cont++;
  }
  return NULL;
}

static const char *max_expand(MatchState *ms, const char *s, const char *p, const char *ep) {
  ptrdiff_t i = 0;
  while (single_match(ms, s + i, p, ep)) i++;
  for (; i >= 0; i--) {
    const char *res = do_match(ms, s + i, ep + 1);
    if (res) return res;
  }
  return NULL;
}

static const char *min_expand(MatchState *ms, const char *s, const char *p, const char *ep) {
  for (;;) {
    const char *res = do_match(ms, s, ep + 1);
    if (res) return res;
    if (single_match(ms, s, p, ep)) s++;
    else return NULL;
  }
}

static const char *start_capture(MatchState *ms, const char *s, const char *p, int what) {
  int level = ms->level;
  if (level >= MAXCAP) lr_error("too many captures");
  ms->capture[level].init = s;
  ms->capture[level].len = what;
  ms->level = level + 1;
  const char *res = do_match(ms, s, p);
  if (!res) ms->level--;
  return res;
}

static const char *end_capture(MatchState *ms, const char *s, const char *p) {
  int l = capture_to_close(ms);
  ms->capture[l].len = s - ms->capture[l].init;
  const char *res = do_match(ms, s, p);
  if (!res) ms->capture[l].len = CAP_UNFINISHED;
  return res;
}

static const char *match_capture(MatchState *ms, const char *s, int l) {
  l = check_capture(ms, l);
  size_t len = (size_t)ms->capture[l].len;
  if ((size_t)(ms->src_end - s) >= len && memcmp(ms->capture[l].init, s, len) == 0) return s + len;
  return NULL;
}

static const char *do_match(MatchState *ms, const char *s, const char *p) {
  if (ms->matchdepth-- == 0) lr_error("pattern too complex");
init:
  if (p != ms->p_end) {
    switch (*p) {
      case '(':
        if (*(p + 1) == ')') s = start_capture(ms, s, p + 2, CAP_POSITION);
        else s = start_capture(ms, s, p + 1, CAP_UNFINISHED);
        break;
      case ')': s = end_capture(ms, s, p + 1); break;
      case '$':
        if (p + 1 != ms->p_end) goto dflt;
        s = (s == ms->src_end) ? s : NULL;
        break;
      case L_ESC:
        switch (*(p + 1)) {
          case 'b':
            s = match_balance(ms, s, p + 2);
            if (s) { p += 4; goto init; }
            break;
          case 'f': {
            p += 2;
            if (*p != '[') lr_error("missing '[' after '%%f' in pattern");
            const char *ep = class_end(ms, p);
            char prev = (s == ms->src_init) ? '\0' : *(s - 1);
            if (!match_bracket_class((unsigned char)prev, p, ep - 1) &&
                match_bracket_class((unsigned char)*s, p, ep - 1)) { p = ep; goto init; }
            s = NULL;
            break;
          }
          case '0': case '1': case '2': case '3': case '4':
          case '5': case '6': case '7': case '8': case '9':
            s = match_capture(ms, s, (unsigned char)*(p + 1));
            if (s) { p += 2; goto init; }
            break;
          default: goto dflt;
        }
        break;
      default: dflt: {
        const char *ep = class_end(ms, p);
        if (!single_match(ms, s, p, ep)) {
          if (*ep == '*' || *ep == '?' || *ep == '-') { p = ep + 1; goto init; }
          s = NULL;
        } else {
          switch (*ep) {
            case '?': {
              const char *res = do_match(ms, s + 1, ep + 1);
              if (res) s = res; else { p = ep + 1; goto init; }
              break;
            }
            case '+': s++; /* fallthrough */
            case '*': s = max_expand(ms, s, p, ep); break;
            case '-': s = min_expand(ms, s, p, ep); break;
            default: s++; p = ep; goto init;
          }
        }
        break;
      }
    }
  }
  ms->matchdepth++;
  return s;
}

static void prep_state(MatchState *ms, const LStr *s, const LStr *p) {
  ms->matchdepth = 200;
  ms->src_init = s->data;
  ms->src_end = s->data + s->len;
  ms->p_end = p->data + p->len;
  ms->level = 0;
}

static Value get_capture(MatchState *ms, int i, const char *s, const char *e) {
  if (i >= ms->level) {
    if (i != 0) lr_error("invalid capture index %%%d", i + 1);
    return str_v(str_new(s, (size_t)(e - s)));
  }
  ptrdiff_t l = ms->capture[i].len;
  if (l == CAP_UNFINISHED) lr_error("unfinished capture");
  if (l == CAP_POSITION) return NUM(ms->capture[i].init - ms->src_init + 1);
  return str_v(str_new(ms->capture[i].init, (size_t)l));
}

static int push_captures(MatchState *ms, const char *s, const char *e, int offset, int whole) {
  int count = (ms->level == 0 && whole) ? 1 : ms->level;
  lr_R_reserve(offset + count);
  for (int i = 0; i < count; i++) lr_R[offset + i] = get_capture(ms, i, s, e);
  return count;
}

static int has_specials(const LStr *p) { return strpbrk(p->data, "^$*+?.([%-") != NULL; }

static int32_t find_aux(Value *a, int32_t n, int find) {
  const char *fname = find ? "find" : "match";
  LStr *s = lr_checkstr(a, n, 0, fname), *p = lr_checkstr(a, n, 1, fname);
  int64_t init = rel_pos(lr_optint(a, n, 2, 1, fname), s->len);
  if (init < 1) init = 1;
  if (init > s->len + 1) return ret1(nil_v());
  if (find && (truthy_v(arg_at(a, n, 3)) || !has_specials(p))) {
    const char *base = s->data + init - 1;
    int64_t remain = s->len - (init - 1);
    for (int64_t i = 0; i + p->len <= remain; i++) {
      if (memcmp(base + i, p->data, (size_t)p->len) == 0) {
        return ret2(NUM(init + i), NUM(init + i + p->len - 1));
      }
    }
    return ret1(nil_v());
  }
  MatchState ms;
  const char *pat = p->data;
  int anchor = *pat == '^';
  const char *s1 = s->data + init - 1;
  prep_state(&ms, s, p);
  if (anchor) pat++;
  do {
    ms.level = 0;
    ms.matchdepth = 200;
    const char *e = do_match(&ms, s1, pat);
    if (e) {
      if (find) {
        int count = push_captures(&ms, NULL, NULL, 2, 0);
        lr_R[0] = NUM(s1 - s->data + 1);
        lr_R[1] = NUM(e - s->data);
        return 2 + count;
      }
      return push_captures(&ms, s1, e, 0, 1);
    }
  } while (s1++ < ms.src_end && !anchor);
  return ret1(nil_v());
}

NATIVE(s_find) { return find_aux(a, n, 1); }
NATIVE(s_match) { return find_aux(a, n, 0); }

NATIVE(gmatch_iter) {
  LStr *s = self->up[0]->v.s, *p = self->up[1]->v.s;
  MatchState ms;
  prep_state(&ms, s, p);
  for (int64_t pos = self->up[2]->v.i; pos <= s->len; pos++) {
    ms.level = 0;
    ms.matchdepth = 200;
    const char *src = s->data + pos;
    const char *e = do_match(&ms, src, p->data);
    if (e && (e - s->data) != self->up[3]->v.i) {
      self->up[2]->v.i = e - s->data;
      self->up[3]->v.i = e - s->data;
      return push_captures(&ms, src, e, 0, 1);
    }
  }
  self->up[2]->v.i = s->len + 1;
  return ret1(nil_v());
}

NATIVE(s_gmatch) {
  LStr *s = lr_checkstr(a, n, 0, "gmatch"), *p = lr_checkstr(a, n, 1, "gmatch");
  Closure *c = lr_closure_new(gmatch_iter, 4);
  for (int i = 0; i < 4; i++) c->up[i] = lr_box_new();
  *c->up[0] = str_v(s);
  *c->up[1] = str_v(p);
  *c->up[2] = int_v(0);
  *c->up[3] = int_v(-1);
  return ret1(fn_v(c));
}

static void add_replacement_string(MatchState *ms, Buf *b, const char *s, const char *e, const LStr *repl) {
  for (int64_t i = 0; i < repl->len; i++) {
    char c = repl->data[i];
    if (c != L_ESC) { buf_putc(b, c); continue; }
    c = repl->data[++i];
    if (c == L_ESC) buf_putc(b, c);
    else if (isdigit((unsigned char)c)) {
      Value v = c == '0' ? str_v(str_new(s, (size_t)(e - s))) : get_capture(ms, c - '1', s, e);
      LStr *t = lr_tostr(&v);
      buf_add(b, t->data, (size_t)t->len);
    } else lr_error("invalid use of '%%' in replacement string");
  }
}

static void add_value(MatchState *ms, Buf *b, const char *s, const char *e, const Value *repl) {
  Value result;
  if (repl->tag == T_STR || is_num(repl)) { add_replacement_string(ms, b, s, e, lr_tostr(repl)); return; }
  if (repl->tag == T_TABLE) {
    Value key = get_capture(ms, 0, s, e);
    lr_index(&result, repl, &key);
  } else {
    Value caps[MAXCAP];
    int count = (ms->level == 0) ? 1 : ms->level;
    for (int i = 0; i < count; i++) caps[i] = get_capture(ms, i, s, e);
    int32_t r = lr_calln(repl, caps, count);
    result = r > 0 ? lr_R[0] : nil_v();
  }
  if (!truthy_v(&result)) { buf_add(b, s, (size_t)(e - s)); return; }
  if (result.tag != T_STR && !is_num(&result))
    lr_error("invalid replacement value (a %s)", lr_typename(&result));
  LStr *t = lr_tostr(&result);
  buf_add(b, t->data, (size_t)t->len);
}

NATIVE(s_gsub) {
  LStr *s = lr_checkstr(a, n, 0, "gsub"), *p = lr_checkstr(a, n, 1, "gsub");
  Value repl = *arg_at(a, n, 2);
  if (repl.tag != T_STR && !is_num(&repl) && repl.tag != T_TABLE && repl.tag != T_FUNC)
    lr_error("bad argument #3 to 'gsub' (string/function/table expected, got %s)", lr_typename(&repl));
  int64_t max_s = lr_optint(a, n, 3, s->len + 1, "gsub");
  const char *pat = p->data;
  int anchor = *pat == '^';
  if (anchor) pat++;
  const char *src = s->data, *lastmatch = NULL;
  MatchState ms;
  prep_state(&ms, s, p);
  Buf b = { 0 };
  int64_t count = 0;
  while (count < max_s) {
    ms.level = 0;
    ms.matchdepth = 200;
    const char *e = do_match(&ms, src, pat);
    if (e && e != lastmatch) {
      count++;
      add_value(&ms, &b, src, e, &repl);
      src = lastmatch = e;
    } else if (src < ms.src_end) buf_putc(&b, *src++);
    else break;
    if (anchor) break;
  }
  buf_add(&b, src, (size_t)(ms.src_end - src));
  return ret2(buf_result(&b), NUM(count));
}

void open_string(void) {
  lr_strlib = table_new(0, 32);
  Table *t = lr_strlib;
  lib_register(t, "len", s_len);
  lib_register(t, "sub", s_sub);
  lib_register(t, "upper", s_upper);
  lib_register(t, "lower", s_lower);
  lib_register(t, "reverse", s_reverse);
  lib_register(t, "rep", s_rep);
  lib_register(t, "byte", s_byte);
  lib_register(t, "char", s_char);
  lib_register(t, "format", s_format);
  lib_register(t, "find", s_find);
  lib_register(t, "match", s_match);
  lib_register(t, "gmatch", s_gmatch);
  lib_register(t, "gsub", s_gsub);
  Value v = tab_v(t);
  table_setstr(lr_G, str_cstr("string"), &v);
}
