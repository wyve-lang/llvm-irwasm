# llvm-irwasm

Turns LLVM IR into WebAssembly, without LLVM. Written in [Wyve](https://github.com/wyve-lang/wyve).

```
wyvec exe src/main.wyv -o llvm-irwasm
llvm-irwasm runtime/wyve.ll program.ll runtime/wasi.ll -o program.wasm
```

`program.ll` is what `wyvec build program.wyv --target wasm32-wasip1 -o program.ll` writes. `runtime/wasi.ll` has the few functions of a C library that a program needs, for WASI preview 1. `runtime/wyve.ll` has short versions of some parts of Wyve's library; what comes first wins.

This is a prototype. Of Wyve's tests, 179 run, and print what they print when LLVM compiles them. The others are refused with the reason, mostly vectors.

## Measured

Against the same seven programs written in [Almide](https://github.com/almide/almide), whose compiler writes WebAssembly itself. An Apple Silicon Mac with Node, the fewest of 20 runs, on 2027-01-01. Less is better everywhere.

| | Mcycles | Almide | LLVM `-O3` | bytes | Almide | memory, MB | Almide |
|---|---:|---:|---:|---:|---:|---:|---:|
| `fib` | 317 | 351 | 334 | 5,409 | 5,618 | 0.3 | 0.4 |
| `btrees` | 172 | 285 | 862 | 1,648 | 1,761 | 12.8 | 17.6 |
| `spectralnorm` | 482 | 478 | 825 | 6,817 | 9,368 | 0.4 | 0.5 |
| `nbody` | 161 | 159 | 159 | 7,759 | 11,710 | 0.3 | 0.4 |
| `wordfreq` | 356 | 403 | 242 | 12,786 | 12,841 | 2.4 | 17.9 |
| `strchurn` | 174 | 232 | 235 | 6,167 | 6,323 | 78.6 | 82.3 |
| `jsonround` | 209 | 210 | 459 | 45,227 | 46,268 | 20.6 | 21.6 |

Nothing is worse than Almide, where up to 3% more cycles is taken as the same: `spectralnorm` and `nbody` need 1% more. Things to know about the table:

- It does not compare compilers alone. The programs are built with changes to `wyvec` that are not released yet: all objects of a pool go at once (`btrees`), arrays give back what they grew out of, a small sort, and JSON that is lighter to read and write. The LLVM column is without them.
- `jsonround` leans on the library more than on this compiler: an array or object that is only filled and written is text from the beginning, where the compiler of Wyve can see that nobody else has it or what is in it. A program that reads what it made gains less.
- LLVM is faster for `wordfreq`. It has vectors, and this does not.
- Wyve's programs stop where a whole number overflows. Almide's go on with a wrong number.
- `btrees` has `nil` where Almide's program has an empty leaf.

## Tested

`tests/run.sh` builds each program in `tests/programs` twice, for this machine and for WebAssembly. Both have to print the same, and to stop for the same arguments, such as when a sum overflows. It runs them in Node, and in wasmtime if that is there. Browsers have not been tried.

Not supported yet: vectors, addresses of functions, structs as parameters, files, and a good part of the C library.

## Where ideas are from

The jumps follow Norman Ramsey, "Beyond Relooper" (2022). Lists of free memory by size, packed locals, and ranges of whole numbers are after Almide's compiler.
