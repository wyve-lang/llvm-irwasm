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

; What went wrong last, as C has it: 0 if nothing did
@errno = global i32 0
define i32 @io_result(i32 %e) {
  %fine = icmp eq i32 %e, 0
  br i1 %fine, label %good, label %bad
good:
  ret i32 0
bad:
  store i32 %e, ptr @errno
  ret i32 -1
}

; The clock. Which one is asked for stands where `%clock` leads to
@_CLOCK_REALTIME = constant i32 0
@_CLOCK_MONOTONIC = constant i32 1
declare i32 @wasi_clock_time_get(i32, i64, ptr) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="clock_time_get"
define i32 @clock_gettime(ptr %clock, ptr %out) {
  %now = alloca i64
  %id = load i32, ptr %clock
  %e = call i32 @wasi_clock_time_get(i32 %id, i64 1, ptr %now)
  %r = call i32 @io_result(i32 %e)
  %n = load i64, ptr %now
  %s = udiv i64 %n, 1000000000
  %m = urem i64 %n, 1000000000
  store i64 %s, ptr %out
  %p = getelementptr i8, ptr %out, i32 8
  %m32 = trunc i64 %m to i32
  store i32 %m32, ptr %p
  ret i32 %r
}

; Files. A program only sees the folders that it was given: each has a name, and a path is looked up in the one whose name is the longest that it begins with.
declare i32 @wasi_fd_prestat_get(i32, ptr) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="fd_prestat_get"
declare i32 @wasi_fd_prestat_dir_name(i32, ptr, i32) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="fd_prestat_dir_name"
declare i32 @wasi_path_open(i32, i32, ptr, i32, i32, i64, i64, i32, ptr) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="path_open"
declare i32 @wasi_path_filestat_get(i32, i32, ptr, i32, ptr) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="path_filestat_get"
declare i32 @wasi_path_create_directory(i32, ptr, i32) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="path_create_directory"
declare i32 @wasi_path_remove_directory(i32, ptr, i32) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="path_remove_directory"
declare i32 @wasi_path_unlink_file(i32, ptr, i32) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="path_unlink_file"
declare i32 @wasi_path_rename(i32, ptr, i32, i32, ptr, i32) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="path_rename"
declare i32 @wasi_fd_close(i32) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="fd_close"
declare i32 @wasi_fd_seek(i32, i64, i32, ptr) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="fd_seek"
declare i32 @wasi_fd_read(i32, ptr, i32, ptr) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="fd_read"
declare i32 @wasi_fd_readdir(i32, ptr, i32, i64, ptr) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="fd_readdir"
declare i32 @wasi_environ_sizes_get(ptr, ptr) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="environ_sizes_get"
declare i32 @wasi_environ_get(ptr, ptr) "wasm-import-module"="wasi_snapshot_preview1" "wasm-import-name"="environ_get"
@path_here = constant [2 x i8] c".\00"

; `p` behind all `/` at its beginning
define ptr @path_bare(ptr %p) {
  br label %look
look:
  %at = phi ptr [ %p, %0 ], [ %next, %skip ]
  %c = load i8, ptr %at
  %is = icmp eq i8 %c, 47
  br i1 %is, label %skip, label %done
skip:
  %next = getelementptr i8, ptr %at, i32 1
  br label %look
done:
  ret ptr %at
}

