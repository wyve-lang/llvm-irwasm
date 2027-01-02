; A check that what `or` and `xor` give fits in 32 bits can only go where it does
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
define i64 @mixed(i32 %a, i64 %b) noinline {
  %x = zext i32 %a to i64
  %y = xor i64 %x, 1
  %z = or i64 %y, 4294967295
  %c = icmp ugt i64 %z, 4294967295
  br i1 %c, label %no, label %yes
no:
  ret i64 -1
yes:
  %w = xor i64 %y, %b
  %d = icmp ugt i64 %w, 4294967295
  %r = select i1 %d, i64 -2, i64 %w
  ret i64 %r
}
define i32 @small(i32 %a, i32 %b) noinline {
  %x = and i32 %a, 12
  %y = and i32 %b, 3
  %z = or i32 %x, %y
  %c = icmp ugt i32 %z, 14
  %r = select i1 %c, i32 100, i32 %z
  ret i32 %r
}
define i32 @main() {
  %r1 = call i64 @mixed(i32 -1, i64 5)
  call void @show(i64 %r1)
  %r2 = call i64 @mixed(i32 7, i64 4294967296)
  call void @show(i64 %r2)
  %s3 = call i32 @small(i32 12, i32 3)
  %r3 = zext i32 %s3 to i64
  call void @show(i64 %r3)
  %s4 = call i32 @small(i32 8, i32 3)
  %r4 = zext i32 %s4 to i64
  call void @show(i64 %r4)
  %s5 = call i32 @small(i32 0, i32 0)
  %r5 = zext i32 %s5 to i64
  call void @show(i64 %r5)
  ret i32 0
}
