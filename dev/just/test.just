# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Unified test & verification entrypoints built directly on `gerbil test` and
# a single parameterized True-SMP script runner (zero per-feature copy-paste).

# Run the Yuanxu layout admission gate + Loader-owned module suites via `gerbil test`.
[group('test')]
test pattern="t/yanxu/...": build
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gerbil {{ gerbil_runtime_opts }} test -v 3 t/integration/module-publication/loader-ownership-test.ss "{{ pattern }}"

# Run pure-Scheme True-SMP server unit suites in process-isolated parallel workers
# (no model weights or 55MB serve binary relink required; single-file patterns run directly).
[private]
_run-server-unit pattern="t/integration/server/*-test.ss":
    @set -euo pipefail; \
    test -n "{{ smp_gerbil_bin }}" || { echo "ERR: True-SMP Gerbil toolchain not found (set KONTINUUM_SMP_GERBIL_BIN)"; exit 1; }; \
    files=(); \
    for f in {{ pattern }}; do [ -f "$f" ] && files+=("$f"); done; \
    if [ "${#files[@]}" -eq 0 ]; then echo "ERR: No server unit test files matched: {{ pattern }}" >&2; exit 1; fi; \
    if [ "${#files[@]}" -eq 1 ]; then \
      GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" \
        DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" \
        GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ justfile_directory() }}" {{ darwin_env }} \
        "{{ smp_gerbil_bin }}/gerbil" -:p1,max-heap={{ gerbil_max_heap }},debug=q test -v 4 "${files[0]}" </dev/null; \
      exit 0; \
    fi; \
    tmpd=$(mktemp -d /tmp/kont-srv-unit-XXXXXX); trap 'rm -rf "$tmpd"' EXIT; \
    printf '%s\n' "${files[@]}" | {{ darwin_env }} \
      GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" \
      DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" \
      GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ justfile_directory() }}" \
      xargs -P "{{ test_workers }}" -n 1 bash -c ' \
      set -uo pipefail; f="$1"; out="'"$tmpd"'/$(basename "$f").log"; \
      "{{ smp_gerbil_bin }}/gerbil" -:p1,max-heap={{ gerbil_max_heap }},debug=q test -v 3 "$f" </dev/null >"$out" 2>&1; \
      rc=$?; \
      if [ "$rc" -ne 0 ]; then \
        echo "FAIL ($rc): $f" >&2; cat "$out" >&2; exit "$rc"; \
      fi; \
      echo "OK: $f"' _; \
    echo "SERVER_UNIT_PARALLEL_OK (suites=${#files[@]} workers={{ test_workers }})"

[group('test')]
test-server-unit pattern="t/integration/server/*-test.ss": build-serve-libs (_run-server-unit pattern)

