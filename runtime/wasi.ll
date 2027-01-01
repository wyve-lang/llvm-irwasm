; What a program needs of a C library, on WASI preview 1. Only what is called gets into the file.

@__heap_base = external global i8
@heap_at = global ptr null
@heap_free = global [96 x ptr] zeroinitializer, align 16
@io_piece = global [2 x i32] zeroinitializer, align 16
@io_done = global i32 0

declare void @wasi_proc_exit(i32) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="proc_exit"
declare i32 @wasi_fd_write(i32, ptr, i32, ptr) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="fd_write"
declare i32 @wasi_fd_fdstat_get(i32, ptr) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="fd_fdstat_get"
declare i32 @llvm.wasm.memory.size.i32(i32)
declare i32 @llvm.wasm.memory.grow.i32(i32, i32)
declare i32 @llvm.ctlz.i32(i32, i1)
declare void @llvm.memset.p0.i32(ptr, i8, i32, i1)

define void @irwasm_end(i32 %code) {
  %fine = icmp eq i32 %code, 0
  br i1 %fine, label %done, label %stop
stop:
  call void @wasi_proc_exit(i32 %code)
  unreachable
done:
  ret void
}

define i32 @write(i32 %fd, ptr %from, i32 %n) {
  %whole = ptrtoint ptr %from to i32
  store i32 %whole, ptr @io_piece
  %second = getelementptr i8, ptr @io_piece, i32 4
  store i32 %n, ptr %second
  %e = call i32 @wasi_fd_write(i32 %fd, ptr @io_piece, i32 1, ptr @io_done)
  %fine = icmp eq i32 %e, 0
  %done = load i32, ptr @io_done
  %r = select i1 %fine, i32 %done, i32 -1
  ret i32 %r
}

; a character device that cannot be sought in is a terminal
define i32 @isatty(i32 %fd) {
  %stat = alloca [24 x i8], align 8
  %e = call i32 @wasi_fd_fdstat_get(i32 %fd, ptr %stat)
  %fine = icmp eq i32 %e, 0
  br i1 %fine, label %look, label %no
look:
  %kind = load i8, ptr %stat
  %device = icmp eq i8 %kind, 2
  %p = getelementptr i8, ptr %stat, i32 8
  %rights = load i64, ptr %p
  %seeks = and i64 %rights, 36
  %fixed = icmp eq i64 %seeks, 0
  %both = and i1 %device, %fixed
  %r = zext i1 %both to i32
  ret i32 %r
no:
  ret i32 0
}

; Memory. Up to 1024 bytes there are 64 sizes, and what is given back waits in the list of its size. Larger ones are as long as they have to be, and wait in one
; list in the order of their addresses, where neighbours become one: that is how Almide does it. In front of each piece are 16 bytes: how long it is with
; them, and in one that waits the next. `heap_at` is where nothing was handed out yet; above `heap_high` nothing was ever written, so it has only zeroes.
@heap_large = global [4 x i32] zeroinitializer, align 16

; how long a piece for `n` bytes is, with what is in front of it; `n` is at most 2^30
define i32 @heap_length(i32 %n) alwaysinline {
  %none = icmp eq i32 %n, 0
  %one = zext i1 %none to i32
  %some = add i32 %n, %one
  %more = add i32 %some, 31
  %all = and i32 %more, -16
  ret i32 %all
}
declare i32 @llvm.umax.i32(i32, i32)
declare i32 @llvm.umin.i32(i32, i32)

; Is there memory up to `end`, or can there be? Up to a megabyte more is asked for than is needed, so that it is not asked often.
; Where that is too much, there is next to nothing left anyway
define i1 @heap_reach(i32 %end) {
  %pages = call i32 @llvm.wasm.memory.size.i32(i32 0)
  %less = sub i32 %end, 1
  %last = lshr i32 %less, 16
  %have = icmp ult i32 %last, %pages
  br i1 %have, label %yes, label %grow
grow:
  %need = sub i32 %last, %pages
  %part = lshr i32 %pages, 3
  %more = call i32 @llvm.umin.i32(i32 %part, i32 16)
  %extra = add i32 %more, 1
  %miss = add i32 %need, %extra
  %g = call i32 @llvm.wasm.memory.grow.i32(i32 0, i32 %miss)
  %got = icmp ne i32 %g, -1
  ret i1 %got
yes:
  ret i1 true
}

