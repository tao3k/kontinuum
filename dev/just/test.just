# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Unified test entrypoints directly on native `gerbil test --parallel --isolate`
# (built-in parallel workers, zygote pool & content-addressed test cache).

[group('test')]
test pattern="t/yanxu/...": build
    {{ std_env }} gerbil {{ gerbil_runtime_opts }} test --parallel "{{ test_workers }}" --isolate -v 3 \
      t/integration/module-publication/loader-ownership-test.ss "{{ pattern }}"

[private]
_run-server-unit pattern="t/integration/server/...":
    @test -n "{{ smp_gerbil_bin }}" || { echo "ERR: True-SMP Gerbil toolchain not found (set KONTINUUM_SMP_GERBIL_BIN)"; exit 1; }
    {{ smp_env }} "{{ smp_gerbil_bin }}/gerbil" test --parallel "{{ test_workers }}" --isolate -v 3 {{ pattern }}

[group('test')]
test-server-unit pattern="t/integration/server/...": build-serve-libs (_run-server-unit pattern)

[private]
_run-e2e *suites:
    {{ std_env }} gerbil {{ gerbil_runtime_opts }} test --parallel "{{ e2e_workers }}" --isolate -v 3 \
      {{ if suites == "" { "t/integration/http/..." } else { suites } }}

[group('test')]
test-e2e *suites: build-serve (_run-e2e suites)

[private]
_par2 a b:
    @tmpd=$(mktemp -d /tmp/kont-par-XXXXXX); trap 'rm -rf "$tmpd"' EXIT; \
    just --justfile "{{ justfile() }}" {{ a }} >"$tmpd/a.log" 2>&1 & pa=$!; \
    just --justfile "{{ justfile() }}" {{ b }} >"$tmpd/b.log" 2>&1 & pb=$!; \
    fail=0; wait "$pa" || fail=1; wait "$pb" || fail=1; \
    cat "$tmpd/b.log"; [ "$fail" -eq 0 ] || { cat "$tmpd/a.log" >&2; exit 1; }

[group('test')]
verify-fast pattern="t/integration/server/...": (_par2 "build-serve-libs" "verify-portable-c11") (_run-server-unit pattern)
    @echo "VERIFY_FAST_ALL_OK"

[group('test')]
verify-dev *e2e_suites: (_par2 "build-serve" "verify-portable-c11")
    @just --justfile "{{ justfile() }}" _par2 "_run-server-unit" "_run-e2e {{ e2e_suites }}"
    @echo "VERIFY_DEV_ALL_OK"

[group('verification')]
verify-phase0: build
    {{ std_env }} gxi {{ gerbil_runtime_opts }} -e '(import (only-in :clan/poo/object .get) :tao3k/kontinuum/init) ((.get (.get Scenarios bootstrap-baseline) run-phase0-verification))'

[group('verification')]
verify-script script model_dir=".cache/models/Qwen2.5-3B-Instruct" workers="4": build-serve
    @test -x "{{ smp_gerbil_bin }}/gxc" || { echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; }
    @out="{{ gerbil_path }}/bin/kontinuum-$(basename "{{ script }}" .ss)"; \
    {{ smp_env }} "{{ smp_gerbil_bin }}/gxc" -O -exe -o "$out" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512{{ smp_cc_extra }}" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_ld_extra }}" "{{ script }}"; \
    KONTINUUM_SERVE_BIN="{{ gerbil_path }}/bin/kontinuum" KONTINUUM_MODEL_DIR="{{ model_dir }}" "$out" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

[group('verification')]
verify-actor-protocol model_dir=".cache/models/Qwen2.5-0.5B-Instruct" workers="8": (verify-script "benchmarks/concurrency-runtime-verify.ss" model_dir workers) (verify-script "benchmarks/model-spec-and-continuation-repair-verify.ss" model_dir workers)

[group('verification')]
verify-distributed-cluster model_dir=".cache/models/Qwen2.5-0.5B-Instruct" workers="4": (verify-script "benchmarks/distributed-cluster-e2e-verify.ss" model_dir workers)
