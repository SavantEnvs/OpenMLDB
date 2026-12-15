#!/usr/bin/env bash
#
# mayhem/build.sh — build OpenMLDB's hybridse SQL engine with the fuzz sanitizers and link the
# harnesses in mayhem/ against it; then build a few of upstream's own gtest suites with normal
# flags for mayhem/test.sh. Re-runnable and offline: every dependency comes from the prebuilt
# upstream bundle under /opt/toolchains/deps (fetched by mayhem/Dockerfile).
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
# Default parallelism: nproc, capped at one job per 2 GiB of the container's memory limit (cgroup v2
# memory.max). An -O0 ASan+UBSan compile of an LLVM/zetasql-heavy unit takes over 1 GiB, and 16 at
# once get OOM-killed under a 12 GiB cap. An explicit MAYHEM_JOBS wins.
if [ -z "${MAYHEM_JOBS:-}" ]; then
  MAYHEM_JOBS=$(nproc)
  mem=$(cat /sys/fs/cgroup/memory.max 2>/dev/null || echo max)
  if [ "$mem" != max ] && [ "$mem" -gt 0 ] 2>/dev/null; then
    cap=$(( mem / (2 * 1024 * 1024 * 1024) )); [ "$cap" -ge 1 ] || cap=1
    [ "$cap" -lt "$MAYHEM_JOBS" ] && MAYHEM_JOBS=$cap
  fi
fi
: "${COVERAGE_FLAGS=}"
: "${SRC:=/mayhem}"
export CC CXX

DEPS=/opt/toolchains/deps/hybridsql-thirdparty-0.7.1
RAPIDJSON=/opt/toolchains/deps/rapidjson-f54b0e4/src
export PATH="$DEPS/bin:$PATH"   # protoc / swig from the bundle

cd "$SRC"

# contrib/rapidjson is a git submodule (absent in the CI checkout); upstream's CMake would run
# `git submodule update` (network). Fill it from the pinned copy instead.
if [ -z "$(ls -A contrib/rapidjson 2>/dev/null)" ]; then
  mkdir -p contrib/rapidjson && cp -a "$RAPIDJSON/." contrib/rapidjson/
fi

COMMON_CMAKE=(
  -G Ninja -Wno-dev
  -DCMAKE_PREFIX_PATH="$DEPS"
  -DCMAKE_BUILD_TYPE=RelWithDebInfo
  -DCMAKE_PROJECT_openmldb_INCLUDE="$SRC/mayhem/project_include.cmake"
  -DTCMALLOC_ENABLE=OFF -DSQL_PYSDK_ENABLE=OFF -DSQL_JAVASDK_ENABLE=OFF
  -DEXAMPLES_ENABLE=OFF -DEXAMPLES_TESTING_ENABLE=OFF -DBENCHMARK_ENABLE=OFF
)

# 1) Fuzz build (mayhem/fuzzers.cmake links mayhem/lsan_off.cc, which turns LeakSanitizer off, into
#    every fuzz and -standalone binary):
#    the project (hybridse_core + contrib) with the sanitizers, fuzzer coverage and
#    DWARF 3. -O0 keeps the (large, LLVM-heavy) compile inside the build limits.
#    Two UBSan checks are relaxed, nothing else. alignment: hybridse's row format puts a uint32
#    length at byte offset 2 of every row (codec/fe_row_codec.cc RowBuilder::SetBuffer), so each
#    row built or read is a misaligned access by design (benign on x86); it fires on the first row.
#    vptr: it emits typeinfo references for every
#    polymorphic class used, and the bundled LLVM 9 is built -fno-rtti (no typeinfo for
#    llvm::raw_ostream / MemoryBuffer), so the codegen objects would not link. ASan and the rest of
#    UBSan stay on and halting.
cmake -S . -B mayhem/build-fuzz "${COMMON_CMAKE[@]}" \
  -DTESTING_ENABLE=OFF -DHYBRIDSE_TESTING_ENABLE=OFF \
  -DMAYHEM_FUZZ_ENGINE="$LIB_FUZZING_ENGINE" \
  -DMAYHEM_STANDALONE_MAIN="$STANDALONE_FUZZ_MAIN" \
  -DMAYHEM_LSAN_OFF="$SRC/mayhem/lsan_off.cc" \
  -DCMAKE_C_FLAGS_RELWITHDEBINFO="-O0 $DEBUG_FLAGS" -DCMAKE_CXX_FLAGS_RELWITHDEBINFO="-O0 $DEBUG_FLAGS" \
  -DCMAKE_C_FLAGS="$SANITIZER_FLAGS -fno-sanitize=vptr,alignment $DEBUG_FLAGS" \
  -DCMAKE_CXX_FLAGS="$SANITIZER_FLAGS -fno-sanitize=vptr,alignment -fsanitize=fuzzer-no-link $DEBUG_FLAGS"