; The folder that `path` is in, or -1; what of it is inside of that goes into `rest`
define i32 @path_find(ptr %path, ptr %rest) {
start:
  %stat = alloca [8 x i8], align 8
  %name = alloca [4096 x i8], align 8
  %p = call ptr @path_bare(ptr %path)
  br label %folder
folder:
  %fd = phi i32 [ 3, %start ], [ %fd.next, %other ]
  %best = phi i32 [ -1, %start ], [ %best.next, %other ]
  %most = phi i32 [ 0, %start ], [ %most.next, %other ]
  %e = call i32 @wasi_fd_prestat_get(i32 %fd, ptr %stat)
  %there = icmp eq i32 %e, 0
  br i1 %there, label %read, label %done
read:
  %stat4 = getelementptr i8, ptr %stat, i32 4
  %size = load i32, ptr %stat4
  %fits = icmp ult i32 %size, 4096
  br i1 %fits, label %take, label %other
take:
  %e2 = call i32 @wasi_fd_prestat_dir_name(i32 %fd, ptr %name, i32 %size)
  %end = getelementptr i8, ptr %name, i32 %size
  store i8 0, ptr %end
  br label %front
; `/` and `./` in front of the name do not count, and neither does a name that is only `.`
front:
  %n = phi ptr [ %name, %take ], [ %n1, %slash ], [ %n2, %dot ]
  %c0 = load i8, ptr %n
  %n1 = getelementptr i8, ptr %n, i32 1
  %is.slash = icmp eq i8 %c0, 47
  br i1 %is.slash, label %slash, label %maybe
slash:
  br label %front
maybe:
  %is.dot = icmp eq i8 %c0, 46
  br i1 %is.dot, label %second, label %back
second:
  %c1 = load i8, ptr %n1
  %n2 = getelementptr i8, ptr %n, i32 2
  %dot.slash = icmp eq i8 %c1, 47
  br i1 %dot.slash, label %dot, label %alone
dot:
  br label %front
alone:
  %ends = icmp eq i8 %c1, 0
  %n3 = select i1 %ends, ptr %n1, ptr %n
  br label %back
; nor does a `/` at its end
back:
  %from = phi ptr [ %n, %maybe ], [ %n3, %alone ]
  %from.i = ptrtoint ptr %from to i32
  %end.i = ptrtoint ptr %end to i32
  %long = sub i32 %end.i, %from.i
  br label %trim
trim:
  %len = phi i32 [ %long, %back ], [ %less, %shorter ]
  %any = icmp ne i32 %len, 0
  br i1 %any, label %last, label %same
last:
  %less = sub i32 %len, 1
  %at.last = getelementptr i8, ptr %from, i32 %less
  %c.last = load i8, ptr %at.last
  %is.last = icmp eq i8 %c.last, 47
  br i1 %is.last, label %shorter, label %same
shorter:
  br label %trim
; does the path begin with it?
same:
  br label %step
step:
  %i = phi i32 [ 0, %same ], [ %i.next, %more ]
  %over = icmp eq i32 %i, %len
  %a.at = getelementptr i8, ptr %p, i32 %i
  %a = load i8, ptr %a.at
  br i1 %over, label %whole, label %compare
compare:
  %b.at = getelementptr i8, ptr %from, i32 %i
  %b = load i8, ptr %b.at
  %eq = icmp eq i8 %a, %b
  br i1 %eq, label %more, label %other
more:
  %i.next = add i32 %i, 1
  br label %step
whole:
  %none = icmp eq i32 %len, 0
  %a.slash = icmp eq i8 %a, 47
  %a.end = icmp eq i8 %a, 0
  %w1 = or i1 %none, %a.slash
  %is.in = or i1 %w1, %a.end
  %longer = icmp uge i32 %len, %most
  %is.better = and i1 %is.in, %longer
  %best.now = select i1 %is.better, i32 %fd, i32 %best
  %most.now = select i1 %is.better, i32 %len, i32 %most
  br label %other
other:
  %best.next = phi i32 [ %best, %read ], [ %best, %compare ], [ %best.now, %whole ]
  %most.next = phi i32 [ %most, %read ], [ %most, %compare ], [ %most.now, %whole ]
  %fd.next = add i32 %fd, 1
  br label %folder
done:
  %in = getelementptr i8, ptr %p, i32 %most
  %bare = call ptr @path_bare(ptr %in)
  %c = load i8, ptr %bare
  %is.none = icmp eq i8 %c, 0
  %r = select i1 %is.none, ptr @path_here, ptr %bare
  store ptr %r, ptr %rest
  %lost = icmp eq i32 %best, -1
  br i1 %lost, label %bad, label %good
bad:
  store i32 76, ptr @errno
  ret i32 -1
good:
  ret i32 %best
}

; The flags are those of wasi-libc: what is asked of the file in the lower 12 bits, how it is opened in the next 12, and above that whether to read and to write
define i32 @open(ptr %path, i32 %flags, ptr %more) {
  %rest = alloca ptr
  %fd = alloca i32
  %stat = alloca [24 x i8], align 8
  %dir = call i32 @path_find(ptr %path, ptr %rest)
  %lost = icmp eq i32 %dir, -1
  br i1 %lost, label %none, label %found
found:
  %in = load ptr, ptr %rest
  %len = call i32 @strlen(ptr %in)
  %s = call i32 @wasi_fd_fdstat_get(i32 %dir, ptr %stat)
  %rights.at = getelementptr i8, ptr %stat, i32 16
  %all = load i64, ptr %rights.at
  %reads = and i32 %flags, 67108864
  %no.read = icmp eq i32 %reads, 0
  %r1 = select i1 %no.read, i64 0, i64 16386
  %writes = and i32 %flags, 268435456
  %no.write = icmp eq i32 %writes, 0
  %r2 = select i1 %no.write, i64 0, i64 4194625
  %some = or i64 %r1, %r2
  %wants = or i64 %some, -4211012
  %rights = and i64 %wants, %all
  %how = and i32 %flags, 4095
  %opening = lshr i32 %flags, 12
  %o = and i32 %opening, 4095
  %stay = and i32 %flags, 16777216
  %follow = icmp eq i32 %stay, 0
  %f = zext i1 %follow to i32
  %e = call i32 @wasi_path_open(i32 %dir, i32 %f, ptr %in, i32 %len, i32 %o, i64 %rights, i64 %all, i32 %how, ptr %fd)
  %r = call i32 @io_result(i32 %e)
  %bad = icmp ne i32 %r, 0
  %new = load i32, ptr %fd
  br i1 %bad, label %none, label %good
good:
  ret i32 %new
none:
  ret i32 -1
}
define i32 @creat(ptr %path, i32 %mode) {
  %r = call i32 @open(ptr %path, i32 268472320, ptr null)
  ret i32 %r
}
define i32 @close(i32 %fd) {
  %e = call i32 @wasi_fd_close(i32 %fd)
  %r = call i32 @io_result(i32 %e)
  ret i32 %r
}
define i64 @lseek(i32 %fd, i64 %by, i32 %from) {
  %at = alloca i64
  %e = call i32 @wasi_fd_seek(i32 %fd, i64 %by, i32 %from, ptr %at)
  %r = call i32 @io_result(i32 %e)
  %bad = icmp ne i32 %r, 0
  %n = load i64, ptr %at
  %all = select i1 %bad, i64 -1, i64 %n
  ret i64 %all
}
define i32 @read(i32 %fd, ptr %to, i32 %n) {
  %whole = ptrtoint ptr %to to i32
  store i32 %whole, ptr @io_piece
  %second = getelementptr i8, ptr @io_piece, i32 4
  store i32 %n, ptr %second
  %e = call i32 @wasi_fd_read(i32 %fd, ptr @io_piece, i32 1, ptr @io_done)
  %r = call i32 @io_result(i32 %e)
  %bad = icmp ne i32 %r, 0
  %done = load i32, ptr @io_done
  %all = select i1 %bad, i32 -1, i32 %done
  ret i32 %all
}

