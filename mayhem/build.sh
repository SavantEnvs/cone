#!/usr/bin/env bash
#
# mayhem/build.sh — build conec's front end (everything but LLVM code generation) as two sanitized
# AFL file-input targets, and the same front end with normal flags for test.sh.
#
# conec needs LLVM 23.1, which neither Debian nor the base image has, and only compiler/c/genllvm/
# includes it. So conec.c and every other source of upstream's CMakeLists.txt except genllvm/ are built
# as is, and mayhem/gen_stubs.c stands in for genllvm/ (it is reached only after analysis succeeds).
# Only the llvm-c headers (llvm-19-dev, installed by the Dockerfile) are needed to compile ir.h.
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS MAYHEM_JOBS COVERAGE_FLAGS
: "${SRC:=/mayhem}"
cd "$SRC"

OUT="$SRC/mayhem/out"
LLVM_INC=/usr/lib/llvm-19/include
mkdir -p "$OUT/fuzz" "$OUT/normal"

# conec's own source list, from upstream's CMakeLists.txt, minus genllvm/ and the generated file
SOURCES=$(grep -o 'compiler/c/[A-Za-z0-9_/]*\.c' CMakeLists.txt | grep -v '^compiler/c/genllvm/')

# The --explain table is generated from error.h at build time, as upstream's CMake does
cmake -DERROR_H="$SRC/compiler/c/shared/error.h" -DEXPLAIN_DIR="$SRC/compiler/c/doc/diagnostics/explain" \
      -DOUT="$OUT/explaintexts.c" -P "$SRC/tools/explain_gen.cmake" >/dev/null

# Compile one flavour: <dir> <compiler> <flags...>. Objects are recompiled only when stale (make-style),
# so a re-run is cheap and idempotent.
build_flavour() {
  local dir="$1" cc="$2"; shift 2
  local objs=() pids=() f o defs
  for f in $SOURCES mayhem/gen_stubs.c "$OUT/explaintexts.c" ${EXTRA_SOURCES:-}; do
    defs=""; [ "$f" != compiler/c/conec.c ] || defs="${MAIN_DEFS:-}"
    o="$dir/$(echo "${f#"$SRC/"}" | tr / _).o"
    objs+=("$o")
    if [ ! -f "$o" ] || [ "$f" -nt "$o" ]; then
      while [ "$(jobs -rp | wc -l)" -ge "$MAYHEM_JOBS" ]; do wait -n; done
      "$cc" "$@" -c -I"$SRC/compiler/c" -I"$LLVM_INC" -DCONE_PACKAGES_DIR="\"$SRC/packages/\"" $defs "$f" -o "$o" &
    fi
  done
  wait
  printf '%s\n' "${objs[@]}" > "$dir/objs.txt"
}

# The fuzz binary's entry point is mayhem/fuzz_main.c (`conec <cone|conebuild> <file>`): conec picks its mode
# from the source path's extension and Mayhem stages the fuzzed input with none (the fuzzing phase hit
# only the ~2.1k edges of the "unknown extension" error, the same for every input and both targets).
# 1) Fuzz binaries: the whole front end sanitized (AFL instrumentation + ASan/UBSan), DWARF 3.
#    AFL is the engine: conec reads its input from a file and exits on error, so it cannot run in-process.
#    One UBSan check is relaxed, and only when sanitizing: nonnull-attribute. Upstream's flow analysis calls
#    memcpy(dst, src, 0) with a NULL src (compiler/c/ir/flowpath.c:6740, a zero-length list) on the first
#    valid program it checks, which would halt every input; a zero-length memcpy reads nothing. ASan and the
#    rest of UBSan stay on and halting.
AFLCC=afl-clang-fast
# Mayhem reads AFL's classic 64 KiB coverage map. conec's ~100k edges make the default PCGUARD mode size the
# map at 2 MiB, and Mayhem then sees only the slice of it below 64 KiB (243 edges on every run, whatever the
# input). CLASSIC mode hashes block ids into the standard 64 KiB map (about 30k edges seen on one program).
export AFL_LLVM_INSTRUMENT=CLASSIC
RELAX=""; [ -z "$SANITIZER_FLAGS" ] || RELAX="-fno-sanitize=nonnull-attribute"
EXTRA_SOURCES=mayhem/fuzz_main.c MAIN_DEFS=-Dmain=conec_main \
  build_flavour "$OUT/fuzz" "$AFLCC" -O1 $SANITIZER_FLAGS $RELAX $DEBUG_FLAGS
"${CXX:-clang++}" $SANITIZER_FLAGS $DEBUG_FLAGS -c mayhem/lsan_off.cc -o "$OUT/fuzz/lsan_off.o"
$AFLCC $SANITIZER_FLAGS $DEBUG_FLAGS $(cat "$OUT/fuzz/objs.txt") "$OUT/fuzz/lsan_off.o" -lm -o "$OUT/conec"

unset AFL_LLVM_INSTRUMENT

# 2) The oracle build for test.sh: normal flags, no sanitizers, plain clang
build_flavour "$OUT/normal" "${CC:-clang}" -O1 $COVERAGE_FLAGS
"${CC:-clang}" $COVERAGE_FLAGS $(cat "$OUT/normal/objs.txt") -lm -o "$OUT/conec-normal"

ls -l "$OUT/conec" "$OUT/conec-normal"