cmake --build mayhem/build-fuzz -j"$MAYHEM_JOBS" --target mayhem_fuzzers
# Hard links, not copies: each binary is ~450 MB (LLVM + zetasql, -O0, DWARF).
for f in fuzz_sql_plan fuzz_sql_batch fuzz_sql_request fuzz_row_view fuzz_rpc_row; do
  ln -f "mayhem/build-fuzz/mayhem-bin/$f" "$SRC/$f"
  ln -f "mayhem/build-fuzz/mayhem-bin/$f-standalone" "$SRC/$f-standalone"
done

# 2) Test build: ALL of upstream's hybridse gtest suites, i.e. every test that
#    hybridse/src/CMakeLists.txt registers with add_test (what upstream CI runs through
#    `make hybridse-test` -> ctest; 59 of the 61 *_test.cc: sdk/codec_sdk_test is never given a
#    target upstream, benchmark/udf_bm_case_test only with BENCHMARK_ENABLE), with normal flags (no sanitizers) for mayhem/test.sh. Stripped
#    like upstream CI does (TESTING_ENABLE_STRIP=ON): each binary statically links LLVM + zetasql.
#    -Wno-enum-constexpr-conversion: the bundle's boost mpl headers (pulled in by
#    testing/engine_test_base.cc and several vm/ tests) cast out-of-range values to enums in
#    constant expressions, which clang >= 16 makes an error by default (gcc, upstream's compiler,
#    accepts it). A diagnostic flag only; no code changes.
cmake -S . -B mayhem/build-test "${COMMON_CMAKE[@]}" \
  -DTESTING_ENABLE=ON -DHYBRIDSE_TESTING_ENABLE=ON -DTESTING_ENABLE_STRIP=ON \
  -DMAYHEM_FUZZ_ENGINE= \
  -DCMAKE_C_FLAGS_RELWITHDEBINFO="-O0 -g" -DCMAKE_CXX_FLAGS_RELWITHDEBINFO="-O0 -g" \
  -DCMAKE_C_FLAGS="$COVERAGE_FLAGS" -DCMAKE_CXX_FLAGS="$COVERAGE_FLAGS -Wno-enum-constexpr-conversion"
mapfile -t HS_TESTS < <(ctest --test-dir mayhem/build-test/hybridse -N | sed -n 's/^ *Test *#[0-9]*: *//p')
[ "${#HS_TESTS[@]}" -gt 0 ] || { echo "no hybridse tests registered" >&2; exit 1; }
# Plus upstream's src/codec/codec_test (the row-view harness's code) and
# src/codec/sql_rpc_row_codec_test (the rpc-row harness's code), which mayhem/fuzzers.cmake links
# against just the libraries they use (target mayhem_src_tests).
cmake --build mayhem/build-test -j"$MAYHEM_JOBS" --target "${HS_TESTS[@]}" mayhem_src_tests
# The list mayhem/test.sh runs: one binary per line, relative to mayhem/build-test.
( cd mayhem/build-test
  for t in "${HS_TESTS[@]}"; do
    bin=$(find hybridse/src -type f -name "$t" -perm -u+x | head -n1)
    [ -n "$bin" ] || { echo "test binary $t not built" >&2; exit 1; }
    echo "$bin"
  done
  find mayhem-src-tests -type f -perm -u+x | sort ) > mayhem/build-test/mayhem-tests.txt