; Is it there? What may be done with it is only known when it is opened
define i32 @access(ptr %path, i32 %how) {
  %rest = alloca ptr
  %stat = alloca [64 x i8], align 8
  %dir = call i32 @path_find(ptr %path, ptr %rest)
  %lost = icmp eq i32 %dir, -1
  br i1 %lost, label %none, label %found
found:
  %in = load ptr, ptr %rest
  %len = call i32 @strlen(ptr %in)
  %e = call i32 @wasi_path_filestat_get(i32 %dir, i32 1, ptr %in, i32 %len, ptr %stat)
  %r = call i32 @io_result(i32 %e)
  ret i32 %r
none:
  ret i32 -1
}
define i32 @mkdir(ptr %path, i32 %mode) {
  %rest = alloca ptr
  %dir = call i32 @path_find(ptr %path, ptr %rest)
  %lost = icmp eq i32 %dir, -1
  br i1 %lost, label %none, label %found
found:
  %in = load ptr, ptr %rest
  %len = call i32 @strlen(ptr %in)
  %e = call i32 @wasi_path_create_directory(i32 %dir, ptr %in, i32 %len)
  %r = call i32 @io_result(i32 %e)
  ret i32 %r
none:
  ret i32 -1
}
define i32 @rmdir(ptr %path) {
  %rest = alloca ptr
  %dir = call i32 @path_find(ptr %path, ptr %rest)
  %lost = icmp eq i32 %dir, -1
  br i1 %lost, label %none, label %found
found:
  %in = load ptr, ptr %rest
  %len = call i32 @strlen(ptr %in)
  %e = call i32 @wasi_path_remove_directory(i32 %dir, ptr %in, i32 %len)
  %r = call i32 @io_result(i32 %e)
  ret i32 %r
none:
  ret i32 -1
}
define i32 @unlink(ptr %path) {
  %rest = alloca ptr
  %dir = call i32 @path_find(ptr %path, ptr %rest)
  %lost = icmp eq i32 %dir, -1
  br i1 %lost, label %none, label %found
found:
  %in = load ptr, ptr %rest
  %len = call i32 @strlen(ptr %in)
  %e = call i32 @wasi_path_unlink_file(i32 %dir, ptr %in, i32 %len)
  %r = call i32 @io_result(i32 %e)
  ret i32 %r
none:
  ret i32 -1
}
; a file, or an empty folder: for that the system says that it is one (31), or on a Mac that this is not allowed (63)
define i32 @remove(ptr %path) {
  %r = call i32 @unlink(ptr %path)
  %fine = icmp eq i32 %r, 0
  br i1 %fine, label %done, label %look
look:
  %e = load i32, ptr @errno
  %folder = icmp eq i32 %e, 31
  %denied = icmp eq i32 %e, 63
  %maybe = or i1 %folder, %denied
  br i1 %maybe, label %other, label %bad
other:
  %r2 = call i32 @rmdir(ptr %path)
  ret i32 %r2
done:
  ret i32 0
bad:
  ret i32 -1
}
define i32 @rename(ptr %old, ptr %new) {
  %rest = alloca ptr
  %rest2 = alloca ptr
  %dir = call i32 @path_find(ptr %old, ptr %rest)
  %dir2 = call i32 @path_find(ptr %new, ptr %rest2)
  %l1 = icmp eq i32 %dir, -1
  %l2 = icmp eq i32 %dir2, -1
  %lost = or i1 %l1, %l2
  br i1 %lost, label %none, label %found
found:
  %in = load ptr, ptr %rest
  %len = call i32 @strlen(ptr %in)
  %in2 = load ptr, ptr %rest2
  %len2 = call i32 @strlen(ptr %in2)
  %e = call i32 @wasi_path_rename(i32 %dir, ptr %in, i32 %len, i32 %dir2, ptr %in2, i32 %len2)
  %r = call i32 @io_result(i32 %e)
  ret i32 %r
none:
  ret i32 -1
}

