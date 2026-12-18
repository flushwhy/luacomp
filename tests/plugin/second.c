/* Second plugin for the multi --plugin regression. Left unannotated on
   purpose: the stub generator must still discover "secondplug"/"echo" from
   the registration calls. LR_PLUGIN_WITH_AUDIO keeps the audio hook macro
   compiling in non-audio builds. */
#include "lr.h"
#include "lr_plugin.h"

static void plug_mix(int16_t *out, int frames) { (void)out; (void)frames; }

NATIVE(s_echo) {
  LStr *s = lr_checkstr(a, n, 0, "echo");
  return ret1(str_v(s));
}

static void second_open(void) {
  Table *t = table_new(0, 2);
  lib_register(t, "echo", s_echo);
  Value v = tab_v(t);
  table_setstr(lr_G, str_cstr("secondplug"), &v);
}

LR_PLUGIN_WITH_AUDIO(second_open, plug_mix)