; where the next piece begins
define ptr @heap_top() alwaysinline {
  %was = load ptr, ptr @heap_at
  %begun = icmp eq ptr %was, null
  %at = select i1 %begun, ptr @__heap_base, ptr %was
  ret ptr %at
}

; `heap_at` goes to `end`
define void @heap_to(i32 %end) {
  %after = inttoptr i32 %end to ptr
  store ptr %after, ptr @heap_at
  %high = load i32, ptr @heap_high
  %most = call i32 @llvm.umax.i32(i32 %high, i32 %end)
  store i32 %most, ptr @heap_high
  ret void
}
@heap_high = global i32 0

; zeroed if `zeroes`; what is new has only zeroes
define ptr @heap_take(i32 %n, i1 %zeroes) {
  %much = icmp ugt i32 %n, 1073741824
  br i1 %much, label %none, label %fits
fits:
  %all = call i32 @heap_length(i32 %n)
  %few = icmp ule i32 %all, 1040
  br i1 %few, label %small, label %large
small:
  %c = lshr i32 %all, 4
  %list = getelementptr [96 x ptr], ptr @heap_free, i32 0, i32 %c
  %first = load ptr, ptr %list
  %empty = icmp eq ptr %first, null
  br i1 %empty, label %new, label %old
old:
  %next = load ptr, ptr %first
  store ptr %next, ptr %list
  br label %used
large:
  ; the first that is long enough
  br label %ask
ask:
  %before = phi ptr [ @heap_large, %large ], [ %q, %on ]
  %q.at = getelementptr i8, ptr %before, i32 4
  %q = load ptr, ptr %q.at
  %end.of = icmp eq ptr %q, null
  br i1 %end.of, label %new, label %see
see:
  %has = load i32, ptr %q
  %enough = icmp uge i32 %has, %all
  br i1 %enough, label %cut, label %on
on:
  br label %ask
cut:
  %q.next.at = getelementptr i8, ptr %q, i32 4
  %q.next = load ptr, ptr %q.next.at
  %left = sub i32 %has, %all
  %worth = icmp ugt i32 %left, 1040
  br i1 %worth, label %two, label %whole
two:
  %rest = getelementptr i8, ptr %q, i32 %all
  store i32 %left, ptr %rest
  %rest.next = getelementptr i8, ptr %rest, i32 4
  store ptr %q.next, ptr %rest.next
  store ptr %rest, ptr %q.at
  store i32 %all, ptr %q
  br label %cut.done
whole:
  store ptr %q.next, ptr %q.at
  br label %cut.done
cut.done:
  %q.piece = getelementptr i8, ptr %q, i32 16
  br label %used
used:
  %p = phi ptr [ %first, %old ], [ %q.piece, %cut.done ]
  br i1 %zeroes, label %clear, label %given
clear:
  call void @llvm.memset.p0.i32(ptr %p, i8 0, i32 %n, i1 false)
  br label %given
given:
  ret ptr %p
new:
  %at = call ptr @heap_top()
  %from = ptrtoint ptr %at to i32
  %end = add i32 %from, %all
  %over = icmp ult i32 %end, %from
  br i1 %over, label %none, label %room
room:
  %got = call i1 @heap_reach(i32 %end)
  br i1 %got, label %take, label %none
take:
  %high = load i32, ptr @heap_high
  call void @heap_to(i32 %end)
  store i32 %all, ptr %at
  %piece = getelementptr i8, ptr %at, i32 16
  ; the last was given back once: what it wrote is still there
  %dirty = icmp ult i32 %from, %high
  %must = and i1 %dirty, %zeroes
  br i1 %must, label %wipe, label %fresh
wipe:
  call void @llvm.memset.p0.i32(ptr %piece, i8 0, i32 %n, i1 false)
  br label %fresh
fresh:
  ret ptr %piece
none:
  ret ptr null
}