; An open folder: at 0 its number, at 4 how far its piece of names was read, at 8 how much is in that, at 16 where the next piece begins, at 32 what `readdir` gives
; (the number of the file, its kind at 8 and its name at 9, as wasi-libc has it), and at 312 the piece, which has 4096 bytes
define ptr @opendir(ptr %path) {
  %fd = call i32 @open(ptr %path, i32 67117056, ptr null)
  %bad = icmp eq i32 %fd, -1
  br i1 %bad, label %none, label %take
take:
  %d = call ptr @malloc(i32 4408)
  %full = icmp eq ptr %d, null
  br i1 %full, label %none, label %fine
fine:
  store i32 %fd, ptr %d
  %at = getelementptr i8, ptr %d, i32 4
  store i32 4096, ptr %at
  %used = getelementptr i8, ptr %d, i32 8
  store i32 4096, ptr %used
  %cookie = getelementptr i8, ptr %d, i32 16
  store i64 0, ptr %cookie
  ret ptr %d
none:
  ret ptr null
}
define ptr @readdir(ptr %d) {
start:
  %at.p = getelementptr i8, ptr %d, i32 4
  %used.p = getelementptr i8, ptr %d, i32 8
  %cookie.p = getelementptr i8, ptr %d, i32 16
  %out = getelementptr i8, ptr %d, i32 32
  %piece = getelementptr i8, ptr %d, i32 312
  br label %look
look:
  %at = load i32, ptr %at.p
  %used = load i32, ptr %used.p
  %left = sub i32 %used, %at
  %head = icmp ult i32 %left, 24
  br i1 %head, label %more, label %one
one:
  %e = getelementptr i8, ptr %piece, i32 %at
  %len.p = getelementptr i8, ptr %e, i32 16
  %len = load i32, ptr %len.p
  %size = add i32 %len, 24
  %cut = icmp ult i32 %left, %size
  br i1 %cut, label %more, label %whole
; only a full piece has another one behind it. It begins with what did not fit
more:
  %part = icmp ult i32 %used, 4096
  br i1 %part, label %none, label %fill
fill:
  %fd = load i32, ptr %d
  %cookie = load i64, ptr %cookie.p
  %err = call i32 @wasi_fd_readdir(i32 %fd, ptr %piece, i32 4096, i64 %cookie, ptr %used.p)
  store i32 0, ptr %at.p
  %r = call i32 @io_result(i32 %err)
  %bad = icmp ne i32 %r, 0
  br i1 %bad, label %none, label %look
whole:
  %next = load i64, ptr %e
  store i64 %next, ptr %cookie.p
  %to = add i32 %at, %size
  store i32 %to, ptr %at.p
  %large = icmp ugt i32 %len, 255
  br i1 %large, label %look, label %give
give:
  %ino.p = getelementptr i8, ptr %e, i32 8
  %ino = load i64, ptr %ino.p
  store i64 %ino, ptr %out
  %kind.p = getelementptr i8, ptr %e, i32 20
  %kind = load i8, ptr %kind.p
  %kind.o = getelementptr i8, ptr %out, i32 8
  store i8 %kind, ptr %kind.o
  %name = getelementptr i8, ptr %e, i32 24
  %name.o = getelementptr i8, ptr %out, i32 9
  call void @llvm.memcpy.p0.p0.i32(ptr %name.o, ptr %name, i32 %len, i1 false)
  %end = getelementptr i8, ptr %name.o, i32 %len
  store i8 0, ptr %end
  ret ptr %out
none:
  store i32 0, ptr %used.p
  store i32 0, ptr %at.p
  ret ptr null
}
define i32 @closedir(ptr %d) {
  %fd = load i32, ptr %d
  call void @free(ptr %d)
  %r = call i32 @close(i32 %fd)
  ret i32 %r
}

; The environment: asked for once, as rows of `NAME=value`
@environment = global ptr null
@environment_count = global i32 0
define ptr @getenv(ptr %name) {
start:
  %count = alloca i32
  %size = alloca i32
  %was = load ptr, ptr @environment
  %has = icmp ne ptr %was, null
  br i1 %has, label %search, label %ask
ask:
  %e = call i32 @wasi_environ_sizes_get(ptr %count, ptr %size)
  %fine = icmp eq i32 %e, 0
  br i1 %fine, label %take, label %none
take:
  %n = load i32, ptr %count
  %bytes = load i32, ptr %size
  %places = shl i32 %n, 2
  %rows = add i32 %places, 4
  %all = add i32 %rows, %bytes
  %p = call ptr @malloc(i32 %all)
  %full = icmp eq ptr %p, null
  br i1 %full, label %none, label %read
read:
  %texts = getelementptr i8, ptr %p, i32 %rows
  %e2 = call i32 @wasi_environ_get(ptr %p, ptr %texts)
  %fine2 = icmp eq i32 %e2, 0
  br i1 %fine2, label %keep, label %none
keep:
  store ptr %p, ptr @environment
  store i32 %n, ptr @environment_count
  br label %search
search:
  %env = phi ptr [ %was, %start ], [ %p, %keep ]
  %len = call i32 @strlen(ptr %name)
  %many = load i32, ptr @environment_count
  br label %next
next:
  %i = phi i32 [ 0, %search ], [ %i.next, %differs ]
  %over = icmp eq i32 %i, %many
  br i1 %over, label %none, label %row
row:
  %row.p = getelementptr ptr, ptr %env, i32 %i
  %text = load ptr, ptr %row.p
  br label %step
step:
  %k = phi i32 [ 0, %row ], [ %k.next, %same ]
  %c.p = getelementptr i8, ptr %text, i32 %k
  %c = load i8, ptr %c.p
  %end = icmp eq i32 %k, %len
  br i1 %end, label %last, label %compare
compare:
  %d.p = getelementptr i8, ptr %name, i32 %k
  %d = load i8, ptr %d.p
  %eq = icmp eq i8 %c, %d
  br i1 %eq, label %same, label %differs
same:
  %k.next = add i32 %k, 1
  br label %step
last:
  %is = icmp eq i8 %c, 61
  br i1 %is, label %found, label %differs
differs:
  %i.next = add i32 %i, 1
  br label %next
found:
  %value = getelementptr i8, ptr %c.p, i32 1
  ret ptr %value
none:
  ret ptr null
}

