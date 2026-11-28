# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

set shell := ["bash", "-euo", "pipefail", "-c"]

# Auto-detect optimal build parallelism for the host (P-cores on Apple Silicon, nproc on Linux).
export GERBIL_BUILD_CORES := env_var_or_default("GERBIL_BUILD_CORES", `sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4`)
gerbil_max_heap := env_var_or_default("KONTINUUM_MAX_HEAP", "2G")
gerbil_runtime_opts := "-:max-heap=" + gerbil_max_heap + ",debug=q"
export GAMBOPT := env_var_or_default("GAMBOPT", "max-heap=" + gerbil_max_heap + ",debug=q")

gerbil_path := env_var_or_default("GERBIL_PATH", justfile_directory() + "/.gerbil")

# Reuse a pre-built downstream tao3k/agentic-ai-lab cohort when available; fall back to local .gerbil.
default_lab_root := if path_exists("/Users/guangtao/ghq/github.com/hardenedlinux/deterministic-engineering-qnt/.gerbil/pkg/github.com/tao3k/agentic-ai-lab.tag") == "true" { "/Users/guangtao/ghq/github.com/hardenedlinux/deterministic-engineering-qnt/.gerbil" } else { gerbil_path }
lab_cohort_root := env_var_or_default("AGENTIC_AI_LAB_GERBIL_PATH", default_lab_root)
kontinuum_loadpath := gerbil_path + "/lib:" + lab_cohort_root + "/lib:" + justfile_directory()

# Optional true-SMP Gerbil toolchain (:std/sync/nursery, :std/sync/channel, :std/control SRFI-226, :std/actor/nursery, :std/sync/atomic).
default_smp_bin := if path_exists("/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/worktrees/gerbil-smp/build/bin/gxc") == "true" { "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/worktrees/gerbil-smp/build/bin" } else { "" }
smp_gerbil_bin := env_var_or_default("KONTINUUM_SMP_GERBIL_BIN", default_smp_bin)
smp_gerbil_home := if smp_gerbil_bin != "" { parent_directory(smp_gerbil_bin) } else { "" }
smp_gsc_bin := if smp_gerbil_bin != "" { smp_gerbil_bin + "/gsc" } else { "" }
smp_rpath := if smp_gerbil_home != "" { " -Wl,-rpath," + smp_gerbil_home + "/lib" } else { "" }
smp_lib_dir := gerbil_path + "/smp-lib"
smp_bench_bin := gerbil_path + "/bin/kontinuum-smp-fiber-bench"
smp_coalesced_bin := gerbil_path + "/bin/kontinuum-smp-coalesced-bench"
smp_compare_bin := gerbil_path + "/bin/kontinuum-smp-compare-bench"
smp_metal_bin := gerbil_path + "/bin/kontinuum-smp-metal-bench"
smp_qwen25_bin := gerbil_path + "/bin/kontinuum-smp-qwen25-bench"
smp_qwen25_q4_bin := gerbil_path + "/bin/kontinuum-smp-qwen25-q4-bench"
smp_million_bin := gerbil_path + "/bin/kontinuum-smp-million-bench"
smp_exp1_bin := gerbil_path + "/bin/kontinuum-exp1-branching-bench"
smp_exp2_bin := gerbil_path + "/bin/kontinuum-exp2-rollback-bench"
smp_serve_bin := gerbil_path + "/bin/kontinuum-serve"

homebrew_openssl := `if command -v brew >/dev/null 2>&1; then brew --prefix openssl@3 2>/dev/null || true; fi`
darwin_env := if os() == "macos" { "env -u SDKROOT -u DEVELOPER_DIR -u CPATH -u LIBRARY_PATH COMPILER_PATH=/usr/bin CPATH='" + homebrew_openssl + "/include' LIBRARY_PATH='" + homebrew_openssl + "/lib'" } else { "env" }

native_runtime_dir := gerbil_path + "/runtime"
native_lib_ext := if os() == "macos" { "dylib" } else { "so" }
native_lib_path := native_runtime_dir + "/libkontinuum_substrate." + native_lib_ext
aot_bench_bin := gerbil_path + "/bin/kontinuum-aot-bench"

[group('discovery')]
default:
    @just --list

[private]
prepare-store:
    mkdir -p "{{ gerbil_path }}/lib" "{{ smp_lib_dir }}" "{{ gerbil_path }}/bin" "{{ native_runtime_dir }}"
    if [ ! -e "{{ gerbil_path }}/pkg" ] && [ "{{ lab_cohort_root }}" != "{{ gerbil_path }}" ] && [ -d "{{ lab_cohort_root }}/pkg" ]; then ln -s "{{ lab_cohort_root }}/pkg" "{{ gerbil_path }}/pkg"; fi

