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

; where two differ, or `n`. The last eight bytes, or the last four, are looked at once more with what is in front of them, so that none are left over
define i64 @irwasm_difference(ptr %a, ptr %b, i64 %n) {
  %m = trunc i64 %n to i32
  %long = icmp uge i32 %m, 8
  br i1 %long, label %start, label %short
start:
  %end8 = sub i32 %m, 8
  br label %eight
eight:
  %i = phi i32 [ 0, %start ], [ %i.next, %same ]
  %pa = getelementptr i8, ptr %a, i32 %i
  %pb = getelementptr i8, ptr %b, i32 %i
  %x = load i64, ptr %pa, align 1
  %y = load i64, ptr %pb, align 1
  %d = xor i64 %x, %y
  %equal = icmp eq i64 %d, 0
  br i1 %equal, label %on8, label %found
on8:
  %over = icmp uge i32 %i, %end8
  br i1 %over, label %end, label %same
same:
  %j = add i32 %i, 8
  %i.next = call i32 @llvm.umin.i32(i32 %j, i32 %end8)
  br label %eight
found:
  %bit = call i64 @llvm.cttz.i64(i64 %d, i1 true)
  %byte = lshr i64 %bit, 3
  %base = zext i32 %i to i64
  %r = add i64 %base, %byte
  ret i64 %r
short:
  %some = icmp uge i32 %m, 4
  br i1 %some, label %four, label %ones
four:
  %x1 = load i32, ptr %a, align 1
  %y1 = load i32, ptr %b, align 1
  %d1 = xor i32 %x1, %y1
  %end4 = sub i32 %m, 4
  %qa = getelementptr i8, ptr %a, i32 %end4
  %qb = getelementptr i8, ptr %b, i32 %end4
  %x2 = load i32, ptr %qa, align 1
  %y2 = load i32, ptr %qb, align 1
  %d2 = xor i32 %x2, %y2
  %none = or i32 %d1, %d2
  %alike = icmp eq i32 %none, 0
  br i1 %alike, label %end, label %where
where:
  %first = icmp ne i32 %d1, 0
  %dd = select i1 %first, i32 %d1, i32 %d2
  %from = select i1 %first, i32 0, i32 %end4
  %dz = zext i32 %dd to i64
  %bit4 = call i64 @llvm.cttz.i64(i64 %dz, i1 true)
  %byte4 = lshr i64 %bit4, 3
  %base4 = zext i32 %from to i64
  %r4 = add i64 %base4, %byte4
  ret i64 %r4
ones:
  %k = phi i32 [ 0, %short ], [ %k.next, %on ]
  %left = icmp ult i32 %k, %m
  br i1 %left, label %one, label %end
one:
  %ra = getelementptr i8, ptr %a, i32 %k
  %rb = getelementptr i8, ptr %b, i32 %k
  %u = load i8, ptr %ra
  %v = load i8, ptr %rb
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
declare i32 @llvm.umin.i32(i32, i32)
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

; One digit after the other, from the last on, as Almide does it. Wyve's own takes two at a time from a table of 200 bytes. It gives the place of the first.
declare void @llvm.trap()
define i64 @Wyve$Output_spell_size_digits_minus_(ptr %text, i64 %size, i64 %value, i1 zeroext %minus) {
  %last = trunc i64 %size to i32
  br label %next
next:
  %at = phi i32 [ %last, %0 ], [ %to, %put ]
  %rest = phi i64 [ %value, %0 ], [ %less, %put ]
  %full = icmp eq i32 %at, 0
  br i1 %full, label %trap, label %put
put:
  %to = sub i32 %at, 1
  %p = getelementptr i8, ptr %text, i32 %to
  %less = udiv i64 %rest, 10
  %ten = mul i64 %less, 10
  %digit = sub i64 %rest, %ten
  %d = trunc i64 %digit to i8
  %c = or i8 %d, 48
  store i8 %c, ptr %p
  %more = icmp ne i64 %less, 0
  br i1 %more, label %next, label %sign
sign:
  br i1 %minus, label %one, label %plain
one:
  %none = icmp eq i32 %to, 0
  br i1 %none, label %trap, label %dash
dash:
  %b = sub i32 %to, 1
  %q = getelementptr i8, ptr %text, i32 %b
  store i8 45, ptr %q
  %rb = zext i32 %b to i64
  ret i64 %rb
plain:
  %r = zext i32 %to to i64
  ret i64 %r
trap:
  call void @llvm.trap()
  unreachable
}

; The engine has a way to copy, also for a few bytes
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1)
; stands in for wyve_out_copy 632824951
define void @wyve_out_copy(ptr %to, ptr %from, i64 %n) alwaysinline {
  call void @llvm.memcpy.p0.p0.i64(ptr %to, ptr %from, i64 %n, i1 false)
  ret void
}