; 16 bytes at a time, and the rest one by one
define ptr @memchr(ptr %p, i32 %c, i32 %n) {
start:
  %b = trunc i32 %c to i8
  %one = insertelement <16 x i8> poison, i8 %b, i64 0
  %all = shufflevector <16 x i8> %one, <16 x i8> poison, <16 x i32> zeroinitializer
  br label %wide
wide:
  %i = phi i32 [ 0, %start ], [ %i.next, %on ]
  %left = sub i32 %n, %i
  %some = icmp uge i32 %left, 16
  br i1 %some, label %ask, label %rest
ask:
  %at = getelementptr i8, ptr %p, i32 %i
  %v = load <16 x i8>, ptr %at, align 1
  %same = icmp eq <16 x i8> %v, %all
  %bits = bitcast <16 x i1> %same to i16
  %any = icmp ne i16 %bits, 0
  br i1 %any, label %found, label %on
on:
  %i.next = add i32 %i, 16
  br label %wide
found:
  %w = zext i16 %bits to i32
  %k = call i32 @llvm.cttz.i32(i32 %w, i1 true)
  %r = getelementptr i8, ptr %at, i32 %k
  ret ptr %r
rest:
  %j = phi i32 [ %i, %wide ], [ %j.next, %other ]
  %over = icmp eq i32 %j, %n
  br i1 %over, label %none, label %byte
byte:
  %q = getelementptr i8, ptr %p, i32 %j
  %x = load i8, ptr %q
  %is = icmp eq i8 %x, %b
  br i1 %is, label %here, label %other
other:
  %j.next = add i32 %j, 1
  br label %rest
here:
  ret ptr %q
none:
  ret ptr null
}
declare i32 @llvm.cttz.i32(i32, i1)

