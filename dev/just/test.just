# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Unified test & verification entrypoints built directly on `gerbil test` and
# a single parameterized True-SMP script runner (zero per-feature copy-paste).

# Run the Yuanxu layout admission gate + Loader-owned module suites via `gerbil test`.
[group('test')]
test pattern="t/yanxu/...": build
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gerbil {{ gerbil_runtime_opts }} test -v 3 t/integration/module-publication/loader-ownership-test.ss "{{ pattern }}"

# Run pure-Scheme True-SMP server unit suites via `gerbil test` (no model weights or serve binary relink required).
[group('test')]
test-server-unit pattern="t/integration/server/*-test.ss": build-serve-libs
    @test -n "{{ smp_gerbil_bin }}" || { echo "ERR: True-SMP Gerbil toolchain not found (set KONTINUUM_SMP_GERBIL_BIN)"; exit 1; }
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" \
      DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" \
      GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ justfile_directory() }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gerbil" -:p1,max-heap={{ gerbil_max_heap }},debug=q test -v 4 {{ pattern }} </dev/null

# Run live HTTP/SSE integration suites under t/integration/http/ via `gerbil test`.
# Pass explicit suite paths to narrow scope, e.g.:
#   just test-e2e t/integration/http/sealed-mxfp4-e2e-test.ss
[group('test')]
test-e2e *suites: build-serve
    @targets="{{ suites }}"; \
    if [ -z "$targets" ]; then \
      targets="t/integration/http/sealed-openai-e2e-test.ss t/integration/http/sealed-governance-stress-e2e-test.ss t/integration/http/sealed-kv-quant-e2e-test.ss t/integration/http/sealed-disk-kv-e2e-test.ss"; \
    fi; \
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gerbil {{ gerbil_runtime_opts }} test -v 3 $targets

# Execute the RFC 0001 Phase-0 verification scenario through the Yuanxu Scenarios mount.
[group('verification')]
verify-phase0: build
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxi {{ gerbil_runtime_opts }} -e '(import (only-in :clan/poo/object .get) :tao3k/kontinuum/init) ((.get (.get Scenarios mvp-phase0) run-phase0-verification))'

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
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      "{{ script }}"; \
    KONTINUUM_SERVE_BIN="{{ gerbil_path }}/bin/kontinuum-serve" KONTINUUM_MODEL_DIR="{{ model_dir }}" \
      "$out_bin" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"
