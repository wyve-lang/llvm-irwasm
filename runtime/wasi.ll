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

; Memory: 64 sizes of 16 bytes each, and powers of two behind them. What is given back waits in the list of its size. In front of each piece are 16 bytes
; with the number of its size.
define i32 @heap_class(i32 %n) {
  %small = icmp ule i32 %n, 1024
  br i1 %small, label %few, label %many
few:
  ; also one of no bytes has room for the list it waits in later
  %none = icmp eq i32 %n, 0
  %some = select i1 %none, i32 1, i32 %n
  %up = add i32 %some, 15
  %c = lshr i32 %up, 4
  ret i32 %c
many:
  %less = sub i32 %n, 1
  %z = call i32 @llvm.ctlz.i32(i32 %less, i1 false)
  %k = sub i32 86, %z
  ret i32 %k
}

define i32 @heap_size(i32 %c) {
  %few = icmp ule i32 %c, 64
  br i1 %few, label %small, label %large
small:
  %s = shl i32 %c, 4
  ret i32 %s
large:
  %k = sub i32 %c, 54
  %t = shl i32 1, %k
  ret i32 %t
}

; Is there memory up to `end`, or can there be? An eighth more is asked for than is needed, so that it is not asked often.
define i1 @heap_reach(i32 %end) {
  %pages = call i32 @llvm.wasm.memory.size.i32(i32 0)
  %less = sub i32 %end, 1
  %last = lshr i32 %less, 16
  %have = icmp ult i32 %last, %pages
  br i1 %have, label %yes, label %grow
grow:
  %need = sub i32 %last, %pages
  %miss = add i32 %need, 1
  %part = lshr i32 %pages, 3
  %step = add i32 %miss, %part
  %g = call i32 @llvm.wasm.memory.grow.i32(i32 0, i32 %step)
  %no = icmp eq i32 %g, -1
  br i1 %no, label %exact, label %yes
exact:
  %h = call i32 @llvm.wasm.memory.grow.i32(i32 0, i32 %miss)
  %never = icmp eq i32 %h, -1
  br i1 %never, label %none, label %yes
yes:
  ret i1 true
none:
  ret i1 false
}

; zeroed if `zeroes`; what is new has only zeroes
define ptr @heap_take(i32 %n, i1 %zeroes) {
  %much = icmp ugt i32 %n, 1073741824
  br i1 %much, label %none, label %fits
fits:
  %c = call i32 @heap_class(i32 %n)
  %list = getelementptr [96 x ptr], ptr @heap_free, i32 0, i32 %c
  %first = load ptr, ptr %list
  %empty = icmp eq ptr %first, null
  br i1 %empty, label %new, label %old
old:
  %next = load ptr, ptr %first
  store ptr %next, ptr %list
  br i1 %zeroes, label %clear, label %given
clear:
  call void @llvm.memset.p0.i32(ptr %first, i8 0, i32 %n, i1 false)
  br label %given
given:
  ret ptr %first
new:
  %size = call i32 @heap_size(i32 %c)
  %was = load ptr, ptr @heap_at
  %begun = icmp eq ptr %was, null
  %at = select i1 %begun, ptr @__heap_base, ptr %was
  %from = ptrtoint ptr %at to i32
  %head = add i32 %from, 16
  %end = add i32 %head, %size
  %over = icmp ult i32 %end, %from
  br i1 %over, label %none, label %room
room:
  %got = call i1 @heap_reach(i32 %end)
  br i1 %got, label %take, label %none
take:
  %after = inttoptr i32 %end to ptr
  store ptr %after, ptr @heap_at
  store i32 %c, ptr %at
  %piece = inttoptr i32 %head to ptr
  ret ptr %piece
none:
  ret ptr null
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
  %c = load i32, ptr %head
  %list = getelementptr [96 x ptr], ptr @heap_free, i32 0, i32 %c
  %next = load ptr, ptr %list
  store ptr %next, ptr %p
  store ptr %p, ptr %list
  br label %done
done:
  ret void
}

; The same piece if it has the room. The last of all only gets longer where it is: what grows step by step is not copied, and leaves nothing behind.
define ptr @realloc(ptr %p, i32 %n) {
  %none = icmp eq ptr %p, null
  br i1 %none, label %new, label %old
new:
  %q = call ptr @heap_take(i32 %n, i1 false)
  ret ptr %q
old:
  %head = getelementptr i8, ptr %p, i32 -16
  %c = load i32, ptr %head
  %size = call i32 @heap_size(i32 %c)
  %fits = icmp ule i32 %n, %size
  br i1 %fits, label %same, label %more
same:
  ret ptr %p
more:
  %much = icmp ugt i32 %n, 1073741824
  br i1 %much, label %no, label %last
last:
  %from = ptrtoint ptr %p to i32
  %end = add i32 %from, %size
  %at = load ptr, ptr @heap_at
  %top = ptrtoint ptr %at to i32
  %is.last = icmp eq i32 %end, %top
  br i1 %is.last, label %longer, label %move
longer:
  %c.new = call i32 @heap_class(i32 %n)
  %s.new = call i32 @heap_size(i32 %c.new)
  %to = add i32 %from, %s.new
  %got = call i1 @heap_reach(i32 %to)
  br i1 %got, label %here, label %no
here:
  %after = inttoptr i32 %to to ptr
  store ptr %after, ptr @heap_at
  store i32 %c.new, ptr %head
  ret ptr %p
move:
  %r = call ptr @heap_take(i32 %n, i1 false)
  %bad = icmp eq ptr %r, null
  br i1 %bad, label %no, label %copy
copy:
  call void @llvm.memcpy.p0.p0.i32(ptr %r, ptr %p, i32 %size, i1 false)
  call void @free(ptr %p)
  ret ptr %r
no:
  ret ptr null
}
declare void @llvm.memcpy.p0.p0.i32(ptr, ptr, i32, i1)

; `free` cannot take one of these back: Wyve keeps what it gets here
define i32 @posix_memalign(ptr %out, i32 %align, i32 %n) {
  %was = load ptr, ptr @heap_at
  %begun = icmp eq ptr %was, null
  %at = select i1 %begun, ptr @__heap_base, ptr %was
  %from = ptrtoint ptr %at to i32
  %less = sub i32 %align, 1
  %up = add i32 %from, %less
  %mask = xor i32 %less, -1
  %start = and i32 %up, %mask
  %round = add i32 %n, 15
  %whole = and i32 %round, -16
  %to = add i32 %start, %whole
  %over = icmp ult i32 %to, %from
  br i1 %over, label %no, label %ask
ask:
  %got = call i1 @heap_reach(i32 %to)
  br i1 %got, label %yes, label %no
yes:
  %after = inttoptr i32 %to to ptr
  store ptr %after, ptr @heap_at
  store i32 %start, ptr %out
  ret i32 0
no:
  ret i32 12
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
