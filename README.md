# llvm-irwasm

Turns LLVM IR into WebAssembly, without LLVM. Written in [Wyve](https://github.com/wyve-lang/wyve).

This is a prototype. Two programs run so far, `fib` and `spectralnorm`, with the same answers as when LLVM compiles them.

```
wyvec exe src/main.wyv -o llvm-irwasm
llvm-irwasm program.ll runtime/wasi.ll -o program.wasm
```

`program.ll` is what `wyvec build program.wyv --target wasm32-wasip1 -o program.ll` writes. `runtime/wasi.ll` has the few functions of a C library that a program needs, for WASI preview 1.

Measured on an Apple Silicon Mac with Node, in millions of CPU cycles, the fewest of 5 runs, on 2027-01-01:

| | LLVM, `-O3` | llvm-irwasm |
|---|---:|---:|
| `fib` | 290 | 292 |
| `spectralnorm` | 194 | 223 |

Not supported yet: vectors, addresses of functions, structs as parameters, the arguments of a program, files, and a good part of the C library.

The jumps follow Norman Ramsey, "Beyond Relooper" (2022). Lists of free memory by size are an idea from [Almide](https://github.com/almide/almide).
