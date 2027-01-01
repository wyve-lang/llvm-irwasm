# llvm-irwasm

Turns LLVM IR into WebAssembly, without LLVM. Written in [Wyve](https://github.com/wyve-lang/wyve).

```
wyvec exe src/main.wyv -o llvm-irwasm
llvm-irwasm runtime/wyve.ll program.ll runtime/wasi.ll -o program.wasm
```

`program.ll` is what `wyvec build program.wyv --target wasm32-wasip1 -o program.ll` writes. `runtime/wasi.ll` has the few functions of a C library that a program needs, for WASI preview 1. `runtime/wyve.ll` has short versions of some parts of Wyve's library; what comes first wins.

This is a prototype. Of Wyve's tests, 179 run, and print what they print when LLVM compiles them. The others are refused with the reason, mostly vectors.

## Measured

Against the same seven programs written in [Almide](https://github.com/almide/almide), whose compiler writes WebAssembly itself. An Apple Silicon Mac with Node, the fewest of 6 runs, on 2027-01-01. Less is better everywhere.

| | Mcycles | Almide | LLVM `-O3` | bytes | Almide | memory, MB | Almide |
|---|---:|---:|---:|---:|---:|---:|---:|
| `fib` | 315 | 347 | 340 | 5,418 | 5,618 | 0.3 | 0.4 |
| `btrees` | 610 | 282 | 865 | 3,933 | 1,761 | 19.0 | 17.6 |
| `spectralnorm` | 477 | 472 | 822 | 6,826 | 9,368 | 0.4 | 0.5 |
| `nbody` | 158 | 159 | 155 | 7,768 | 11,710 | 0.3 | 0.4 |
| `wordfreq` | 356 | 403 | 239 | 12,640 | 12,841 | 2.5 | 17.9 |
| `strchurn` | 174 | 231 | 233 | 6,176 | 6,323 | 78.6 | 82.3 |
| `jsonround` | 207 | 207 | 463 | 44,967 | 46,268 | 20.6 | 21.6 |

Six of the seven are at least as good as Almide everywhere, where up to 3% more cycles is taken as the same. **`btrees` is worse in all three**: the change to `wyvec` that made it better had a fault and was taken back. A new one is being designed in [wyve#940](https://github.com/wyve-lang/wyve/issues/940). Things to know about the table:

- It does not compare compilers alone. The programs are built by a `wyvec` that is not released yet, with `-Oz`: arrays give back what they grew out of, there is a small sort, and JSON is lighter to read and write, which is not in `develop` yet ([wyve#947](https://github.com/wyve-lang/wyve/issues/947)). The LLVM column is from before these changes.
- `jsonround` leans on the library more than on this compiler: an array or object that is only filled and written is text from the beginning, where the compiler of Wyve can see that nobody else has it or what is in it. A program that reads what it made gains less.
- LLVM is faster for `wordfreq`. It has vectors, and this does not.
- Wyve's programs stop where a whole number overflows. Almide's go on with a wrong number.
- `btrees` has `nil` where Almide's program has an empty leaf.

## Tested

`tests/run.sh` builds each program in `tests/programs` twice, for this machine and for WebAssembly. Both have to print the same, and to stop for the same arguments, such as when a sum overflows. It runs them in Node, and in wasmtime if that is there. Browsers have not been tried.

Not supported yet: vectors, addresses of functions, structs as parameters, files, and a good part of the C library.

## Where ideas are from

The jumps follow Norman Ramsey, "Beyond Relooper" (2022). Lists of free memory by size, packed locals, and ranges of whole numbers are after Almide's compiler.
