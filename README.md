# llvm-irwasm

Turns LLVM IR into WebAssembly, without LLVM. Written in [Wyve](https://github.com/wyve-lang/wyve).

```
wyvec exe src/main.wyv -o llvm-irwasm
llvm-irwasm runtime/wyve.ll program.ll runtime/wasi.ll -o program.wasm
```

`program.ll` is what `wyvec build program.wyv --target wasm32-wasip1 -o program.ll` writes. `runtime/wasi.ll` has the few functions of a C library that a program needs, for WASI preview 1. `runtime/wyve.ll` has short versions of some parts of Wyve's library; what comes first wins.

This is a prototype. All 222 programs in Wyve's `tests` that are for WebAssembly go through, and print what they print when LLVM compiles them.

## Measured

Against the same seven programs written in [Almide](https://github.com/almide/almide), whose compiler writes WebAssembly itself. An Apple Silicon Mac with Node, the median of 40 runs by turns, on 2027-01-02, with `develop` of Wyve at 97d5b390. Less is better everywhere.

| | Mcycles | Almide | LLVM `-O3` | bytes | Almide | memory, MB | Almide |
|---|---:|---:|---:|---:|---:|---:|---:|
| `fib` | 316 | 350 | 331 | 5,418 | 5,618 | 0.3 | 0.4 |
| `btrees` | 168 | 280 | 194 | 1,648 | 1,761 | 12.8 | 17.6 |
| `spectralnorm` | 478 | 474 | 766 | 6,826 | 9,368 | 0.4 | 0.5 |
| `nbody` | 154 | 152 | 154 | 7,768 | 11,710 | 0.3 | 0.4 |
| `wordfreq` | 350 | 397 | 241 | 12,594 | 12,841 | 2.0 | 17.9 |
| `strchurn` | 172 | 226 | 206 | 6,176 | 6,323 | 78.6 | 82.3 |
| `jsonround` | 209 | 207 | 211 | 45,032 | 46,268 | 21.5 | 21.6 |

That was Almide 0.71.3. Nothing was worse than that, where up to 3% more cycles is taken as the same: `spectralnorm`, `nbody` and `jsonround` need 1% more. Things to know about the table:

Almide has become better since. Against its v0.72.0-rc7, on 2 January 2027 with the median of 5 runs, these are behind:

| | this compiler | Almide v0.72.0-rc7 |
|---|---:|---:|
| `spectralnorm`, Mcycles | 477 | 441 |
| `jsonround`, Mcycles | 208 | 187 |
| `jsonround`, bytes | 45,382 | 44,223 |
| `jsonround`, MB | 21.5 | 16.9 |
| `strchurn`, MB | 78.6 | 42.3 |
| `wordfreq`, bytes | 12,898 | 12,842 |

### Ten programs that it had never seen

Written by Almide's author to measure Almide, and then in Wyve with the same steps. Nothing was known of them while this compiler was made. Almide v0.72.0-rc7, the median of 3 runs, on 2 January 2027; `first` is before anything was changed for them.

| | Mcycles, first | Mcycles | Almide | bytes | Almide | MB | Almide |
|---|---:|---:|---:|---:|---:|---:|---:|
| `fannkuch` | 841 | 791 | 759 | 7,504 | 9,230 | 0.3 | 0.4 |
| `mandelbrot` | 166 | 171 | 150 | 4,972 | 7,520 | 0.5 | 0.6 |
| `fft` | 849 | 297 | 135 | 9,303 | 16,291 | 4.3 | 4.4 |
| `fasta` | 123 | 124 | 250 | 7,184 | 7,988 | 1.3 | 0.4 |
| `mapbuild` | 165 | 159 | 182 | 11,236 | 12,071 | 27.5 | 22.1 |
| `mutset` | 106 | 106 | 55 | 8,579 | 9,610 | 0.4 | 0.6 |
| `listsort` | 27 | 28 | 80 | 35,367 | 2,759 | 0.3 | 0.5 |
| `stations` | 71 | 72 | 77 | 12,296 | 12,571 | 13.4 | 2.8 |
| `strcase` | 174 | 177 | 197 | 7,310 | 13,669 | 89.2 | 16.0 |
| `listpipe` | 133 | 118 | 33 | 4,536 | 2,493 | 0.3 | 0.4 |

Five are quicker than Almide's and five slower. Why, and what is planned, is in [issue #3](https://github.com/wyve-lang/llvm-irwasm/issues/3).

- It does not compare compilers alone. The programs are built with `-Oz` by a `wyvec` that is not released yet: 0.9.3 and 0.9.4 do not have all that is needed. Much of `btrees` comes from Wyve, where all objects of a pool go at once ([wyve#1031](https://github.com/wyve-lang/wyve/pull/1031)). The LLVM column has the same programs without `-Oz`.
- `jsonround` leans on the library more than on this compiler: an array or object that is only filled and written is text from the beginning, where the compiler of Wyve can see that nobody else has it or what is in it. A program that reads what it made gains less.
- LLVM is faster for `wordfreq`. Neither file has vectors. Why it is faster was not looked into.
- Wyve's programs stop where a whole number overflows. Almide's go on with a wrong number.
- `btrees` has `nil` where Almide's program has an empty leaf.

### Ordinary programs

The 222 programs of Wyve's `tests` that are for WebAssembly, against the same LLVM IR through LLVM with `-Oz`, on 2027-01-02. They are made to test something and not to be fast or small.

- Size: 0.45 of LLVM's in the median. 221 are smaller, and one is 6% larger.
- Cycles, measured when 198 of them went through, of the 38 that run long enough to tell: 0.89 in the median, from 0.21 to 1.36. Four of the seven slowest use dictionaries or sets with numbers as keys.

## Tested

`runtime/wyve.ll` has functions that stand in for some of Wyve's own, which are written with vectors. Each carries the sum of the text it was written for: with a `wyvec` whose function is another one, a program that needs it is refused, and does not give wrong answers. They fit develop of 2 January 2027. Up to Wyve 0.9.3, a dictionary with numbers as keys is refused for that reason.

`tests/run.sh` builds each program in `tests/programs` twice, for this machine and for WebAssembly. Both have to print the same, and to stop for the same arguments, such as when a sum overflows. It runs them in Node, and in wasmtime if that is there. Browsers have not been tried.

`tests/ir` has LLVM IR made at random, for vectors and some instructions that WebAssembly does not have, with what clang makes of it for a Mac. 440 more such programs, with about 100 instructions on vectors each in most of them, gave the same as well. They have no loops and no calls with vectors; those are only tried by Wyve's own programs.

Not supported yet: tables of functions, addresses in data, places in a vector that are only known when it runs, structs as parameters, and a good part of the C library.

## Where ideas are from

The jumps follow Norman Ramsey, "Beyond Relooper" (2022). Lists of free memory by size, packed locals, and ranges of whole numbers are after Almide's compiler.
