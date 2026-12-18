/* Test plugin. Built by tests/run.ps1 and tests/run.sh with
   "luacomp build --plugin myplug.c": registers a testplug module and
   keeps its own state across calls. */
#include "lr.h"
#include "lr_plugin.h"

static int64_t counter;

/// @field add(x: number, y: number): number
NATIVE(p_add) {
  int64_t x = lr_checkint(a, n, 0, "add");
  int64_t y = lr_checkint(a, n, 1, "add");
  return ret1(NUMI(x + y));
}

/// @field bump(): number
NATIVE(p_bump) { counter++; return ret1(NUMI(counter)); }

static void plug_open(void) {
  Table *t = table_new(0, 4);
  lib_register(t, "add", p_add);
  lib_register(t, "bump", p_bump);
  Value v = tab_v(t);
  table_setstr(lr_G, str_cstr("testplug"), &v);
}

LR_PLUGIN(plug_open)
