# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Unified benchmark entrypoints (zero per-experiment copy-paste recipes).

# Compile and run the AOT -O native hot-path benchmark executable (ADR-0002 proof).
[group('benchmark')]
bench-aot: build
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxc {{ gerbil_runtime_opts }} -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ gerbil_path }}/bin/kontinuum-aot-bench" benchmarks/aot-hotpath-bench.ss
    "{{ gerbil_path }}/bin/kontinuum-aot-bench"

# Compile and run any True-SMP Scheme benchmark under benchmarks/ (single unified runner).
# Examples:
#   just bench-smp benchmarks/smp-qwen25-q4-3b-bench.ss
#   just bench-smp benchmarks/exp1-branching-cow-bench.ss 8 .cache/models/Qwen2.5-3B-Instruct q4_0 auto
[group('benchmark')]
bench-smp script workers="8" model_dir=".cache/models/Qwen2.5-3B-Instruct" dtype="q4_0" backend="auto": build-smp-libs
    @name=$(basename "{{ script }}" .ss); \
    out_bin="{{ gerbil_path }}/bin/kontinuum-${name}"; \
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" \
      DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "$out_bin" "{{ script }}"; \
    KONTINUUM_WORKERS="{{ workers }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" \
      KONTINUUM_DTYPE="{{ dtype }}" KONTINUUM_BACKEND="{{ backend }}" \
      "$out_bin" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Canonical scenario-driven pure-Scheme live HTTP/SSE benchmark suite (ADR-0013 Stage 3B; zero Python).
# Scenarios: all | single-req | spec-coexec | cpu-vs-metal | multi-choice | quant-tiled | tiering-13k.
[group('benchmark')]
bench-suite scenario="all" model="3b" dtype="": build-serve
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxi {{ gerbil_runtime_opts }} benchmarks/kontinuum-suite.ss "{{ scenario }}" "{{ model }}" "{{ dtype }}"