; `a * b + c`, rounded once. Made with clang -O1 from `runtime/fma.c`; compared with what the CPU of a Mac gives for 150 million numbers, a third of them where the two nearly cancel
declare i64 @llvm.ctlz.i64(i64, i1 )
declare i64 @llvm.fshl.i64(i64, i64, i64)
define double @irwasm_fma_slow(double %0, double %1, double %2) noinline {
  %4 = bitcast double %0 to i64
  %5 = bitcast double %1 to i64
  %6 = bitcast double %2 to i64
  %7 = and i64 %4, 9218868437227405312
  %8 = icmp eq i64 %7, 9218868437227405312
  %9 = and i64 %5, 9218868437227405312
  %10 = icmp eq i64 %9, 9218868437227405312
  %11 = or i1 %8, %10
  %12 = fcmp oeq double %0, 0.000000e+00
  %13 = or i1 %12, %11
  %14 = fcmp oeq double %1, 0.000000e+00
  %15 = or i1 %14, %13
  br i1 %15, label %16, label %19

16:
  %17 = fmul double %0, %1
  %18 = fadd double %17, %2
  br label %283

19:
  %20 = and i64 %6, 9218868437227405312
  %21 = icmp eq i64 %20, 9218868437227405312
  br i1 %21, label %283, label %22

22:
  %23 = xor i64 %5, %4
  %24 = and i64 %23, -9223372036854775808
  %25 = and i64 %6, -9223372036854775808
  %26 = lshr i64 %4, 52
  %27 = trunc nuw nsw i64 %26 to i32
  %28 = and i32 %27, 2047
  %29 = and i64 %4, 4503599627370495
  %30 = icmp eq i32 %28, 0
  br i1 %30, label %31, label %38

31:
  %32 = call i64 @llvm.ctlz.i64(i64 %29, i1 false)
  %33 = trunc nuw nsw i64 %32 to i32
  %34 = add nuw nsw i64 %32, 4294967285
  %35 = and i64 %34, 4294967295
  %36 = shl i64 %29, %35
  %37 = sub nuw nsw i32 -1063, %33
  br label %41

38:
  %39 = or disjoint i64 %29, 4503599627370496
  %40 = add nsw i32 %28, -1075
  br label %41

41:
  %42 = phi i32 [ %40, %38 ], [ %37, %31 ]
  %43 = phi i64 [ %39, %38 ], [ %36, %31 ]
  %44 = shl i64 %43, 11
  %45 = lshr i64 %5, 52
  %46 = trunc nuw nsw i64 %45 to i32
  %47 = and i32 %46, 2047
  %48 = and i64 %5, 4503599627370495
  %49 = icmp eq i32 %47, 0
  br i1 %49, label %50, label %57

50:
  %51 = call i64 @llvm.ctlz.i64(i64 %48, i1 false)
  %52 = trunc nuw nsw i64 %51 to i32
  %53 = add nuw nsw i64 %51, 4294967285
  %54 = and i64 %53, 4294967295
  %55 = shl i64 %48, %54
  %56 = sub nuw nsw i32 -1063, %52
  br label %60

57:
  %58 = or disjoint i64 %48, 4503599627370496
  %59 = add nsw i32 %47, -1075
  br label %60

60:
  %61 = phi i32 [ %59, %57 ], [ %56, %50 ]
  %62 = phi i64 [ %58, %57 ], [ %55, %50 ]
  %63 = shl i64 %62, 11
  %64 = add nsw i32 %61, %42
  %65 = and i64 %44, 4294965248
  %66 = lshr i64 %44, 32
  %67 = and i64 %63, 4294965248
  %68 = lshr i64 %63, 32
  %69 = mul nuw i64 %67, %65
  %70 = mul nuw i64 %67, %66
  %71 = lshr i64 %69, 32
  %72 = add nuw i64 %71, %70
  %73 = mul nuw i64 %68, %65
  %74 = and i64 %72, 4294967295
  %75 = add nuw i64 %74, %73
  %76 = shl i64 %75, 32
  %77 = and i64 %69, 4290772992
  %78 = or disjoint i64 %76, %77
  %79 = mul nuw i64 %68, %66
  %80 = lshr i64 %72, 32
  %81 = add nuw i64 %80, %79
  %82 = lshr i64 %75, 32
  %83 = add nuw i64 %81, %82
  %84 = icmp sgt i64 %83, -1
  %85 = call i64 @llvm.fshl.i64(i64 %83, i64 %76, i64 1)
  %86 = zext i1 %84 to i64
  %87 = shl i64 %78, %86
  %88 = select i1 %84, i64 %85, i64 %83
  %89 = select i1 %84, i32 -23, i32 -22
  %90 = add nsw i32 %64, %89
  %91 = fcmp oeq double %2, 0.000000e+00
  br i1 %91, label %237, label %92

92:
  %93 = lshr i64 %6, 52
  %94 = trunc nuw nsw i64 %93 to i32
  %95 = and i32 %94, 2047
  %96 = and i64 %6, 4503599627370495
  %97 = icmp eq i32 %95, 0
  br i1 %97, label %98, label %105

98:
  %99 = call i64 @llvm.ctlz.i64(i64 %96, i1 false)
  %100 = trunc nuw nsw i64 %99 to i32
  %101 = add nuw nsw i64 %99, 4294967285
  %102 = and i64 %101, 4294967295
  %103 = shl i64 %96, %102
  %104 = sub nuw nsw i32 -1063, %100
  br label %108

105:
  %106 = or disjoint i64 %96, 4503599627370496
  %107 = add nsw i32 %95, -1075
  br label %108

108:
  %109 = phi i32 [ %107, %105 ], [ %104, %98 ]
  %110 = phi i64 [ %106, %105 ], [ %103, %98 ]
  %111 = add nsw i32 %109, -75
  %112 = call i64 @llvm.fshl.i64(i64 %88, i64 %87, i64 63)
  %113 = lshr i64 %88, 1
  %114 = add nsw i32 %90, 1
  %115 = shl i64 %110, 10
  %116 = and i64 %115, 9223372036854774784
  %117 = add nsw i32 %109, -74
  %118 = icmp sgt i32 %90, %111
  br i1 %118, label %123, label %119

119:
  %120 = icmp eq i32 %90, %111
  %121 = icmp samesign uge i64 %113, %116
  %122 = select i1 %120, i1 %121, i1 false
  br label %123

123:
  %124 = phi i1 [ true, %108 ], [ %122, %119 ]
  %125 = sub nsw i32 %114, %117
  %126 = sub nsw i32 %117, %114
  %127 = select i1 %124, i32 %125, i32 %126
  %128 = select i1 %124, i32 %114, i32 %117
  %129 = icmp sgt i32 %127, 127
  br i1 %129, label %130, label %139

130:
  %131 = or i64 %112, %113
  %132 = select i1 %124, i64 %116, i64 %131
  %133 = select i1 %124, i64 %113, i64 0
  %134 = select i1 %124, i64 0, i64 %116
  %135 = icmp ne i64 %132, 0
  %136 = zext i1 %135 to i64
  %137 = select i1 %124, i64 %112, i64 %136
  %138 = select i1 %124, i64 %136, i64 0
  br label %180

139:
  %140 = icmp sgt i32 %127, 63
  br i1 %140, label %141, label %160

141:
  %142 = select i1 %124, i64 0, i64 %112
  %143 = icmp eq i32 %127, 64
  %144 = select i1 %124, i64 %116, i64 %113
  %145 = sub nuw nsw i32 128, %127
  %146 = zext nneg i32 %145 to i64
  %147 = shl i64 %144, %146
  %148 = select i1 %143, i64 0, i64 %147
  %149 = or i64 %148, %142
  %150 = add nsw i32 %127, -64
  %151 = zext nneg i32 %150 to i64
  %152 = lshr i64 %144, %151
  %153 = icmp ne i64 %149, 0
  %154 = zext i1 %153 to i64
  %155 = or i64 %152, %154
  %156 = select i1 %124, i64 %112, i64 %155
  %157 = select i1 %124, i64 %155, i64 0
  %158 = select i1 %124, i64 %113, i64 0
  %159 = select i1 %124, i64 0, i64 %116
  br label %180

160:
  %161 = icmp sgt i32 %127, 0
  br i1 %161, label %162, label %180

162:
  %163 = select i1 %124, i64 0, i64 %112
  %164 = sub nuw nsw i32 64, %127
  %165 = zext nneg i32 %164 to i64
  %166 = shl i64 %163, %165
  %167 = zext nneg i32 %127 to i64
  %168 = lshr i64 %163, %167
  %169 = select i1 %124, i64 %116, i64 %113
  %170 = shl i64 %169, %165
  %171 = or i64 %170, %168
  %172 = icmp ne i64 %166, 0
  %173 = zext i1 %172 to i64
  %174 = or i64 %171, %173
  %175 = select i1 %124, i64 %112, i64 %174
  %176 = select i1 %124, i64 %174, i64 0
  %177 = lshr i64 %169, %167
  %178 = select i1 %124, i64 %113, i64 %177
  %179 = select i1 %124, i64 %177, i64 %116
  br label %180

180:
  %181 = phi i64 [ %137, %130 ], [ %156, %141 ], [ %175, %162 ], [ %112, %160 ]
  %182 = phi i64 [ %133, %130 ], [ %158, %141 ], [ %178, %162 ], [ %113, %160 ]
  %183 = phi i64 [ %134, %130 ], [ %159, %141 ], [ %179, %162 ], [ %116, %160 ]
  %184 = phi i64 [ %138, %130 ], [ %157, %141 ], [ %176, %162 ], [ 0, %160 ]
  %185 = icmp eq i64 %24, %25
  br i1 %185, label %186, label %192

186:
  %187 = add i64 %184, %181
  %188 = add nuw i64 %183, %182
  %189 = icmp ult i64 %187, %181
  %190 = zext i1 %189 to i64
  %191 = add nuw i64 %188, %190
  br label %212

192:
  %193 = icmp ult i64 %182, %183
  br i1 %193, label %198, label %194

194:
  %195 = icmp eq i64 %182, %183
  %196 = icmp ult i64 %181, %184
  %197 = select i1 %195, i1 %196, i1 false
  br label %198

198:
  %199 = phi i1 [ true, %192 ], [ %197, %194 ]
  %200 = select i1 %199, i64 %183, i64 %182
  %201 = select i1 %199, i64 %184, i64 %181
  %202 = select i1 %199, i64 %182, i64 %183
  %203 = select i1 %199, i64 %181, i64 %184
  %204 = sub i64 %201, %203
  %205 = sub nsw i64 %200, %202
  %206 = icmp ult i64 %201, %203
  %207 = sext i1 %206 to i64
  %208 = add nsw i64 %205, %207
  %209 = select i1 %199, i64 %25, i64 %24
  %210 = or i64 %208, %204
  %211 = icmp eq i64 %210, 0
  br i1 %211, label %231, label %212

212:
  %213 = phi i64 [ %187, %186 ], [ %204, %198 ]
  %214 = phi i64 [ %191, %186 ], [ %208, %198 ]
  %215 = phi i64 [ %24, %186 ], [ %209, %198 ]
  %216 = icmp eq i64 %214, 0
  %217 = add nsw i32 %128, -64
  %218 = select i1 %216, i64 0, i64 %213
  %219 = select i1 %216, i64 %213, i64 %214
  %220 = select i1 %216, i32 %217, i32 %128
  %221 = call i64 @llvm.ctlz.i64(i64 %219, i1 false)
  %222 = icmp eq i64 %221, 0
  br i1 %222, label %231, label %223

223:
  %224 = trunc nuw nsw i64 %221 to i32
  %225 = shl i64 %219, %221
  %226 = sub nuw nsw i64 64, %221
  %227 = lshr i64 %218, %226
  %228 = or disjoint i64 %227, %225
  %229 = shl i64 %218, %221
  %230 = sub nsw i32 %220, %224
  br label %231

231:
  %232 = phi i64 [ %218, %212 ], [ %229, %223 ], [ %204, %198 ]
  %233 = phi i64 [ %219, %212 ], [ %228, %223 ], [ %208, %198 ]
  %234 = phi i32 [ %220, %212 ], [ %230, %223 ], [ %128, %198 ]
  %235 = phi i64 [ %215, %212 ], [ %215, %223 ], [ %209, %198 ]
  %236 = phi i1 [ true, %212 ], [ true, %223 ], [ false, %198 ]
  br i1 %236, label %237, label %283

237:
  %238 = phi i64 [ %87, %60 ], [ %232, %231 ]
  %239 = phi i64 [ %88, %60 ], [ %233, %231 ]
  %240 = phi i32 [ %90, %60 ], [ %234, %231 ]
  %241 = phi i64 [ %24, %60 ], [ %235, %231 ]
  %242 = icmp ne i64 %238, 0
  %243 = zext i1 %242 to i64
  %244 = or i64 %239, %243
  %245 = icmp sgt i32 %240, 896
  br i1 %245, label %246, label %249

246:
  %247 = or i64 %241, 9218868437227405312
  %248 = bitcast i64 %247 to double
  br label %283

249:
  %250 = add nsw i32 %240, 1150
  %251 = icmp slt i32 %240, -1149
  br i1 %251, label %252, label %257

252:
  %253 = sub nuw nsw i32 -1138, %240
  %254 = icmp slt i32 %240, -1202
  br i1 %254, label %255, label %257

255:
  %256 = bitcast i64 %241 to double
  br label %283

257:
  %258 = phi i32 [ 0, %252 ], [ %250, %249 ]
  %259 = phi i32 [ %253, %252 ], [ 11, %249 ]
  %260 = icmp eq i32 %259, 64
  %261 = zext nneg i32 %259 to i64
  %262 = lshr i64 %244, %261
  %263 = select i1 %260, i64 0, i64 %262
  %264 = sub nuw nsw i32 64, %259
  %265 = zext nneg i32 %264 to i64
  %266 = shl i64 %244, %265
  %267 = icmp ugt i64 %266, -9223372036854775808
  %268 = icmp eq i64 %266, -9223372036854775808
  %269 = and i64 %263, 1
  %270 = icmp ne i64 %269, 0
  %271 = select i1 %268, i1 %270, i1 false
  %272 = select i1 %267, i1 true, i1 %271
  %273 = zext i1 %272 to i64
  %274 = icmp eq i32 %258, 0
  %275 = add i32 %258, 4095
  %276 = zext i32 %275 to i64
  %277 = shl i64 %276, 52
  %278 = select i1 %274, i64 0, i64 %277
  %279 = add i64 %278, %263
  %280 = add i64 %279, %273
  %281 = or i64 %280, %241
  %282 = bitcast i64 %281 to double
  br label %283

283:
  %284 = phi double [ %18, %16 ], [ %2, %19 ], [ 0.000000e+00, %231 ], [ %248, %246 ], [ %256, %255 ], [ %282, %257 ]
  ret double %284
}