; A whole number at the start of a text: blanks, a sign, and digits up to the first that is none. One that does not fit is the largest or the smallest.
define i64 @WYVString_1added__longLongValue(ptr %text, i64 %length) {
  %n = trunc i64 %length to i32
  br label %blank
blank:
  %i = phi i32 [ 0, %0 ], [ %i.next, %skip ]
  %more = icmp ult i32 %i, %n
  br i1 %more, label %look, label %zero
look:
  %p = getelementptr i8, ptr %text, i32 %i
  %b = load i8, ptr %p
  %c = zext i8 %b to i32
  %space = icmp eq i32 %c, 32
  %tab = sub i32 %c, 9
  %control = icmp ult i32 %tab, 5
  %is = or i1 %space, %control
  br i1 %is, label %skip, label %sign
skip:
  %i.next = add i32 %i, 1
  br label %blank
sign:
  %minus = icmp eq i32 %c, 45
  %plus = icmp eq i32 %c, 43
  %signed = or i1 %minus, %plus
  %one = zext i1 %signed to i32
  %from = add i32 %i, %one
  br label %digit
digit:
  ; below 0 all the way: there is one more number on that side
  %k = phi i32 [ %from, %sign ], [ %k.next, %on ]
  %sum = phi i64 [ 0, %sign ], [ %with, %on ]
  %left = icmp ult i32 %k, %n
  br i1 %left, label %read, label %end
read:
  %q = getelementptr i8, ptr %text, i32 %k
  %x = load i8, ptr %q
  %y = zext i8 %x to i32
  %d = sub i32 %y, 48
  %ok = icmp ult i32 %d, 10
  br i1 %ok, label %take, label %end
take:
  %m = call {i64, i1} @llvm.smul.with.overflow.i64(i64 %sum, i64 10)
  %over = extractvalue {i64, i1} %m, 1
  br i1 %over, label %far, label %fine
fine:
  %ten = extractvalue {i64, i1} %m, 0
  %e = zext i32 %d to i64
  %s = call {i64, i1} @llvm.ssub.with.overflow.i64(i64 %ten, i64 %e)
  %under = extractvalue {i64, i1} %s, 1
  br i1 %under, label %far, label %on
on:
  %with = extractvalue {i64, i1} %s, 0
  %k.next = add i32 %k, 1
  br label %digit
end:
  br i1 %minus, label %give, label %turn
give:
  ret i64 %sum
turn:
  %least = icmp eq i64 %sum, -9223372036854775808
  br i1 %least, label %far, label %opposite
opposite:
  %o = sub i64 0, %sum
  ret i64 %o
far:
  %f = select i1 %minus, i64 -9223372036854775808, i64 9223372036854775807
  ret i64 %f
zero:
  ret i64 0
}
declare {i64, i1} @llvm.ssub.with.overflow.i64(i64, i64)

; A whole number of either sign. How far it is from 0 always fits into 64 bits without a sign, also for the least one
define i64 @Wyve$Output_spell_size_integer_(ptr %text, i64 %size, i64 %value) {
  %minus = icmp slt i64 %value, 0
  %other = sub i64 0, %value
  %far = select i1 %minus, i64 %other, i64 %value
  %from = call i64 @Wyve$Output_spell_size_digits_minus_(ptr %text, i64 %size, i64 %far, i1 zeroext %minus)
  ret i64 %from
}

