# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Unified benchmark entrypoints (Yuanxu `.make-spec-for` + native `gerbil test --parallel` + CAS).

[group('benchmark')]
build-benchmarks *args:
    {{ std_env }} gxi build.ss --benchmarks compile --cas {{ args }}

[group('benchmark')]
test-benchmarks *args: build-benchmarks
    {{ std_env }} gerbil {{ gerbil_runtime_opts }} test --parallel "{{ test_workers }}" --isolate -v 3 t/yanxu/Benchmarks/... {{ args }}

[group('benchmark')]
bench-aot: build
    {{ std_env }} gxc {{ gerbil_runtime_opts }} -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ gerbil_path }}/bin/kontinuum-aot-bench" benchmarks/aot-hotpath-bench.ss
    "{{ gerbil_path }}/bin/kontinuum-aot-bench"

[group('benchmark')]
bench-smp script workers="8" model_dir=".cache/models/Qwen4-35B-A3B" dtype="q4_0" backend="auto": build-smp-libs
    @out="{{ gerbil_path }}/bin/kontinuum-$(basename "{{ script }}" .ss)"; \
    {{ smp_env }} "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" -o "$out" "{{ script }}"; \
    KONTINUUM_WORKERS="{{ workers }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_DTYPE="{{ dtype }}" KONTINUUM_BACKEND="{{ backend }}" \
      "$out" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

[group('benchmark')]
bench-suite scenario="all" model="qwen4-35b-a3b" dtype="": build-serve
    {{ std_env }} gxi {{ gerbil_runtime_opts }} benchmarks/kontinuum-suite.ss "{{ scenario }}" "{{ model }}" "{{ dtype }}"

# Run any declarative fixture suite directly against an ALREADY-RUNNING server (ZERO restarts!).
[group('benchmark')]
bench-live-suite fixture_dir="benchmarks/temporal-causality/fixtures/live-openai-temporal-causality" server_url="http://127.0.0.1:8080" config_dir=".data/config":
    {{ std_env }} gxi {{ gerbil_runtime_opts }} -e '(import :tao3k/kontinuum/std/testing/live-suite-contract :tao3k/kontinuum/std/testing/live-suite-runner) (let* ((t (make-default-live-server-target base-url: "{{ server_url }}" config-dir: "{{ config_dir }}")) (m (load-live-fixture-suite "{{ fixture_dir }}")) (r (run-live-fixture-suite! t m))) (display (format-live-suite-report r)) (unless (live-suite-report-passed? r) (exit 1)))'
