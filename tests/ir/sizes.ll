; How long a type is, written as the distance from nothing to the next one
@text = global [32 x i8] zeroinitializer, align 16
declare i32 @write(i32, ptr, i32)
define void @show(i64 %n) noinline {
start:
  br label %again
again:
  %i = phi i32 [ 0, %start ], [ %j, %again ]
  %sh = mul i32 %i, 4
  %s64 = zext i32 %sh to i64
  %x = lshr i64 %n, %s64
  %d = and i64 %x, 15
  %c = trunc i64 %d to i8
  %l = add i8 %c, 97
  %p = getelementptr [32 x i8], ptr @text, i32 0, i32 %i
  store i8 %l, ptr %p
  %j = add i32 %i, 1
  %more = icmp ult i32 %j, 16
  br i1 %more, label %again, label %end
end:
  %q = getelementptr [32 x i8], ptr @text, i32 0, i32 16
  store i8 10, ptr %q
  call i32 @write(i32 1, ptr @text, i32 17)
  ret void
}
%pair = type { i8, double, i32 }
define i32 @main() {
  %room = alloca [360 x i8]
  call void @llvm.memset.p0.i64(ptr %room, i8 1, i64 ptrtoint (ptr getelementptr ([360 x i8], ptr null, i64 1) to i64), i1 false)
  %last = getelementptr i8, ptr %room, i64 359
  %l = load i8, ptr %last
  %l64 = zext i8 %l to i64
  call void @show(i64 %l64)
  call void @show(i64 ptrtoint (ptr getelementptr ([360 x i8], ptr null, i64 1) to i64))
  call void @show(i64 ptrtoint (ptr getelementptr (%pair, ptr null, i32 1) to i64))
  call void @show(i64 ptrtoint (ptr getelementptr (double, ptr null, i64 7) to i64))
  ret i32 0
}
declare void @llvm.memset.p0.i64(ptr, i8, i64, i1)
