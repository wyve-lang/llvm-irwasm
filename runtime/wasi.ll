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
  %few = icmp ule i32 %c, 64
  %sixteen = shl i32 %c, 4
  %k = sub i32 %c, 54
  %two = shl i32 1, %k
  %size = select i1 %few, i32 %sixteen, i32 %two
  %was = load ptr, ptr @heap_at
  %begun = icmp eq ptr %was, null
  %at = select i1 %begun, ptr @__heap_base, ptr %was
  %from = ptrtoint ptr %at to i32
  %head = add i32 %from, 16
  %end = add i32 %head, %size
  %over = icmp ult i32 %end, %from
  br i1 %over, label %none, label %room
room:
  %pages = call i32 @llvm.wasm.memory.size.i32(i32 0)
  %reach = add i32 %end, 65535
  %need = lshr i32 %reach, 16
  %have = icmp ule i32 %need, %pages
  br i1 %have, label %take, label %grow
grow:
  ; a little more than is needed, so that it is not asked for each piece
  %miss = sub i32 %need, %pages
  %step = add i32 %miss, 15
  %g = call i32 @llvm.wasm.memory.grow.i32(i32 0, i32 %step)
  %no = icmp eq i32 %g, -1
  br i1 %no, label %exact, label %take
exact:
  %h = call i32 @llvm.wasm.memory.grow.i32(i32 0, i32 %miss)
  %never = icmp eq i32 %h, -1
  br i1 %never, label %none, label %take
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