; No text in this memory is longer than 32 bits say
define i64 @wyve_wasi_write(i32 %fd, ptr %from, i64 %n) alwaysinline {
  %n32 = trunc i64 %n to i32
  %r = call i32 @write(i32 %fd, ptr %from, i32 %n32)
  %r64 = sext i32 %r to i64
  ret i64 %r64
}

; Text goes to what is collected; where that is full, or nothing is collected, what is there is written first
define void @Wyve$Output_print_(ptr %text, i64 %n) {
  %used = load i64, ptr @wyve_out_used
  %then = add i64 %used, %n
  %fits = icmp ule i64 %then, 65536
  br i1 %fits, label %add, label %full
full:
  call void @wyve_out_flush()
  %used2 = load i64, ptr @wyve_out_used
  %then2 = add i64 %used2, %n
  %fits2 = icmp ule i64 %then2, 65536
  br i1 %fits2, label %add, label %now
now:
  call void @wyve_out_write(ptr %text, i64 %n)
  ret void
add:
  %at = phi i64 [ %used, %0 ], [ %used2, %full ]
  %end = phi i64 [ %then, %0 ], [ %then2, %full ]
  %to = getelementptr inbounds i8, ptr @wyve_out, i64 %at
  call void @llvm.memcpy.p0.p0.i64(ptr %to, ptr %text, i64 %n, i1 false)
  store i64 %end, ptr @wyve_out_used
  ret void
}

; A chunk where no pool is ever closed: none is left over from an earlier one
; stands in for wyve_pool_get 766213769
define ptr @wyve_pool_get.only(i64 %size, i64 %least) {
  %most = call ptr @wyve_wasi_calloc(i64 1, i64 %size)
  %none = icmp eq ptr %most, null
  br i1 %none, label %fewer, label %fill
fewer:
  %few = call ptr @wyve_wasi_calloc(i64 1, i64 %least)
  %empty = icmp eq ptr %few, null
  br i1 %empty, label %trap, label %fill
fill:
  %c = phi ptr [ %most, %0 ], [ %few, %fewer ]
  %got = phi i64 [ %size, %0 ], [ %least, %fewer ]
  %c.end = getelementptr i8, ptr %c, i64 8
  %e = getelementptr i8, ptr %c, i64 %got
  store ptr %e, ptr %c.end
  %c.high = getelementptr i8, ptr %c, i64 16
  %at = getelementptr i8, ptr %c, i64 32
  store ptr %at, ptr %c.high
  ret ptr %c
trap:
  call void @wyve_stop()
  unreachable
}

; A loop that fills a list from outside gives back what its rounds made once enough of it has come together. Wyve's own waits for 4 MB the first time, as new memory costs time
; on other machines. Here 1 MB is enough: it was not slower, and programs are small.
; stands in for wyve_pool_full 208835337
define ptr @wyve_pool_full({ptr, ptr} %m, i64 %moves) noinline cold {
  %s = call ptr @llvm.threadlocal.address.p0(ptr @wyve_pool)
  %cur = load ptr, ptr %s
  %newest = getelementptr i8, ptr %s, i32 8
  %c = load ptr, ptr %newest
  %was = extractvalue {ptr, ptr} %m, 0
  %chunk = extractvalue {ptr, ptr} %m, 1
  %d = call ptr @llvm.threadlocal.address.p0(ptr @wyve_pool_due)
  %due = load i1, ptr %d
  store i1 false, ptr %d
  %none = icmp eq ptr %chunk, null
  br i1 %none, label %skip, label %count
count:
  br label %each
each:
  %q = phi ptr [ %c, %count ], [ %before, %more ]
  %until = phi ptr [ %cur, %count ], [ %b.end, %more ]
  %sum = phi i64 [ 0, %count ], [ %sum.1, %more ]
  %u = ptrtoint ptr %until to i64
  %is = icmp eq ptr %q, %chunk
  br i1 %is, label %first, label %more
more:
  %q.a = ptrtoint ptr %q to i64
  %in = sub i64 %u, %q.a
  %sum.1 = add i64 %sum, %in
  %before = load ptr, ptr %q
  %b.end.p = getelementptr i8, ptr %before, i64 8
  %b.end = load ptr, ptr %b.end.p
  br label %each
first:
  %w = ptrtoint ptr %was to i64
  %rest = sub i64 %u, %w
  %all = add i64 %sum, %rest
  %four = shl i64 %moves, 2
  %little = icmp uge i64 %all, %four
  %c.end.p = getelementptr i8, ptr %c, i64 8
  %c.end = load ptr, ptr %c.end.p
  %c.a = ptrtoint ptr %c to i64
  %c.b = ptrtoint ptr %c.end to i64
  %size = sub i64 %c.b, %c.a
  %large = icmp uge i64 %size, 524288
  %least = select i1 %large, i64 262144, i64 1048576
  %much = icmp ugt i64 %all, %least
  %enough = or i1 %much, %due
  %other = icmp ne ptr %c, %chunk
  %anew.0 = and i1 %large, %other
  %anew = and i1 %anew.0, %enough
  br i1 %anew, label %skip, label %ask
skip:
  ret ptr inttoptr (i64 1 to ptr)
ask:
  br i1 %enough, label %which, label %no
which:
  br i1 %little, label %yes, label %skip
yes:
  ret ptr null
no:
  %start = getelementptr i8, ptr %c, i64 32
  ret ptr %start
}

