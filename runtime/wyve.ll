; Loops over bytes of Wyve's library, eight at a time. `wyvec` writes them for vectors, several sizes of each, which WebAssembly without vectors has no use for:
; 5 to 20 KB each. Given before the program, these take the place of its own, which it marks as `weak_odr`.

declare i64 @llvm.cttz.i64(i64, i1)
declare {i64, i1} @llvm.smul.with.overflow.i64(i64, i64)
declare {i64, i1} @llvm.umul.with.overflow.i64(i64, i64)

; `wyvec` asks by itself whether both are small, as LLVM does not. This compiler does.
define {i64, i1} @wyve_wasi_llvm.smul.with.overflow.i64(i64 %a, i64 %b) alwaysinline {
  %r = call {i64, i1} @llvm.smul.with.overflow.i64(i64 %a, i64 %b)
  ret {i64, i1} %r
}
define {i64, i1} @wyve_wasi_llvm.umul.with.overflow.i64(i64 %a, i64 %b) alwaysinline {
  %r = call {i64, i1} @llvm.umul.with.overflow.i64(i64 %a, i64 %b)
  ret {i64, i1} %r
}

; where two differ, or `n`
define i64 @irwasm_difference(ptr %a, ptr %b, i64 %n) {
  %m = trunc i64 %n to i32
  br label %ask
ask:
  %i = phi i32 [ 0, %0 ], [ %i.next, %same ]
  %to = add i32 %i, 8
  %more = icmp ule i32 %to, %m
  br i1 %more, label %eight, label %ones
eight:
  %pa = getelementptr i8, ptr %a, i32 %i
  %pb = getelementptr i8, ptr %b, i32 %i
  %x = load i64, ptr %pa, align 1
  %y = load i64, ptr %pb, align 1
  %d = xor i64 %x, %y
  %equal = icmp eq i64 %d, 0
  br i1 %equal, label %same, label %found
same:
  %i.next = add i32 %i, 8
  br label %ask
found:
  %bit = call i64 @llvm.cttz.i64(i64 %d, i1 true)
  %byte = lshr i64 %bit, 3
  %base = zext i32 %i to i64
  %r = add i64 %base, %byte
  ret i64 %r
ones:
  %k = phi i32 [ %i, %ask ], [ %k.next, %on ]
  %left = icmp ult i32 %k, %m
  br i1 %left, label %one, label %end
one:
  %qa = getelementptr i8, ptr %a, i32 %k
  %qb = getelementptr i8, ptr %b, i32 %k
  %u = load i8, ptr %qa
  %v = load i8, ptr %qb
  %eq = icmp eq i8 %u, %v
  br i1 %eq, label %on, label %here
on:
  %k.next = add i32 %k, 1
  br label %ones
here:
  %h = zext i32 %k to i64
  ret i64 %h
end:
  ret i64 %n
}
define i64 @Wyve$Bytes_differenceOf_and_count_(ptr %a, ptr %b, i64 %n) {
  %r = call i64 @irwasm_difference(ptr %a, ptr %b, i64 %n)
  ret i64 %r
}
define i64 @Wyve$Bytes_nearDifferenceOf_and_count_(ptr %a, ptr %b, i64 %n) {
  %r = call i64 @irwasm_difference(ptr %a, ptr %b, i64 %n)
  ret i64 %r
}
define i64 @Wyve$Bytes_orderDifferenceOf_and_count_(ptr %a, ptr %b, i64 %n) {
  %r = call i64 @irwasm_difference(ptr %a, ptr %b, i64 %n)
  ret i64 %r
}

; where `c` is in `a` and, at the same place, `d` in `b`; or `n`
define i64 @Wyve$Bytes_findBoth_in_and_in_count_(i8 %c, ptr %a, i8 %d, ptr %b, i64 %n) {
  %m = trunc i64 %n to i32
  %c8 = zext i8 %c to i64
  %cs = mul i64 %c8, 72340172838076673
  %d8 = zext i8 %d to i64
  %ds = mul i64 %d8, 72340172838076673
  br label %ask
ask:
  %i = phi i32 [ 0, %0 ], [ %i.next, %none ]
  %to = add i32 %i, 8
  %more = icmp ule i32 %to, %m
  br i1 %more, label %eight, label %ones
eight:
  ; a byte is 0 where both are right; the lowest that is found is exact, what is above it need not be
  %pa = getelementptr i8, ptr %a, i32 %i
  %pb = getelementptr i8, ptr %b, i32 %i
  %x = load i64, ptr %pa, align 1
  %y = load i64, ptr %pb, align 1
  %xc = xor i64 %x, %cs
  %yd = xor i64 %y, %ds
  %z = or i64 %xc, %yd
  %less = sub i64 %z, 72340172838076673
  %not = xor i64 %z, -1
  %both = and i64 %less, %not
  %hit = and i64 %both, -9187201950435737472
  %no = icmp eq i64 %hit, 0
  br i1 %no, label %none, label %found
none:
  %i.next = add i32 %i, 8
  br label %ask
found:
  %bit = call i64 @llvm.cttz.i64(i64 %hit, i1 true)
  %byte = lshr i64 %bit, 3
  %base = zext i32 %i to i64
  %r = add i64 %base, %byte
  ret i64 %r
ones:
  %k = phi i32 [ %i, %ask ], [ %k.next, %on ]
  %left = icmp ult i32 %k, %m
  br i1 %left, label %one, label %end
one:
  %qa = getelementptr i8, ptr %a, i32 %k
  %qb = getelementptr i8, ptr %b, i32 %k
  %u = load i8, ptr %qa
  %v = load i8, ptr %qb
  %is.c = icmp eq i8 %u, %c
  %is.d = icmp eq i8 %v, %d
  %is = and i1 %is.c, %is.d
  br i1 %is, label %here, label %on
on:
  %k.next = add i32 %k, 1
  br label %ones
here:
  %h = zext i32 %k to i64
  ret i64 %h
end:
  ret i64 %n
}
define i64 @Wyve$Bytes_find_in_count_(i8 %c, ptr %a, i64 %n) {
  %r = call i64 @Wyve$Bytes_findBoth_in_and_in_count_(i8 %c, ptr %a, i8 %c, ptr %a, i64 %n)
  ret i64 %r
}