# Install standalone dependency cohort via agentic-ai-lab (Gerbil package root).
[group('dependency')]
deps:
    mkdir -p "{{ gerbil_path }}"
    if [ -L "{{ gerbil_path }}/pkg" ]; then rm "{{ gerbil_path }}/pkg"; fi
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} deps --install

# Build the audited C11 + Apple Accelerate + Metal GPU substrate library and Gerbil FFI bindings (ADR-0002).
[group('build')]
build-substrate: prepare-store
    if [ "$(uname -s)" = "Darwin" ]; then \
      for src in kontinuum_topology kontinuum_arena kontinuum_scheduler kontinuum_transformer kontinuum_safetensors kontinuum_q4_loader kontinuum_bpe_loader kontinuum_bpe_encode; do \
        {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra -fPIC -c \
          -I"{{ justfile_directory() }}/csrc" \
          -DKONT_ENABLE_ACCELERATE -DKONT_ENABLE_METAL \
          "{{ justfile_directory() }}/csrc/${src}.c" \
          -o "{{ native_runtime_dir }}/${src}.o"; \
      done; \
      for msrc in kontinuum_metal_runtime kontinuum_metal_exec; do \
        {{ darwin_env }} cc -O3 -fobjc-arc -Wall -Wextra -fPIC -c \
          -I"{{ justfile_directory() }}/csrc" \
          -I"{{ justfile_directory() }}/csrc/metal" \
          -DKONT_ENABLE_METAL \
          "{{ justfile_directory() }}/csrc/metal/${msrc}.m" \
          -o "{{ native_runtime_dir }}/${msrc}.o"; \
      done; \
      {{ darwin_env }} cc -shared \
        "{{ native_runtime_dir }}/kontinuum_topology.o" \
        "{{ native_runtime_dir }}/kontinuum_arena.o" \
        "{{ native_runtime_dir }}/kontinuum_scheduler.o" \
        "{{ native_runtime_dir }}/kontinuum_transformer.o" \
        "{{ native_runtime_dir }}/kontinuum_safetensors.o" \
        "{{ native_runtime_dir }}/kontinuum_q4_loader.o" \
        "{{ native_runtime_dir }}/kontinuum_bpe_loader.o" \
        "{{ native_runtime_dir }}/kontinuum_bpe_encode.o" \
        "{{ native_runtime_dir }}/kontinuum_metal_runtime.o" \
        "{{ native_runtime_dir }}/kontinuum_metal_exec.o" \
        -framework Accelerate -framework Metal -framework MetalPerformanceShaders -framework Foundation -lm \
        -install_name "{{ native_lib_path }}" \
        -o "{{ native_lib_path }}"; \
    else \
      {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra -fPIC -shared \
        -I"{{ justfile_directory() }}/csrc" \
        "{{ justfile_directory() }}/csrc/kontinuum_topology.c" \
        "{{ justfile_directory() }}/csrc/kontinuum_arena.c" \
        "{{ justfile_directory() }}/csrc/kontinuum_scheduler.c" \
        "{{ justfile_directory() }}/csrc/kontinuum_transformer.c" \
        "{{ justfile_directory() }}/csrc/kontinuum_safetensors.c" \
        "{{ justfile_directory() }}/csrc/kontinuum_q4_loader.c" \
        "{{ justfile_directory() }}/csrc/kontinuum_bpe_loader.c" \
        "{{ justfile_directory() }}/csrc/kontinuum_bpe_encode.c" \
        -lpthread -lm \
        -o "{{ native_lib_path }}"; \
    fi
    cd "{{ justfile_directory() }}/csrc" && GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxc -O -d "{{ gerbil_path }}/lib" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      ffi.ss

# Compile all Yuanxu domain mounts declared in init.ss via `gerbil build` (parallel GERBIL_BUILD_CORES).
[group('build')]
build *args: build-substrate
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} build {{ args }}

# Clean local compiled artifacts.
[group('build')]
clean:
    if [ -d "{{ gerbil_path }}" ]; then GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} clean || true; fi
    rm -rf "{{ gerbil_path }}/lib/tao3k/kontinuum" "{{ gerbil_path }}/lib/static/tao3k__kontinuum__"* "{{ smp_lib_dir }}" "{{ native_runtime_dir }}" "{{ aot_bench_bin }}" "{{ smp_bench_bin }}" "{{ smp_coalesced_bin }}" "{{ smp_compare_bin }}" "{{ smp_metal_bin }}" "{{ smp_qwen25_bin }}"

# Enforce Yuanxu Loader test ownership and t/yanxu/<Mount>/<owner>/ layout contract.
[group('test')]
test-layout: build
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} test -v 3 t/integration/module-publication/loader-ownership-test.ss