define double @irwasm_fma(double %0, double %1, double %2) {
  %4 = bitcast double %0 to i64
  %5 = bitcast double %1 to i64
  %6 = bitcast double %2 to i64
  %7 = sub i64 5764607523034234879, %4
  %8 = sub i64 5764607523034234879, %5
  %9 = or i64 %8, %7
  %10 = sub i64 5764607523034234879, %6
  %11 = or i64 %9, %10
  %12 = and i64 %11, 6917529027641081856
  %13 = icmp eq i64 %12, 0
  br i1 %13, label %14, label %44

14:
  %15 = fmul double %0, %1
  %16 = fmul double %0, 0x41A0000002000000
  %17 = fmul double %1, 0x41A0000002000000
  %18 = fsub double %16, %0
  %19 = fsub double %16, %18
  %20 = fsub double %17, %1
  %21 = fsub double %17, %20
  %22 = fsub double %0, %19
  %23 = fsub double %1, %21
  %24 = fmul double %19, %21
  %25 = fsub double %24, %15
  %26 = fmul double %19, %23
  %27 = fadd double %25, %26
  %28 = fmul double %22, %21
  %29 = fadd double %28, %27
  %30 = fmul double %22, %23
  %31 = fadd double %30, %29
  %32 = fadd double %15, %2
  %33 = fsub double %32, %15
  %34 = fsub double %32, %33
  %35 = fsub double %15, %34
  %36 = fsub double %2, %33
  %37 = fadd double %36, %35
  %38 = fadd double %37, %31
  %39 = fmul double %38, 0x3FF0000000000002
  %40 = fadd double %32, %39
  %41 = fmul double %38, 0x3FEFFFFFFFFFFFFC
  %42 = fadd double %32, %41
  %43 = fcmp une double %40, %42
  br i1 %43, label %left, label %46

; the product and the rest cancel: what the product lost is all there is, exactly
left:
  %none = fcmp oeq double %32, 0.0
  br i1 %none, label %lost, label %44

lost:
  %only = fadd double %32, %31
  br label %46

44:
  %45 = call double @irwasm_fma_slow(double %0, double %1, double %2)
  br label %46

46:
  %47 = phi double [ %45, %44 ], [ %40, %14 ], [ %only, %lost ]
  ret double %47
}