# Run live HTTP/SSE integration suites under t/integration/http/ in parallel workers
# (all suites bind ephemeral OS ports and PID-scoped temp dirs; single suite runs directly).
[private]
_run-e2e *suites:
    @set -euo pipefail; \
    targets="{{ suites }}"; \
    if [ -z "$targets" ]; then \
      targets="t/integration/http/sealed-openai-e2e-test.ss t/integration/http/sealed-governance-stress-e2e-test.ss t/integration/http/sealed-kv-quant-e2e-test.ss t/integration/http/sealed-disk-kv-e2e-test.ss"; \
    fi; \
    files=(); for f in $targets; do files+=("$f"); done; \
    if [ "${#files[@]}" -eq 1 ]; then \
      GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
        gerbil {{ gerbil_runtime_opts }} test -v 3 "${files[0]}"; \
      exit 0; \
    fi; \
    tmpd=$(mktemp -d /tmp/kont-e2e-par-XXXXXX); trap 'rm -rf "$tmpd"' EXIT; \
    printf '%s\n' "${files[@]}" | {{ darwin_env }} \
      GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" \
      xargs -P "{{ e2e_workers }}" -n 1 bash -c ' \
      set -uo pipefail; f="$1"; out="'"$tmpd"'/$(basename "$f").log"; \
      gerbil {{ gerbil_runtime_opts }} test -v 3 "$f" >"$out" 2>&1; \
      rc=$?; \
      if [ "$rc" -ne 0 ]; then \
        echo "FAIL ($rc): $f" >&2; cat "$out" >&2; exit "$rc"; \
      fi; \
      echo "OK: $f"' _; \
    echo "E2E_PARALLEL_OK (suites=${#files[@]} workers={{ e2e_workers }})"

[group('test')]
test-e2e *suites: build-serve (_run-e2e suites)

# Fast parallel inner-loop gate (NO 55MB serve binary relink):
#   Wave 1 (parallel): build-serve-libs || verify-portable-c11
#   Wave 2 (parallel): 36/36 process-isolated server unit suites (zero redundant rebuild)
[group('test')]
verify-fast pattern="t/integration/server/*-test.ss":
    @set -euo pipefail; \
    tmpd=$(mktemp -d /tmp/kont-verify-fast-XXXXXX); trap 'rm -rf "$tmpd"' EXIT; \
    just --justfile "{{ justfile() }}" build-serve-libs >"$tmpd/libs.log" 2>&1 & p_libs=$!; \
    just --justfile "{{ justfile() }}" verify-portable-c11 >"$tmpd/c11.log" 2>&1 & p_c11=$!; \
    fail=0; wait "$p_libs" || fail=1; wait "$p_c11" || fail=1; \
    cat "$tmpd/c11.log"; \
    if [ "$fail" -ne 0 ]; then cat "$tmpd/libs.log" >&2; exit 1; fi; \
    just --justfile "{{ justfile() }}" _run-server-unit "{{ pattern }}"; \
    echo "VERIFY_FAST_ALL_OK"

# Full parallel developer verification DAG (replaces serial `build-serve && test-server-unit && verify-portable-c11 && test-e2e`):
#   Wave 1 (parallel): build-serve || verify-portable-c11 (100% disjoint directories)
#   Wave 2 (parallel, zero redundant rebuild): _run-server-unit (36/36) || _run-e2e
[group('test')]
verify-dev *e2e_suites:
    @set -euo pipefail; \
    tmpd=$(mktemp -d /tmp/kont-verify-dev-XXXXXX); trap 'rm -rf "$tmpd"' EXIT; \
    just --justfile "{{ justfile() }}" build-serve >"$tmpd/serve.log" 2>&1 & p_serve=$!; \
    just --justfile "{{ justfile() }}" verify-portable-c11 >"$tmpd/c11.log" 2>&1 & p_c11=$!; \
    fail=0; wait "$p_serve" || fail=1; wait "$p_c11" || fail=1; \
    cat "$tmpd/c11.log"; \
    if [ "$fail" -ne 0 ]; then cat "$tmpd/serve.log" >&2; exit 1; fi; \
    just --justfile "{{ justfile() }}" _run-server-unit >"$tmpd/srv.log" 2>&1 & p_srv=$!; \
    just --justfile "{{ justfile() }}" _run-e2e {{ e2e_suites }} >"$tmpd/e2e.log" 2>&1 & p_e2e=$!; \
    wait "$p_srv" || fail=1; wait "$p_e2e" || fail=1; \
    cat "$tmpd/srv.log"; cat "$tmpd/e2e.log"; \
    if [ "$fail" -ne 0 ]; then exit 1; fi; \
    echo "VERIFY_DEV_ALL_OK"

# Execute the RFC 0001 Phase-0 verification scenario through the Yuanxu Scenarios mount.
[group('verification')]
verify-phase0: build
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxi {{ gerbil_runtime_opts }} -e '(import (only-in :clan/poo/object .get) :tao3k/kontinuum/init) ((.get (.get Scenarios bootstrap-baseline) run-phase0-verification))'

# Compile & run any True-SMP verification script under benchmarks/ (single unified runner).
# Example: just verify-script benchmarks/production-serve-ensemble-cluster-verify.ss
[group('verification')]
verify-script script model_dir=".cache/models/Qwen2.5-3B-Instruct" workers="4": build-serve
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    @name=$(basename "{{ script }}" .ss); \
    out_bin="{{ gerbil_path }}/bin/kontinuum-${name}"; \
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" \
      DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" \
      GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe -o "$out_bin" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      "{{ script }}"; \
    KONTINUUM_SERVE_BIN="{{ gerbil_path }}/bin/kontinuum" KONTINUUM_MODEL_DIR="{{ model_dir }}" \
      "$out_bin" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"


# Keep the v1 actor and cluster verification entry points on the packaged SMP runtime.
[group('verification')]
verify-actor-protocol model_dir=".cache/models/Qwen2.5-0.5B-Instruct" workers="8": (verify-script "benchmarks/concurrency-runtime-verify.ss" model_dir workers) (verify-script "benchmarks/model-spec-and-continuation-repair-verify.ss" model_dir workers)

[group('verification')]
verify-distributed-cluster model_dir=".cache/models/Qwen2.5-0.5B-Instruct" workers="4": (verify-script "benchmarks/distributed-cluster-e2e-verify.ss" model_dir workers)
