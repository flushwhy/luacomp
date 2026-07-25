#include <caml/mlvalues.h>
#ifdef _WIN32
#include <windows.h>
static UINT old_cp;
#endif

value luacomp_console_init(value unit) {
#ifdef _WIN32
  HANDLE h = GetStdHandle(STD_OUTPUT_HANDLE);
  DWORD mode;
  if (h == INVALID_HANDLE_VALUE || !GetConsoleMode(h, &mode)) return Val_int(0);
  old_cp = GetConsoleOutputCP();
  SetConsoleOutputCP(65001);
  return Val_int(SetConsoleMode(h, mode | 0x0004) ? 1 : 0);
#else
  return Val_int(1);
#endif
}

value luacomp_console_restore(value unit) {
#ifdef _WIN32
  if (old_cp) SetConsoleOutputCP(old_cp);
#endif
  return Val_unit;
}
