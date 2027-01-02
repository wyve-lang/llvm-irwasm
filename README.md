# llvm-irwasm

Turns LLVM IR into WebAssembly, without LLVM. Written in [Wyve](https://github.com/wyve-lang/wyve).

```
wyvec exe src/main.wyv -o llvm-irwasm
llvm-irwasm runtime/wyve.ll program.ll runtime/wasi.ll -o program.wasm
```

`program.ll` is what `wyvec build program.wyv --target wasm32-wasip1 -o program.ll` writes. `runtime/wasi.ll` has the few functions of a C library that a program needs, for WASI preview 1. `runtime/wyve.ll` has short versions of some parts of Wyve's library; what comes first wins.

This is a prototype. All 222 programs in Wyve's `tests` that are for WebAssembly go through, and print what they print when LLVM compiles them.

## Measured

Against the same 17 programs written in [Almide](https://github.com/almide/almide), whose compiler writes WebAssembly itself: its v0.72.0-rc7, and Wyve's `develop` at 8d1ee0e4 with `-Oz`. On an Apple Silicon Mac with Node, on 2 January 2027, the median of nine runs by turns. Less is better everywhere. What is worse than Almide's is **bold**, for cycles from 3% on.

| | Mcycles | Almide | bytes | Almide | MB | Almide |
|---|---:|---:|---:|---:|---:|---:|
| `fib` | 322 | 358 | 5,387 | 5,553 | 0.3 | 0.4 |
| `btrees` | 193 | 299 | 1,648 | 1,872 | 12.8 | 17.6 |
| `spectralnorm` | **499** | 472 | 6,813 | 8,869 | 0.4 | 0.5 |
| `nbody` | 171 | 170 | 7,503 | 11,049 | 0.3 | 0.4 |
| `wordfreq` | 293 | 406 | **13,736** | 12,842 | 2.1 | 17.9 |
| `strchurn` | 185 | 232 | **7,979** | 6,206 | 30.9 | 42.3 |
| `jsonround` | **251** | 208 | **45,316** | 44,223 | 15.9 | 16.9 |
| `fannkuch` | **776** | 749 | 7,504 | 9,230 | 0.3 | 0.4 |
| `mandelbrot` | **158** | 149 | 4,972 | 7,520 | 0.5 | 0.6 |
| `fft` | **294** | 134 | 9,303 | 16,291 | 4.3 | 4.4 |
| `fasta` | 119 | 251 | 7,182 | 7,988 | 0.4 | 0.4 |
| `mapbuild` | 163 | 203 | **12,790** | 12,071 | 14.9 | 22.1 |
| `mutset` | **100** | 50 | 8,721 | 9,610 | 0.4 | 0.6 |
| `listsort` | 27 | 73 | **34,728** | 2,759 | 0.3 | 0.5 |
| `stations` | 102 | 100 | **15,522** | 12,571 | **2.9** | 2.8 |
| `strcase` | 225 | 228 | 9,272 | 13,669 | 15.1 | 16.0 |
| `listpipe` | **129** | 46 | **4,536** | 2,493 | 0.3 | 0.4 |

Seven are quicker than Almide's, seven are slower, and the others are the same. One takes more memory, and seven are larger. What is planned is in [issue #3](https://github.com/wyve-lang/llvm-irwasm/issues/3).

- The first seven were known while this compiler was made. The other ten were written by Almide's author to measure Almide, and then in Wyve with the same steps. Changes have been made for them since.
- The Mac did other work at the same time, so the cycles are higher than they have to be, for both.
- It does not compare compilers alone. Much of `btrees` comes from Wyve, where all objects of a pool go at once ([wyve#1031](https://github.com/wyve-lang/wyve/pull/1031)), and so does most of what was gained in memory.
- `jsonround` leans on the library more than on this compiler: an array or object that is only filled and written is text from the beginning, where the compiler of Wyve can see that nobody else has it or what is in it. A program that reads what it made gains less.
- `listpipe`: Almide makes one loop of `map`, `filter` and `fold`. Wyve makes the arrays between them, and that stays so for now.
- Wyve's programs stop where a whole number overflows. Almide's go on with a wrong number.
- `btrees` has `nil` where Almide's program has an empty leaf.

### Ordinary programs

The 222 programs of Wyve's `tests` that are for WebAssembly, against the same LLVM IR through LLVM with `-Oz`, on 2027-01-02. They are made to test something and not to be fast or small.

- Size: 0.45 of LLVM's in the median. 221 are smaller, and one is 6% larger.
- Cycles, measured when 198 of them went through, of the 38 that run long enough to tell: 0.89 in the median, from 0.21 to 1.36. Four of the seven slowest use dictionaries or sets with numbers as keys.

## Tested

`runtime/wyve.ll` has functions that stand in for some of Wyve's own, which are written with vectors. Each carries the sum of the text it was written for: with a `wyvec` whose function is another one, a program that needs it is refused, and does not give wrong answers. They fit Wyve's `develop` from 8d1ee0e4 on, which is newer than Wyve 0.9.5.

`tests/run.sh` builds each program in `tests/programs` twice, for this machine and for WebAssembly. Both have to print the same, and to stop for the same arguments, such as when a sum overflows. It runs them in Node, and in wasmtime if that is there. Browsers have not been tried.

`tests/ir` has LLVM IR made at random, for vectors and some instructions that WebAssembly does not have, with what clang makes of it for a Mac. 440 more such programs, with about 100 instructions on vectors each in most of them, gave the same as well. They have no loops and no calls with vectors; those are only tried by Wyve's own programs.

Not supported yet: tables of functions, addresses in data, places in a vector that are only known when it runs, structs as parameters, and a good part of the C library.

## Where ideas are from

The jumps follow Norman Ramsey, "Beyond Relooper" (2022). Lists of free memory by size, packed locals, and ranges of whole numbers are after Almide's compiler.
