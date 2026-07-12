#!/usr/bin/env bash
#
# mayhem/build.sh — build duc's libFuzzer harness + standalone reproducer + the functional test oracle.
#
# Runs inside the commit image (mayhem/Dockerfile) as `mayhem` in /mayhem. The base image exports the
# build contract (CC, CXX, LIB_FUZZING_ENGINE, SANITIZER_FLAGS, DEBUG_FLAGS, SRC, STANDALONE_FUZZ_MAIN).
#
# Produces:
#   /mayhem/fuzz_duc              instrumented libFuzzer harness (ASan+UBSan+fuzzer, DWARF<4)
#   /mayhem/fuzz_duc-standalone   run-once reproducer (same code, StandaloneFuzzTargetMain, no libFuzzer)
#   $SRC/duc                      the NORMAL (unsanitized) duc CLI — the oracle test.sh runs
set -euo pipefail

# clang rejects SOURCE_DATE_EPOCH='' (empty) — it must be unset or a valid integer.
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${STANDALONE_FUZZ_MAIN:=/opt/mayhem/StandaloneFuzzTargetMain.c}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"

# Tokyocabinet backend — the backend the original integration fuzzed (parity) and the format of the
# committed seed corpus (mayhem/duc/testsuite/tokyocabinet.db).
CONFIGURE_ARGS="--disable-ui --disable-cairo --disable-x11 --with-db-backend=tokyocabinet"
TC_CFLAGS="$(pkg-config --cflags tokyocabinet)"
TC_LIBS="$(pkg-config --libs tokyocabinet)"

# The subset of libduc that the "info" read path needs. Compiled directly (duc builds no standalone
# libduc archive — everything links into the CLI), instrumented, so ASan/UBSan see the deserializer.
LIBDUC_SRCS="src/libduc/buffer.c src/libduc/canonicalize.c src/libduc/db.c src/libduc/db-tokyo.c \
             src/libduc/dir.c src/libduc/duc.c src/libduc/index.c src/libduc/list.c src/libduc/varint.c"
HARNESS_INCLUDES="-I$SRC -Isrc/libduc"

# 1) Generate config.h + the autotools build files (needed by both the oracle build and the harness,
#    which #include "config.h"). autoreconf is idempotent; re-running it offline is a no-op.
autoreconf -fi

# 2) NORMAL oracle build: the unsanitized `./duc` CLI that mayhem/test.sh exercises. Independent clean
#    flags (only $COVERAGE_FLAGS, empty by default) so the functional oracle never false-fails on benign
#    UB. This also regenerates config.h for the harness compile below.
#    `env -u` strips any inherited sanitizer CFLAGS/LDFLAGS from the outer build environment.
env -u CFLAGS -u LDFLAGS ./configure $CONFIGURE_ARGS CC="$CC" CFLAGS="$COVERAGE_FLAGS" LDFLAGS="$COVERAGE_FLAGS"
make -j"$MAYHEM_JOBS"

# 3) Instrumented libFuzzer harness — compile the harness + the libduc read path with sanitizers,
#    link the fuzzing engine.
# shellcheck disable=SC2086
"$CC" $SANITIZER_FLAGS $DEBUG_FLAGS $LIB_FUZZING_ENGINE $HARNESS_INCLUDES $TC_CFLAGS \
    mayhem/fuzz_duc.c $LIBDUC_SRCS \
    $TC_LIBS -lm -o /mayhem/fuzz_duc

# 4) Standalone reproducer — same objects, StandaloneFuzzTargetMain instead of the libFuzzer engine.
# shellcheck disable=SC2086
"$CC" $SANITIZER_FLAGS $DEBUG_FLAGS $HARNESS_INCLUDES $TC_CFLAGS \
    "$STANDALONE_FUZZ_MAIN" mayhem/fuzz_duc.c $LIBDUC_SRCS \
    $TC_LIBS -lm -o /mayhem/fuzz_duc-standalone

echo "build.sh: done — /mayhem/fuzz_duc, /mayhem/fuzz_duc-standalone, $SRC/duc"
