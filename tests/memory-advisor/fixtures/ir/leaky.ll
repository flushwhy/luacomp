; Fixture shaped like emitted LLVM IR from luacomp.
; Allocation and an error site inside a loop, external call, and global retention.
%V = type { i64, i64 }
declare ptr @lr_box_new()
declare ptr @lr_table_new(i32, i32)
declare i32 @lr_call_ext(ptr, ptr, i32, ptr, i32)
declare void @lr_getglobal_c(ptr, ptr, ptr)
declare void @lr_setglobal_c(ptr, ptr, ptr)
declare void @lr_index(ptr, ptr, ptr)
@lr_site = external global ptr
@s1 = private constant { i32, i32, ptr, ptr } { i32 3, i32 0, ptr null, ptr null }
@d0 = private unnamed_addr constant [7 x i8] c"create\00"
@k1 = internal constant %V { i64 4, i64 ptrtoint (ptr @d0 to i64) }
@gc1 = internal global { i64, ptr } zeroinitializer

define i32 @lua_main(ptr %self, ptr %args, i32 %nargs) {
entry:
  br label %Lbody
Lbody:
  %a1 = call ptr @lr_box_new()
  %a2 = call ptr @lr_table_new(i32 0, i32 0)
  store ptr @s1, ptr @lr_site
  call void @lr_index(ptr %a2, ptr %a1, ptr @k1)
  %r1 = call i32 @lr_call_ext(ptr %a1, ptr %a2, i32 1, ptr null, i32 0)
  call void @lr_getglobal_c(ptr %a2, ptr @k1, ptr @gc1)
  call void @lr_setglobal_c(ptr %a2, ptr @k1, ptr @a1)
  br label %Lstep
Lstep:
  br label %Lbody
Lend:
  ret i32 0
}