# Run the Yuanxu layout gate followed by every Loader-owned module suite under t/yanxu/.
[group('test')]
test: test-layout
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} test -v 3 't/yanxu/...'

# Exercise ticket reuse through Gerbil FFI on a real Metal device with seeded weights.
[group('test')]
test-metal-ticket: build-substrate
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} test -v 5 t/integration/metal/ticket-reuse-test.ss | awk '{print} /^OK$/ {passed=1} END {exit !passed}'

# Execute the RFC 0001 Phase-0 verification scenario through the Yuanxu Scenarios mount.
[group('verification')]
verify-phase0: build
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gxi {{ gerbil_runtime_opts }} -e '(import (only-in :clan/poo/object .get) :tao3k/kontinuum/init) ((.get (.get Scenarios mvp-phase0) run-phase0-verification))'

# Compile and run the AOT -O native hot-path benchmark executable (ADR-0002 proof).
[group('benchmark')]
bench-aot: build
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxc {{ gerbil_runtime_opts }} -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ aot_bench_bin }}" benchmarks/aot-hotpath-bench.ss
    "{{ aot_bench_bin }}"

# Compile the shared True-SMP FFI + modular benchmark libraries once into `smp_lib_dir`.
[private]
build-smp-libs: build-substrate
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    cd "{{ justfile_directory() }}/csrc" && GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      ffi.ss
    cd "{{ justfile_directory() }}/benchmarks/lib" && GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      common.ss adaptive-scheduler.ss compare-tree-workloads.ss compare-agent-workloads.ss metal-mvp0-workloads.ss smp-fork-baselines.ss

# Compile and run the multi-core True-SMP Unified-Thread Nursery / Actor / SRFI-226 + C11/Accelerate inference benchmark.
[group('benchmark')]
bench-smp-fiber workers="8": build-smp-libs
    GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_bench_bin }}" benchmarks/smp-fiber-inference-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_bench_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the True-SMP Coalesced GEMM Batching, PLAS, 152k Bitset & safetensors benchmark.
[group('benchmark')]
bench-smp-coalesced workers="8": build-smp-libs
    GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_coalesced_bin }}" benchmarks/smp-coalesced-batch-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_coalesced_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the True-SMP SRFI-226 Delimited Continuation vs. vLLM/SGLang head-to-head evidence suite.
[group('benchmark')]
bench-smp-compare workers="8": build-smp-libs
    GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_compare_bin }}" benchmarks/smp-continuation-vs-vllm-sglang-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_compare_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the 12-core True-SMP + Apple M2 Pro Metal GPU Unified-Memory MVP-0 benchmark suite.
[group('benchmark')]
bench-smp-metal workers="12": build-smp-libs
    GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_metal_bin }}" benchmarks/smp-metal-gpu-mvp0-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_metal_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the MVP-1 real HuggingFace Qwen2.5-0.5B-Instruct FP16 Metal GPU + C11 BPE + Semantic Rollback suite.
[group('benchmark')]
bench-smp-qwen25 workers="8" model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-smp-libs
    GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_qwen25_bin }}" benchmarks/smp-qwen25-metal-mvp1-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ smp_qwen25_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the MVP-2A real HuggingFace Q4_0 (0.5B / 3B / 7B) Metal 0-ULP GPU suite.
[group('benchmark')]
bench-smp-qwen25-q4 workers="8" model_dir=".cache/models/Qwen2.5-3B-Instruct": build-smp-libs
    GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_qwen25_q4_bin }}" benchmarks/smp-qwen25-q4-3b-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ smp_qwen25_q4_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the Hardware-Adaptive True-SMP Unified-Thread, Actor & Multi-Baseline Continuation suite.
[group('benchmark')]
bench-smp-adaptive workers=GERBIL_BUILD_CORES budget_ms="450": build-smp-libs
    GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_million_bin }}" benchmarks/smp-million-scale-bench.ss
    MIN_KB=$(( {{ workers }} * 32000 )); [ "$MIN_KB" -gt 256000 ] && MIN_KB=256000; [ "$MIN_KB" -lt 32000 ] && MIN_KB=32000; \
    KONTINUUM_WORKERS="{{ workers }}" KONTINUUM_BUDGET_MS="{{ budget_ms }}" "{{ smp_million_bin }}" "-:p{{ workers }},m${MIN_KB},max-heap=4G"

# Alias for `bench-smp-adaptive` preserving backward CLI compatibility.
[group('benchmark')]
bench-smp-million workers=GERBIL_BUILD_CORES budget_ms="450": (bench-smp-adaptive workers budget_ms)

