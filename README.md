# llvm-irwasm

Turns LLVM IR into WebAssembly, without LLVM. Written in [Wyve](https://github.com/wyve-lang/wyve).

```
wyvec exe src/main.wyv -o llvm-irwasm
llvm-irwasm runtime/wyve.ll program.ll runtime/wasi.ll -o program.wasm
```

`program.ll` is what `wyvec build program.wyv --target wasm32-wasip1 -o program.ll` writes. `runtime/wasi.ll` has the few functions of a C library that a program needs, for WASI preview 1. `runtime/wyve.ll` has short versions of some parts of Wyve's library; what comes first wins.

This is a prototype. Of Wyve's tests, 175 run, and print what they print when LLVM compiles them. The others are refused with the reason, mostly vectors.

## Measured

Against the same seven programs written in [Almide](https://github.com/almide/almide), whose compiler writes WebAssembly itself. An Apple Silicon Mac with Node, the fewest of 3 runs, on 2027-01-01. Less is better everywhere.

| | Mcycles | Almide | LLVM `-O3` | bytes | Almide | memory, MB | Almide |
|---|---:|---:|---:|---:|---:|---:|---:|
| `fib` | 312 | 352 | 332 | 5,477 | 5,618 | 0.3 | 0.4 |
| `btrees` | 165 | 277 | 839 | 1,647 | 1,761 | 12.8 | 17.6 |
| `spectralnorm` | 476 | 479 | 821 | 5,920 | 9,368 | 0.4 | 0.5 |
| `nbody` | 151 | 149 | 154 | 6,759 | 11,710 | 0.3 | 0.4 |
| `wordfreq` | 339 | 391 | 230 | **24,441** | 12,841 | 2.4 | 17.9 |
| `strchurn` | 163 | 216 | 223 | 6,290 | 6,323 | 78.6 | 82.3 |
| `jsonround` | **415** | 206 | 447 | 45,856 | 46,268 | **197.1** | 21.6 |

What is bold is worse than Almide. Three things to know about the table:

- `btrees` and its LLVM column differ in more than the compiler. It is built with a `wyvec` that gives back all objects of a pool at once, which is not released yet; the LLVM column is without that. `strchurn`, `fib`, `wordfreq` and `jsonround` are built with a branch of `wyvec` that gives back arrays as they grow, not released either; the LLVM column is without that as well.
- Wyve's programs stop where a whole number overflows. Almide's go on with a wrong number.
- `btrees` has `nil` where Almide's program has an empty leaf.

Not supported yet: vectors, addresses of functions, structs as parameters, files, and a good part of the C library.

## Where ideas are from

The jumps follow Norman Ramsey, "Beyond Relooper" (2022). Lists of free memory by size, packed locals, and ranges of whole numbers are after Almide's compiler.