; The same where nothing is ever given back: then all there is is new
define ptr @heap_take.only(i32 %n, i1 %zeroes) {
  %much = icmp ugt i32 %n, 1073741824
  br i1 %much, label %none, label %fits
fits:
  %up = add i32 %n, 15
  %all = and i32 %up, -16
  %at = call ptr @heap_top()
  %from = ptrtoint ptr %at to i32
  %end = add i32 %from, %all
  %over = icmp ult i32 %end, %from
  br i1 %over, label %none, label %room
room:
  %got = call i1 @heap_reach(i32 %end)
  br i1 %got, label %take, label %none
take:
  %after = inttoptr i32 %end to ptr
  store ptr %after, ptr @heap_at
  ret ptr %at
none:
  ret ptr null
}

; A large piece of `size` bytes at `b` goes into the list, or, as the last of all, becomes new again.
define void @heap_give(ptr %b, i32 %size.0) {
  %b.n = ptrtoint ptr %b to i32
  br label %ask
ask:
  %p = phi ptr [ @heap_large, %0 ], [ %q, %on ]
  %pp = phi ptr [ null, %0 ], [ %p, %on ]
  %q.at = getelementptr i8, ptr %p, i32 4
  %q = load ptr, ptr %q.at
  %none = icmp eq ptr %q, null
  br i1 %none, label %here, label %see
see:
  %above = icmp ugt ptr %q, %b
  br i1 %above, label %here, label %on
on:
  br label %ask
here:
  %e = add i32 %b.n, %size.0
  %q.n = ptrtoint ptr %q to i32
  %meets = icmp eq i32 %e, %q.n
  br i1 %meets, label %join, label %joined
join:
  %q.size = load i32, ptr %q
  %with = add i32 %size.0, %q.size
  %q.next.at = getelementptr i8, ptr %q, i32 4
  %q.next = load ptr, ptr %q.next.at
  br label %joined
joined:
  %size = phi i32 [ %size.0, %here ], [ %with, %join ]
  %next = phi ptr [ %q, %here ], [ %q.next, %join ]
  %p.size = load i32, ptr %p
  %p.n = ptrtoint ptr %p to i32
  %p.end = add i32 %p.n, %p.size
  %touches = icmp eq i32 %p.end, %b.n
  br i1 %touches, label %back, label %alone
back:
  %more = add i32 %p.size, %size
  br label %put
alone:
  br label %put
put:
  %at = phi ptr [ %p, %back ], [ %b, %alone ]
  %long = phi i32 [ %more, %back ], [ %size, %alone ]
  %from = phi ptr [ %pp, %back ], [ %p, %alone ]
  %from.at = getelementptr i8, ptr %from, i32 4
  %at.n = ptrtoint ptr %at to i32
  %stop = add i32 %at.n, %long
  %top = load i32, ptr @heap_at
  %last = icmp eq i32 %stop, %top
  br i1 %last, label %lower, label %keep
lower:
  store ptr null, ptr %from.at
  store ptr %at, ptr @heap_at
  ret void
keep:
  store i32 %long, ptr %at
  %at.next = getelementptr i8, ptr %at, i32 4
  store ptr %next, ptr %at.next
  store ptr %at, ptr %from.at
  ret void
}

define ptr @malloc(i32 %n) {
  %p = call ptr @heap_take(i32 %n, i1 false)
  ret ptr %p
}

define ptr @calloc(i32 %count, i32 %size) {
  %a = zext i32 %count to i64
  %b = zext i32 %size to i64
  %whole = mul i64 %a, %b
  %much = icmp ugt i64 %whole, 1073741824
  br i1 %much, label %none, label %fits
fits:
  %n = trunc i64 %whole to i32
  %p = call ptr @heap_take(i32 %n, i1 true)
  ret ptr %p
none:
  ret ptr null
}