; Dictionaries look at eight slots at a time, of four bytes each. A slot is compared with the lower half of `w`, bit by bit. What is left of those where that is no more than
; the upper half of `w`, put together; and 2^32 if the last of the eight is free
; stands in for wyve_eight 356303840
define i64 @wyve_eight(ptr %s, i64 %w) {
  %h = trunc i64 %w to i32
  %upper = lshr i64 %w, 32
  %most = trunc i64 %upper to i32
  br label %each
each:
  %k = phi i32 [ 0, %0 ], [ %k.next, %each ]
  %r = phi i32 [ 0, %0 ], [ %r.next, %each ]
  %at = getelementptr i8, ptr %s, i32 %k
  %v = load i32, ptr %at, align 4
  %far = xor i32 %v, %h
  %is = icmp ule i32 %far, %most
  %some = select i1 %is, i32 %far, i32 0
  %r.next = or i32 %r, %some
  %k.next = add i32 %k, 4
  %more = icmp ult i32 %k.next, 32
  br i1 %more, label %each, label %end
end:
  %free = icmp eq i32 %v, 0
  %last = select i1 %free, i64 4294967296, i64 0
  %found = zext i32 %r.next to i64
  %all = or i64 %found, %last
  ret i64 %all
}
; How many of the eight are taken
; stands in for wyve_eight_taken 349475843
define i64 @wyve_eight_taken(ptr %s) {
  br label %each
each:
  %k = phi i32 [ 0, %0 ], [ %k.next, %each ]
  %c = phi i64 [ 0, %0 ], [ %c.next, %each ]
  %at = getelementptr i8, ptr %s, i32 %k
  %n = load i32, ptr %at, align 4
  %is = icmp ne i32 %n, 0
  %one = zext i1 %is to i64
  %c.next = add i64 %c, %one
  %k.next = add i32 %k, 4
  %more = icmp ult i32 %k.next, 32
  br i1 %more, label %each, label %end
end:
  ret i64 %c.next
}

; -1, 0 or 1 for two texts of the same length, by the first byte that differs
define i32 @Wyve$String__orderBefore_(ptr %a, i64 %n, ptr %b, i64 %m) {
  %alike = icmp eq i64 %n, %m
  br i1 %alike, label %look, label %same
look:
  %i = call i64 @irwasm_difference(ptr %a, ptr %b, i64 %n)
  %in = icmp ult i64 %i, %n
  br i1 %in, label %differ, label %same
differ:
  %k = trunc i64 %i to i32
  %pa = getelementptr i8, ptr %a, i32 %k
  %pb = getelementptr i8, ptr %b, i32 %k
  %u = load i8, ptr %pa
  %v = load i8, ptr %pb
  %less = icmp ult i8 %u, %v
  %r = select i1 %less, i32 -1, i32 1
  ret i32 %r
same:
  ret i32 0
}
; The first eight bytes, which have to be there
define i64 @Wyve$String__eightByBytes(ptr %a, i64 %n) {
  %few = icmp ult i64 %n, 8
  br i1 %few, label %stop, label %fine
fine:
  %r = load i64, ptr %a, align 1
  ret i64 %r
stop:
  call void @wyve_stop()
  unreachable
}

