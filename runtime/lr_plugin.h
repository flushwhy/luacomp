#ifndef LR_PLUGIN_H
#define LR_PLUGIN_H
/* Native plugin ABI. A plugin is extra C files and libraries handed to
   "luacomp build --plugin". LR_PLUGIN(fn) registers a callback that runs once
   after the standard libraries are open, before user Lua starts. The callback
   usually builds a module table with table_new/lib_register and publishes it
   as a global (see tests/plugin for a worked example). Plugin code includes
   "lr.h" for the Value/Table API; state lives in the plugin's own static or
   malloc'd structs, passed to Lua as integer handles. */
#include <stdint.h>

typedef struct LrPlugin {
  struct LrPlugin *next;
  void (*open)(void);
  /* Optional: called with the final mixed stereo s16 stream every audio
     frame, after love.audio sources are mixed (LÖVE builds only). */
  void (*audio_mix)(int16_t *out, int frames);
} LrPlugin;

extern LrPlugin *lr_plugins;
void lr_plugin_mix(int16_t *out, int frames);

#define LR_PLUGIN(fn)                                                          \
  static LrPlugin lr_plugin_##fn##_rec = { 0, fn, 0 };                         \
  __attribute__((constructor)) static void lr_plugin_##fn##_reg(void) {        \
    lr_plugin_##fn##_rec.next = lr_plugins;                                    \
    lr_plugins = &lr_plugin_##fn##_rec;                                        \
  }

/* Variant for plugins that tap the mixed audio stream without hand-building
   the struct; otherwise identical to LR_PLUGIN(fn). */
#define LR_PLUGIN_WITH_AUDIO(fn, mix_fn)                                       \
  static LrPlugin lr_plugin_##fn##_rec = { 0, fn, mix_fn };                    \
  __attribute__((constructor)) static void lr_plugin_##fn##_reg(void) {        \
    lr_plugin_##fn##_rec.next = lr_plugins;                                    \
    lr_plugins = &lr_plugin_##fn##_rec;                                        \
  }
#endif