define void @free(ptr %p) {
  %none = icmp eq ptr %p, null
  br i1 %none, label %done, label %give
give:
  %head = getelementptr i8, ptr %p, i32 -16
  %all = load i32, ptr %head
  %few = icmp ule i32 %all, 1040
  br i1 %few, label %small, label %large
small:
  %c = lshr i32 %all, 4
  %list = getelementptr [96 x ptr], ptr @heap_free, i32 0, i32 %c
  %next = load ptr, ptr %list
  store ptr %next, ptr %p
  store ptr %p, ptr %list
  ret void
large:
  call void @heap_give(ptr %head, i32 %all)
  ret void
done:
  ret void
}

; The same piece if it has the room, without what is more than 1 KB too much. The last of all only gets longer where it is: what grows step by step is not copied, and leaves nothing behind.
define ptr @realloc(ptr %p, i32 %n) {
  %none = icmp eq ptr %p, null
  br i1 %none, label %new, label %old
new:
  %q = call ptr @heap_take(i32 %n, i1 false)
  ret ptr %q
old:
  %head = getelementptr i8, ptr %p, i32 -16
  %all = load i32, ptr %head
  %much = icmp ugt i32 %n, 1073741824
  br i1 %much, label %no, label %fine
fine:
  %want = call i32 @heap_length(i32 %n)
  %fits = icmp ule i32 %want, %all
  br i1 %fits, label %same, label %more
same:
  ; what is left of a large one can be used for something else
  %over = sub i32 %all, %want
  %worth = icmp ugt i32 %over, 1040
  br i1 %worth, label %split, label %keeps
split:
  store i32 %want, ptr %head
  %h.n = ptrtoint ptr %head to i32
  %cut = add i32 %h.n, %want
  %tail = inttoptr i32 %cut to ptr
  call void @heap_give(ptr %tail, i32 %over)
  br label %keeps
keeps:
  ret ptr %p
more:
  %from = ptrtoint ptr %head to i32
  %end = add i32 %from, %all
  %top = load i32, ptr @heap_at
  %is.last = icmp eq i32 %end, %top
  br i1 %is.last, label %last, label %move
last:
  ; A small one moves if there is a place for it. If each only got longer, as one that is made again and again with few bytes and then grows, the list of few
  ; bytes would always be empty, and every time a new one be begun.
  %few = icmp ule i32 %want, 1040
  br i1 %few, label %look, label %longer
look:
  %c = lshr i32 %want, 4
  %list = getelementptr [96 x ptr], ptr @heap_free, i32 0, i32 %c
  %first = load ptr, ptr %list
  %empty = icmp eq ptr %first, null
  br i1 %empty, label %longer, label %move
longer:
  %to = add i32 %from, %want
  %got = call i1 @heap_reach(i32 %to)
  br i1 %got, label %here, label %no
here:
  call void @heap_to(i32 %to)
  store i32 %want, ptr %head
  ret ptr %p
move:
  %r = call ptr @heap_take(i32 %n, i1 false)
  %bad = icmp eq ptr %r, null
  br i1 %bad, label %no, label %copy
copy:
  %had = sub i32 %all, 16
  call void @llvm.memcpy.p0.p0.i32(ptr %r, ptr %p, i32 %had, i1 false)
  call void @free(ptr %p)
  ret ptr %r
no:
  ret ptr null
}
declare void @llvm.memcpy.p0.p0.i32(ptr, ptr, i32, i1)

