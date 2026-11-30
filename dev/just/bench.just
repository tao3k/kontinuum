# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

aot_bench_bin := gerbil_path + "/bin/kontinuum-aot-bench"
smp_bench_bin := gerbil_path + "/bin/kontinuum-smp-fiber-bench"
smp_coalesced_bin := gerbil_path + "/bin/kontinuum-smp-coalesced-bench"
smp_compare_bin := gerbil_path + "/bin/kontinuum-smp-compare-bench"
smp_metal_bin := gerbil_path + "/bin/kontinuum-smp-metal-bench"
smp_qwen25_bin := gerbil_path + "/bin/kontinuum-smp-qwen25-bench"
smp_qwen25_q4_bin := gerbil_path + "/bin/kontinuum-smp-qwen25-q4-bench"
smp_million_bin := gerbil_path + "/bin/kontinuum-smp-million-bench"
smp_exp1_bin := gerbil_path + "/bin/kontinuum-exp1-branching-bench"
smp_exp2_bin := gerbil_path + "/bin/kontinuum-exp2-rollback-bench"

# Compile and run the AOT -O native hot-path benchmark executable (ADR-0002 proof).
[group('benchmark')]
bench-aot: build
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxc {{ gerbil_runtime_opts }} -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ aot_bench_bin }}" benchmarks/aot-hotpath-bench.ss
    "{{ aot_bench_bin }}"

# Compile and run the multi-core True-SMP Unified-Thread Nursery / Actor / SRFI-226 + C11/Accelerate inference benchmark.
[group('benchmark')]
bench-smp-fiber workers="8": build-smp-libs
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_bench_bin }}" benchmarks/smp-fiber-inference-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_bench_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the True-SMP Coalesced GEMM Batching, PLAS, 152k Bitset & safetensors benchmark.
[group('benchmark')]
bench-smp-coalesced workers="8": build-smp-libs
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_coalesced_bin }}" benchmarks/smp-coalesced-batch-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_coalesced_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the True-SMP SRFI-226 Delimited Continuation vs. vLLM/SGLang head-to-head evidence suite.
[group('benchmark')]
bench-smp-compare workers="8": build-smp-libs
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_compare_bin }}" benchmarks/smp-continuation-vs-vllm-sglang-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_compare_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the True-SMP + Unified Engine MVP-0 benchmark suite.
[group('benchmark')]
bench-smp-metal workers="12": build-smp-libs
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_metal_bin }}" benchmarks/smp-metal-gpu-mvp0-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_metal_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the MVP-1 real HuggingFace Qwen2.5-0.5B-Instruct FP16 + C11 BPE + Semantic Rollback suite.
[group('benchmark')]
bench-smp-qwen25 workers="8" model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-smp-libs
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_qwen25_bin }}" benchmarks/smp-qwen25-metal-mvp1-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ smp_qwen25_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the MVP-2A real HuggingFace Q4_0 (0.5B / 3B / 7B) 0-ULP GPU suite.
[group('benchmark')]
bench-smp-qwen25-q4 workers="8" model_dir=".cache/models/Qwen2.5-3B-Instruct": build-smp-libs
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_qwen25_q4_bin }}" benchmarks/smp-qwen25-q4-3b-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ smp_qwen25_q4_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the Hardware-Adaptive True-SMP Unified-Thread, Actor & Multi-Baseline Continuation suite.
[group('benchmark')]
bench-smp-adaptive workers=GERBIL_BUILD_CORES budget_ms="450": build-smp-libs
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_million_bin }}" benchmarks/smp-million-scale-bench.ss
    MIN_KB=$(( {{ workers }} * 32000 )); [ "$MIN_KB" -gt 256000 ] && MIN_KB=256000; [ "$MIN_KB" -lt 32000 ] && MIN_KB=32000; \
    KONTINUUM_WORKERS="{{ workers }}" KONTINUUM_BUDGET_MS="{{ budget_ms }}" "{{ smp_million_bin }}" "-:p{{ workers }},m${MIN_KB},max-heap=4G"

# Experiment 1: Branching efficiency, COW scaling & memory ceiling probe on real Qwen2.5 (3B Q4_0 default).
[group('benchmark')]
bench-exp1 model_dir=".cache/models/Qwen2.5-3B-Instruct" dtype="q4_0" backend="auto" workers="8": build-smp-libs
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_exp1_bin }}" benchmarks/exp1-branching-cow-bench.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_DTYPE="{{ dtype }}" KONTINUUM_BACKEND="{{ backend }}" "{{ smp_exp1_bin }}" "-:p{{ workers }},max-heap=4G"

# Experiment 2: Rollback benefit & exact 4-bucket cost decomposition (check/restore/recompute/release).
[group('benchmark')]
bench-exp2 model_dir=".cache/models/Qwen2.5-3B-Instruct" dtype="q4_0" backend="auto" workers="8": build-smp-libs
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_exp2_bin }}" benchmarks/exp2-rollback-decomp-bench.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_DTYPE="{{ dtype }}" KONTINUUM_BACKEND="{{ backend }}" "{{ smp_exp2_bin }}" "-:p{{ workers }},max-heap=4G"

# Canonical scenario-driven pure-Scheme live HTTP/SSE benchmark suite (ADR-0013 Stage 3B; zero Python).
# Scenarios: all | single-req | spec-coexec | cpu-vs-metal | tiering-13k; models: 0.5b | 3b | both.
[group('benchmark')]
bench-suite scenario="all" model="0.5b" dtype="": build-serve
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxi {{ gerbil_runtime_opts }} benchmarks/kontinuum-suite.ss "{{ scenario }}" "{{ model }}" "{{ dtype }}"