# Experiment 1: Branching efficiency, COW scaling & memory ceiling probe on real Qwen2.5 (3B Q4_0 default).
[group('benchmark')]
bench-exp1 model_dir=".cache/models/Qwen2.5-3B-Instruct" quant="q4" workers="8": build-smp-libs
    GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_exp1_bin }}" benchmarks/exp1-branching-cow-bench.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" "{{ smp_exp1_bin }}" "-:p{{ workers }},max-heap=4G"

# Experiment 2: Rollback benefit & exact 4-bucket cost decomposition (check/restore/recompute/release).
[group('benchmark')]
bench-exp2 model_dir=".cache/models/Qwen2.5-3B-Instruct" quant="q4" workers="8": build-smp-libs
    GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_exp2_bin }}" benchmarks/exp2-rollback-decomp-bench.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" "{{ smp_exp2_bin }}" "-:p{{ workers }},max-heap=4G"

# Compile and launch the Continuous-Batching OpenAI HTTP/SSE Metal inference server (zero Python/Rust).
[group('serve')]
serve port="8080" model_dir=".cache/models/Qwen2.5-0.5B-Instruct" quant="q4" workers="8": build-smp-libs
    cd "{{ justfile_directory() }}/bin/lib" && GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      http-json.ss fact-store.ss plan-repair.ss serve-types.ss
    GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_serve_bin }}" bin/kontinuum-serve.ss
    KONTINUUM_PORT="{{ port }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" "{{ smp_serve_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Gate G1: Build audited NVIDIA CUDA VMM + 0-ULP FP16/Q4_0 backend on Linux+NVCC hosts (H100/B200).
[group('build')]
build-cuda arch="sm_90": prepare-store
    @if ! command -v nvcc >/dev/null 2>&1; then echo "ERROR: nvcc not found (run on Linux + NVIDIA GPU host)"; exit 1; fi
    nvcc -O3 -arch={{ arch }} -Xcompiler -fPIC -shared -I"{{ justfile_directory() }}/csrc" \
      -DKONT_ENABLE_CUDA \
      "{{ justfile_directory() }}/csrc/kontinuum_cuda.cu" \
      "{{ justfile_directory() }}/csrc/kontinuum_topology.c" \
      "{{ justfile_directory() }}/csrc/kontinuum_arena.c" \
      "{{ justfile_directory() }}/csrc/kontinuum_scheduler.c" \
      "{{ justfile_directory() }}/csrc/kontinuum_transformer.c" \
      "{{ justfile_directory() }}/csrc/kontinuum_safetensors.c" \
      "{{ justfile_directory() }}/csrc/kontinuum_q4_loader.c" \
      "{{ justfile_directory() }}/csrc/kontinuum_bpe_loader.c" \
      "{{ justfile_directory() }}/csrc/kontinuum_bpe_encode.c" \
      -lcuda -lcudart -lcublas -lpthread -lm \
      -o "{{ native_runtime_dir }}/libkontinuum_substrate.so"

# Typecheck, adversarial-test, and bounded-verify all Quint formal protocol specs under dev/proofs/quint.
[group('proofs')]
verify-quint:
    quint typecheck dev/proofs/quint/continuation-kv-lifecycle/continuation_kv_lifecycle.qnt
    quint run --invariant=invAll --max-steps=15 --max-samples=500 dev/proofs/quint/continuation-kv-lifecycle/continuation_kv_lifecycle.qnt
    quint typecheck dev/proofs/quint/tile-task-effect-safety/tile_task_effect_safety.qnt
    quint run --invariant=invAll --max-steps=15 --max-samples=500 dev/proofs/quint/tile-task-effect-safety/tile_task_effect_safety.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback_adversarial.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/async_metal_pipeline.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/async_metal_pipeline_adversarial.qnt
    quint test dev/proofs/quint/async-metal-pipeline/async_metal_pipeline.qnt
    quint test dev/proofs/quint/async-metal-pipeline/async_metal_pipeline_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/async-metal-pipeline/async_metal_pipeline.qnt
    quint typecheck dev/proofs/quint/engine-plugin-dispatch/engine_plugin_dispatch.qnt
    quint typecheck dev/proofs/quint/engine-plugin-dispatch/engine_plugin_dispatch_adversarial.qnt
    quint test dev/proofs/quint/engine-plugin-dispatch/engine_plugin_dispatch.qnt
    quint test dev/proofs/quint/engine-plugin-dispatch/engine_plugin_dispatch_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/engine-plugin-dispatch/engine_plugin_dispatch.qnt

# Typecheck all unbounded Lean 4 algebraic & transactional safety theorems.
[group('proofs')]
verify-lean:
    lean dev/proofs/lean/ContinuationKV.lean

# Run the complete formal verification gate (Quint bounded + adversarial mutants + Lean 4).
[group('proofs')]
verify-formal: verify-quint verify-lean