; `free` cannot take one of these back: Wyve keeps what it gets here. It comes from what was given back, if there is a place with enough room
define i32 @posix_memalign(ptr %out, i32 %align, i32 %n) {
  %less = sub i32 %align, 1
  %mask = xor i32 %less, -1
  %round = add i32 %n, 15
  %whole = and i32 %round, -16
  br label %ask
ask:
  %p = phi ptr [ @heap_large, %0 ], [ %q, %on ]
  %q.at = getelementptr i8, ptr %p, i32 4
  %q = load ptr, ptr %q.at
  %none = icmp eq ptr %q, null
  br i1 %none, label %new, label %see
see:
  %q.n = ptrtoint ptr %q to i32
  %has = load i32, ptr %q
  %q.end = add i32 %q.n, %has
  %q.up = add i32 %q.n, %less
  %q.start = and i32 %q.up, %mask
  %q.to = add i32 %q.start, %whole
  %fits = icmp ule i32 %q.to, %q.end
  br i1 %fits, label %cut, label %on
on:
  br label %ask
cut:
  %q.next.at = getelementptr i8, ptr %q, i32 4
  %q.next = load ptr, ptr %q.next.at
  store ptr %q.next, ptr %q.at
  br label %sides
new:
  %at = call ptr @heap_top()
  %from = ptrtoint ptr %at to i32
  %up = add i32 %from, %less
  %start = and i32 %up, %mask
  %to = add i32 %start, %whole
  %over = icmp ult i32 %to, %from
  br i1 %over, label %no, label %reach
reach:
  %got = call i1 @heap_reach(i32 %to)
  br i1 %got, label %top, label %no
top:
  call void @heap_to(i32 %to)
  br label %sides
sides:
  ; what lies before and behind it can be used for something else
  %b = phi i32 [ %q.n, %cut ], [ %from, %top ]
  %s = phi i32 [ %q.start, %cut ], [ %start, %top ]
  %e = phi i32 [ %q.to, %cut ], [ %to, %top ]
  %z = phi i32 [ %q.end, %cut ], [ %to, %top ]
  call void @heap_side(i32 %b, i32 %s)
  call void @heap_side(i32 %e, i32 %z)
  store i32 %s, ptr %out
  ret i32 0
no:
  ret i32 12
}
define void @heap_side(i32 %a, i32 %b) {
  %size = sub i32 %b, %a
  %worth = icmp ugt i32 %size, 1040
  br i1 %worth, label %give, label %done
give:
  %p = inttoptr i32 %a to ptr
  call void @heap_give(ptr %p, i32 %size)
  br label %done
done:
  ret void
}

define i32 @strlen(ptr %s) {
  br label %next
next:
  %i = phi i32 [ 0, %0 ], [ %j, %next ]
  %p = getelementptr i8, ptr %s, i32 %i
  %b = load i8, ptr %p
  %j = add i32 %i, 1
  %end = icmp eq i8 %b, 0
  br i1 %end, label %done, label %next
done:
  ret i32 %i
}

define i32 @memcmp(ptr %a, ptr %b, i32 %n) {
  br label %ask
ask:
  %i = phi i32 [ 0, %0 ], [ %j, %same ]
  %more = icmp ult i32 %i, %n
  br i1 %more, label %one, label %equal
one:
  %pa = getelementptr i8, ptr %a, i32 %i
  %pb = getelementptr i8, ptr %b, i32 %i
  %x = load i8, ptr %pa
  %y = load i8, ptr %pb
  %is = icmp eq i8 %x, %y
  br i1 %is, label %same, label %other
same:
  %j = add i32 %i, 1
  br label %ask
other:
  %u = zext i8 %x to i32
  %v = zext i8 %y to i32
  %d = sub i32 %u, %v
  ret i32 %d
equal:
  ret i32 0
}

; What the program is called with. `_start` takes it from here if `main` wants it.
@irwasm_argc = global i32 0
@irwasm_size = global i32 0
declare i32 @wasi_args_sizes_get(ptr, ptr) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="args_sizes_get"
declare i32 @wasi_args_get(ptr, ptr) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="args_get"
define ptr @irwasm_arguments() {
  %e = call i32 @wasi_args_sizes_get(ptr @irwasm_argc, ptr @irwasm_size)
  %count = load i32, ptr @irwasm_argc
  %places = shl i32 %count, 2
  %rows = add i32 %places, 4
  %size = load i32, ptr @irwasm_size
  %all = add i32 %rows, %size
  %p = call ptr @heap_take(i32 %all, i1 true)
  %bad = icmp eq ptr %p, null
  br i1 %bad, label %none, label %fine
fine:
  %text = getelementptr i8, ptr %p, i32 %rows
  %f = call i32 @wasi_args_get(ptr %p, ptr %text)
  ret ptr %p
none:
  store i32 0, ptr @irwasm_argc
  ret ptr null
}