define float @irwasm_fmaf(float %0, float %1, float %2) {
  %4 = fpext float %0 to double
  %5 = fpext float %1 to double
  %6 = fmul double %4, %5
  %7 = fpext float %2 to double
  %8 = fadd double %6, %7
  %9 = fsub double %8, %6
  %10 = fsub double %8, %9
  %11 = fsub double %6, %10
  %12 = fsub double %7, %9
  %13 = fadd double %12, %11
  %14 = bitcast double %8 to i64
  %15 = fcmp oeq double %13, 0.000000e+00
  %16 = and i64 %14, 1
  %17 = icmp ne i64 %16, 0
  %18 = or i1 %17, %15
  %19 = and i64 %14, 9218868437227405312
  %20 = icmp eq i64 %19, 9218868437227405312
  %21 = or i1 %20, %18
  br i1 %21, label %29, label %22

22:
  %23 = fcmp ogt double %13, 0.000000e+00
  %24 = fcmp ule double %8, 0.000000e+00
  %25 = xor i1 %24, %23
  %26 = select i1 %25, i64 1, i64 -1
  %27 = add i64 %26, %14
  %28 = bitcast i64 %27 to double
  br label %29

29:
  %30 = phi double [ %28, %22 ], [ %8, %3 ]
  %31 = fptrunc double %30 to float
  ret float %31
}
