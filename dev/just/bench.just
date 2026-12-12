# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Benchmark facade on native `gerbil` (CAS, parallel build & test caching ON by default).

[group('benchmark')]
[positional-arguments]
build-benchmarks *args: build-native-lib
    @{{ run_env }} gerbil env gxi build.ss --benchmarks compile "$@"

[group('benchmark')]
[positional-arguments]
test-benchmarks *args: build-benchmarks
    @{{ run_env }} gerbil test t/yanxu/Benchmarks/... "$@"

[group('benchmark')]
bench-aot: build
    @out="{{ GERBIL_PATH }}/bin/kontinuum-aot-bench"; \
    {{ run_env }} gerbil env gxc -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "$out" benchmarks/aot-hotpath-bench.ss; \
    "$out"

[group('benchmark')]
bench-suite scenario="all" model="qwen4-35b-a3b" dtype="": build-serve
    @{{ run_env }} gerbil env gxi benchmarks/kontinuum-suite.ss "{{ scenario }}" "{{ model }}" "{{ dtype }}"

# Run any declarative fixture suite directly against an ALREADY-RUNNING server (ZERO restarts).
[group('benchmark')]
bench-live-suite fixture_dir="benchmarks/temporal-causality/fixtures/live-openai-temporal-causality" server_url="http://127.0.0.1:8080" config_dir=".data/config":
    @{{ run_env }} gerbil env gxi -e '(import :tao3k/kontinuum/std/testing/live-suite-contract :tao3k/kontinuum/std/testing/live-suite-runner) (let* ((t (make-default-live-server-target base-url: "{{ server_url }}" config-dir: "{{ config_dir }}")) (m (load-live-fixture-suite "{{ fixture_dir }}")) (r (run-live-fixture-suite! t m))) (display (format-live-suite-report r)) (unless (live-suite-report-passed? r) (exit 1)))'
