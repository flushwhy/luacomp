; Fixture shaped like emitted LLVM IR from luacomp.
; One allocation, one error site, no loop or coroutine shape.
%V = type { i64, i64 }
declare ptr @lr_table_new(i32, i32)
declare void @lr_result(ptr, i32, i32)
@lr_site = external global ptr
@s0 = private constant { i32, i32, ptr, ptr } { i32 2, i32 0, ptr null, ptr null }

define i32 @lua_main(ptr %self, ptr %args, i32 %nargs) {
entry:
  %t1 = call ptr @lr_table_new(i32 0, i32 0)
  store ptr @s0, ptr @lr_site
  call void @lr_result(ptr %t1, i32 1, i32 0)
  ret i32 0
}
