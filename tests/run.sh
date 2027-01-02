#!/usr/bin/env bash
# Every program in tests/programs, for every line of arguments in tests/arguments: the WebAssembly from llvm-irwasm has to print what the program prints that
# `wyvec` makes for this machine, and has to stop where that one stops. What is in tests/ir has to print what stands in the `.txt` beside it. Usage: tests/run.sh [names …]. Needs wyvec, clang and node, and uses wasmtime if it is there.
set -u
cd "$(dirname "$0")/.."; R=$PWD; W=${WYVEC:-wyvec}; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; bad=0; count=0
"$W" exe src/main.wyv -o "$T/irwasm" || exit 1
run() { rm -rf "$T/here"; mkdir "$T/here"; { (cd "$T/here" && "$@") > "$T/out" 2> "$T/err"; } 2> /dev/null; local r=$?; [ $r -eq 0 ] && echo "ends" >> "$T/out" || echo "stops" >> "$T/out"; }
for f in tests/programs/*.wyv; do
  n=$(basename "$f" .wyv); if [ $# -gt 0 ] && [[ " $* " != *" $n "* ]]; then continue; fi
  if ! { "$W" exe "$f" -o "$T/$n" && "$W" build "$f" --target wasm32-wasip1 -o "$T/$n.ll" && "$T/irwasm" runtime/wyve.ll "$T/$n.ll" runtime/wasi.ll -o "$T/$n.wasm"; } > "$T/log" 2>&1; then
    echo "$n: $(head -3 "$T/log")"; bad=$((bad + 1)); continue
  fi
  while read -r name rest; do
    [ "$name" = "$n" ] || continue
    for a in $rest; do
      a=${a//,/ }; [ "$a" = - ] && a=""; count=$((count + 1))
      run "$T/$n" $a; mv "$T/out" "$T/right"
      run node --no-warnings "$R/tests/run.js" "$T/$n.wasm" $a; cmp -s "$T/out" "$T/right" || { echo "$n $a: node says $(tail -c 200 "$T/out") and not $(tail -c 200 "$T/right") $(head -2 "$T/err")"; bad=$((bad + 1)); }
      if command -v wasmtime > /dev/null; then run wasmtime run --dir=. "$T/$n.wasm" $a; cmp -s "$T/out" "$T/right" || { echo "$n $a: wasmtime says $(tail -c 200 "$T/out") and not $(tail -c 200 "$T/right") $(head -2 "$T/err")"; bad=$((bad + 1)); }; fi
    done
  done < tests/arguments
done
for f in tests/ir/*.ll; do
  n=$(basename "$f" .ll); if [ $# -gt 0 ] && [[ " $* " != *" $n "* ]]; then continue; fi
  count=$((count + 1)); "$T/irwasm" runtime/wyve.ll "$f" runtime/wasi.ll -o "$T/$n.wasm" > "$T/log" 2>&1 || { echo "$n: $(head -3 "$T/log")"; bad=$((bad + 1)); continue; }
  node --no-warnings tests/run.js "$T/$n.wasm" | cmp - "tests/ir/$n.txt" || bad=$((bad + 1))
done
echo "$count runs, $bad wrong"; [ $bad -eq 0 ] && [ $count -gt 0 ]
