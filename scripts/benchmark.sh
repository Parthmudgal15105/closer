#!/bin/bash
# Optimized, read-only native benchmarks; no test executable enters the app bundle.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p "$PWD/build"
OUT=$(mktemp -d "$PWD/build/closer-benchmark.XXXXXX")
trap 'rm -rf "$OUT"' EXIT
PLATFORM_SOURCE=${CLOSER_BENCH_PLATFORM_SOURCE:-Sources/CloserPlatform/MacApplication.swift}
STORE_SOURCE=${CLOSER_BENCH_STORE_SOURCE:-Sources/Closer/AppStore.swift}
swiftc -swift-version 6 -O -parse-as-library -emit-library -emit-module -module-name CloserCore Sources/CloserCore/*.swift -o "$OUT/libCloserCore.dylib" -emit-module-path "$OUT/CloserCore.swiftmodule"
swiftc -swift-version 6 -O -parse-as-library -emit-library -emit-module -module-name CloserPlatform "$PLATFORM_SOURCE" -I "$OUT" -L "$OUT" -lCloserCore -o "$OUT/libCloserPlatform.dylib" -emit-module-path "$OUT/CloserPlatform.swiftmodule" -Xlinker -rpath -Xlinker "$OUT"
swiftc -swift-version 6 -O -parse-as-library "$STORE_SOURCE" Benchmarks/Performance.swift -I "$OUT" -L "$OUT" -lCloserCore -lCloserPlatform -o "$OUT/CloserBenchmark" -Xlinker -rpath -Xlinker "$OUT"
if [[ -n "${CLOSER_BENCH_SAMPLE:-}" ]]; then
    "$OUT/CloserBenchmark" &
    BENCH_PID=$!
    sleep 2
    /usr/bin/sample "$BENCH_PID" 1 -file "$CLOSER_BENCH_SAMPLE" >/dev/null 2>&1 || true
    wait "$BENCH_PID"
else
    "$OUT/CloserBenchmark"
fi
