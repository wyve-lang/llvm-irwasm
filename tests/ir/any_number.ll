; Functions that take any number of arguments: made by hand as clang writes them for WebAssembly, so there is nothing to compare with but `any_number.txt`, which was worked out by hand
@text = global [32 x i8] zeroinitializer, align 16
declare i32 @write(i32, ptr, i32)
declare void @llvm.va_start.p0(ptr)
declare void @llvm.va_copy.p0.p0(ptr, ptr)
declare void @llvm.va_end.p0(ptr)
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
; `kinds`: for each argument 4 bits, the lowest first: 1 is an `i32`, 2 an `i64`, 3 a `double`, and 0 the end
define i64 @add(i32 %kinds, ...) noinline {
start:
  %ap = alloca ptr
  %again = alloca ptr
  call void @llvm.va_start.p0(ptr %ap)
  call void @llvm.va_copy.p0.p0(ptr %again, ptr %ap)
  br label %next
next:
  %k = phi i32 [ %kinds, %start ], [ %k1, %int ], [ %k1, %long ], [ %k1, %real ]
  %sum = phi i64 [ 0, %start ], [ %s1, %int ], [ %s2, %long ], [ %s3, %real ]
  %kind = and i32 %k, 15
  %k1 = lshr i32 %k, 4
  switch i32 %kind, label %done [
    i32 1, label %int
    i32 2, label %long
    i32 3, label %real
  ]
int:
  %a = va_arg ptr %ap, i32
  %a64 = sext i32 %a to i64
  %s1 = add i64 %sum, %a64
  br label %next
long:
  %b = va_arg ptr %ap, i64
  %s2 = add i64 %sum, %b
  br label %next
real:
  %c = va_arg ptr %ap, double
  %c64 = fptosi double %c to i64
  %s3 = add i64 %sum, %c64
  br label %next
done:
  call void @llvm.va_end.p0(ptr %ap)
  %first = va_arg ptr %again, i32
  %f64 = sext i32 %first to i64
  call void @show(i64 %f64)
  ret i64 %sum
}
define i32 @main() {
start:
  %a = call i64 (i32, ...) @add(i32 4641, i32 1, i64 4294967296, i64 2, i32 3)
  call void @show(i64 %a)
  %b = call i64 (i32, ...) @add(i32 4913, i32 5, double 2.0, double 8.0, i32 16)
  call void @show(i64 %b)
  %c = call i64 (i32, ...) @add(i32 8465, i32 7, i32 1, i32 -1, i64 -7)
  call void @show(i64 %c)
  ret i32 0
}