; A list that is full gets twice the room, as on other machines; a large one a fourth more, as what is not used stays taken here
; stands in for Wyve$Heap_grow_size_ 748932788
define void @Wyve$Heap_grow_size_(i64 %object, i64 %size) nounwind noinline cold {
  %o = inttoptr i64 %object to ptr
  %p.all = getelementptr i64, ptr %o, i64 1
  %p.room = getelementptr i64, ptr %o, i64 3
  %all = load ptr, ptr %p.all
  %room = load i64, ptr %p.room
  %double = shl i64 %room, 1
  %fourth = lshr i64 %room, 2
  %some = add i64 %room, %fourth
  %had = mul i64 %room, %size
  %large = icmp ugt i64 %had, 262143
  %twice = select i1 %large, i64 %some, i64 %double
  ; 32 bytes at first, or four: short lists of small numbers would be moved again and again
  %fit = udiv i64 32, %size
  %least = call i64 @llvm.umax.i64(i64 %fit, i64 4)
  %more = call i64 @llvm.umax.i64(i64 %twice, i64 %least)
  %bytes = mul i64 %more, %size
  %new = call ptr @wyve_wasi_realloc(ptr %all, i64 %bytes)
  %no = icmp eq ptr %new, null
  br i1 %no, label %trap, label %fine
fine:
  store ptr %new, ptr %p.all
  store i64 %more, ptr %p.room
  ret void
trap:
  call void @wyve_stop()
  unreachable
}

; Objects are small, and the engine calls a function of its own to fill or copy any number of bytes that it does not know before: eight at a time are quicker.
; stands in for wyve_heap_clear 831971664
define void @wyve_heap_clear(ptr %p, i64 %n) alwaysinline {
  %last = trunc i64 %n to i32
  br label %each
each:
  %i = phi i32 [ 0, %0 ], [ %next, %each ]
  %at = getelementptr i8, ptr %p, i32 %i
  store i64 0, ptr %at, align 1
  %next = add i32 %i, 8
  %more = icmp ult i32 %next, %last
  br i1 %more, label %each, label %done
done:
  ret void
}

; stands in for Wyve$Heap_put_at_ 284644922
define void @Wyve$Heap_put_at_(ptr %from, i64 %n, i64 %address) alwaysinline {
  %a = trunc i64 %address to i32
  %to = inttoptr i32 %a to ptr
  call void @irwasm_few(ptr %to, ptr %from, i64 %n)
  ret void
}
; stands in for Wyve$Heap_copy_to_count_ 245330738
define void @Wyve$Heap_copy_to_count_(i64 %from, i64 %to, i64 %n) alwaysinline {
  %a = trunc i64 %from to i32
  %b = trunc i64 %to to i32
  %x = inttoptr i32 %a to ptr
  %y = inttoptr i32 %b to ptr
  call void @irwasm_few(ptr %y, ptr %x, i64 %n)
  ret void
}
; from 8 to 64 bytes: eight at a time, and the last eight once more
define void @irwasm_few(ptr %to, ptr %from, i64 %n64) {
  %n = trunc i64 %n64 to i32
  %short = sub i32 %n, 8
  %other = icmp ugt i32 %short, 56
  br i1 %other, label %any, label %each
any:
  call void @llvm.memcpy.p0.p0.i64(ptr %to, ptr %from, i64 %n64, i1 false)
  ret void
each:
  %i = phi i32 [ 0, %0 ], [ %next, %each ]
  %a = getelementptr i8, ptr %from, i32 %i
  %b = getelementptr i8, ptr %to, i32 %i
  %v = load i64, ptr %a, align 1
  store i64 %v, ptr %b, align 1
  %next = add i32 %i, 8
  %more = icmp ult i32 %next, %short
  br i1 %more, label %each, label %last
last:
  %y = getelementptr i8, ptr %from, i32 %short
  %z = getelementptr i8, ptr %to, i32 %short
  %w = load i64, ptr %y, align 1
  store i64 %w, ptr %z, align 1
  ret void
}
