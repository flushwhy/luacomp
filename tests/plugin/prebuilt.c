/* Compiled to prebuilt.o by the test runners and linked with
   "--plugin prebuilt.o": exercises the prebuilt object path. */
#include "lr.h"
#include "lr_plugin.h"

NATIVE(p_value) { (void)self; (void)a; (void)n; return ret1(NUMI(42)); }

static void pre_open(void) {
  Table *t = table_new(0, 2);
  lib_register(t, "value", p_value);
  Value v = tab_v(t);
  table_setstr(lr_G, str_cstr("preplug"), &v);
}

LR_PLUGIN(pre_open)
