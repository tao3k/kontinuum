# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

set shell := ["bash", "-euo", "pipefail", "-c"]

# Auto-detect optimal build parallelism for the host (P-cores on Apple Silicon, nproc on Linux).
export GERBIL_BUILD_CORES := env_var_or_default("GERBIL_BUILD_CORES", `sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4`)
gerbil_max_heap := env_var_or_default("KONTINUUM_MAX_HEAP", "2G")
gerbil_runtime_opts := "-:max-heap=" + gerbil_max_heap + ",debug=q"
export GAMBOPT := env_var_or_default("GAMBOPT", "max-heap=" + gerbil_max_heap + ",debug=q")

gerbil_path := env_var_or_default("GERBIL_PATH", justfile_directory() + "/.gerbil")

# Treat upstream tao3k/agentic-ai-lab (PR #34) as a live library on loadpath when built,
# falling back to the pre-built deterministic-engineering-qnt cohort or local .gerbil.
upstream_lab_root := env_var_or_default("AGENTIC_AI_LAB_UPSTREAM_ROOT", "/Users/guangtao/ghq/github.com/tao3k/agentic-ai-lab/.gerbil")
default_lab_root := if path_exists("/Users/guangtao/ghq/github.com/hardenedlinux/deterministic-engineering-qnt/.gerbil/pkg/github.com/tao3k/agentic-ai-lab.tag") == "true" { "/Users/guangtao/ghq/github.com/hardenedlinux/deterministic-engineering-qnt/.gerbil" } else { gerbil_path }
lab_cohort_root := env_var_or_default("AGENTIC_AI_LAB_GERBIL_PATH", default_lab_root)
upstream_lab_lib := if path_exists(upstream_lab_root + "/lib/tao3k/agentic-ai-lab") == "true" { upstream_lab_root + "/lib:" } else { "" }
kontinuum_loadpath := gerbil_path + "/lib:" + upstream_lab_lib + lab_cohort_root + "/lib:" + justfile_directory()

# Optional true-SMP Gerbil toolchain (:std/sync/fiber, :std/control SRFI-226, :std/actor/nursery, :std/sync/atomic).
default_smp_bin := if path_exists("/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/worktrees/gerbil-smp/build/bin/gxc") == "true" { "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/worktrees/gerbil-smp/build/bin" } else { "" }
smp_gerbil_bin := env_var_or_default("KONTINUUM_SMP_GERBIL_BIN", default_smp_bin)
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
smp_h2_bin := gerbil_path + "/bin/kontinuum-h2-continuation-vs-fsm-bench"
smp_h1_h3_bin := gerbil_path + "/bin/kontinuum-h1-h3-joint-co-design-bench"
smp_serve_dir := if os() == "macos" { gerbil_path + "/service" } else { gerbil_path + "/bin" }
smp_serve_bin := smp_serve_dir + "/kontinuum-serve"

homebrew_openssl := `if command -v brew >/dev/null 2>&1; then brew --prefix openssl@3 2>/dev/null || true; fi`
darwin_env := if os() == "macos" { "env -u SDKROOT -u DEVELOPER_DIR -u CPATH -u LIBRARY_PATH COMPILER_PATH=/usr/bin CPATH='" + homebrew_openssl + "/include' LIBRARY_PATH='" + homebrew_openssl + "/lib'" } else { "env" }

native_runtime_dir := gerbil_path + "/runtime"
native_lib_ext := if os() == "macos" { "dylib" } else { "so" }
native_lib_path := native_runtime_dir + "/libkontinuum_substrate." + native_lib_ext
aot_bench_bin := gerbil_path + "/bin/kontinuum-aot-bench"

[group('discovery')]
default:
    @just --list

# List research ideas, or resolve the current stage by running one idea's evidence.
[group('proofs')]
paper id="":
    @GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" KONTINUUM_PAPER={{quote(id)}} gxi {{ gerbil_runtime_opts }} -e '(import :clan/poo/object "./init.ss") (display ((.get (.get Dev paper) report) (getenv "KONTINUUM_PAPER")))'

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
[private]
build-native-substrate: prepare-store
    if [ "$(uname -s)" = "Darwin" ]; then \
      for src in kontinuum_topology kontinuum_arena kontinuum_scheduler kontinuum_transformer kontinuum_safetensors kontinuum_q4_loader kontinuum_bpe_loader kontinuum_bpe_encode kontinuum_dfa kontinuum_device backends/linear/kontinuum_linear_registry backends/cpu/kontinuum_backend_cpu backends/metal/kontinuum_backend_metal backends/cuda/kontinuum_backend_cuda backends/ascend/kontinuum_backend_ascend; do \
        base="$(basename "$src")"; \
        {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra -fPIC -c \
          -I"{{ justfile_directory() }}/csrc" \
          -DKONT_ENABLE_ACCELERATE -DKONT_ENABLE_METAL \
          "{{ justfile_directory() }}/csrc/${src}.c" \
          -o "{{ native_runtime_dir }}/${base}.o"; \
      done; \
      for msrc in runtime/init runtime/verify_gemm runtime/verify_flash_gqa runtime/live_eval exec/context exec/gemm_dispatch exec/forward exec/ticket; do \
        mobj="$(echo "$msrc" | tr '/' '_')"; \
        {{ darwin_env }} cc -O3 -fobjc-arc -Wall -Wextra -fPIC -c \
          -I"{{ justfile_directory() }}/csrc" \
          -I"{{ justfile_directory() }}/csrc/metal" \
          -DKONT_ENABLE_METAL \
          "{{ justfile_directory() }}/csrc/metal/${msrc}.m" \
          -o "{{ native_runtime_dir }}/kontinuum_metal_${mobj}.o"; \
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
        "{{ native_runtime_dir }}/kontinuum_dfa.o" \
        "{{ native_runtime_dir }}/kontinuum_device.o" \
        "{{ native_runtime_dir }}/kontinuum_linear_registry.o" \
        "{{ native_runtime_dir }}/kontinuum_backend_cpu.o" \
        "{{ native_runtime_dir }}/kontinuum_backend_metal.o" \
        "{{ native_runtime_dir }}/kontinuum_backend_cuda.o" \
        "{{ native_runtime_dir }}/kontinuum_backend_ascend.o" \
        "{{ native_runtime_dir }}/kontinuum_metal_runtime_init.o" \
        "{{ native_runtime_dir }}/kontinuum_metal_runtime_verify_gemm.o" \
        "{{ native_runtime_dir }}/kontinuum_metal_runtime_verify_flash_gqa.o" \
        "{{ native_runtime_dir }}/kontinuum_metal_runtime_live_eval.o" \
        "{{ native_runtime_dir }}/kontinuum_metal_exec_context.o" \
        "{{ native_runtime_dir }}/kontinuum_metal_exec_gemm_dispatch.o" \
        "{{ native_runtime_dir }}/kontinuum_metal_exec_forward.o" \
        "{{ native_runtime_dir }}/kontinuum_metal_exec_ticket.o" \
        -framework Accelerate -framework Metal -framework MetalPerformanceShaders -framework Foundation -lm \
        -install_name "{{ native_lib_path }}" \
        -o "{{ native_lib_path }}"; \
      {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra \
        -I"{{ justfile_directory() }}/csrc" \
        "{{ justfile_directory() }}/csrc/metal/kontinuum_metal_eval_worker.c" \
        -L"{{ native_runtime_dir }}" -lkontinuum_substrate \
        -Wl,-rpath,"{{ native_runtime_dir }}" \
        -o "{{ native_runtime_dir }}/kontinuum-metal-eval-worker"; \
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
        "{{ justfile_directory() }}/csrc/kontinuum_dfa.c" \
        "{{ justfile_directory() }}/csrc/kontinuum_device.c" \
        "{{ justfile_directory() }}/csrc/backends/linear/kontinuum_linear_registry.c" \
        "{{ justfile_directory() }}/csrc/backends/cpu/kontinuum_backend_cpu.c" \
        "{{ justfile_directory() }}/csrc/backends/metal/kontinuum_backend_metal.c" \
        "{{ justfile_directory() }}/csrc/backends/cuda/kontinuum_backend_cuda.c" \
        "{{ justfile_directory() }}/csrc/backends/ascend/kontinuum_backend_ascend.c" \
        -lpthread -lm \
        -o "{{ native_lib_path }}"; \
    fi

[group('build')]
build-substrate: build-native-substrate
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
build-smp-substrate: build-native-substrate
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    cd "{{ justfile_directory() }}/csrc" && GERBIL_HOME="$(cd "{{ smp_gerbil_bin }}/.." && pwd -P)" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      ffi.ss

[private]
build-smp-common: build-smp-substrate
    cd "{{ justfile_directory() }}/benchmarks/lib" && GERBIL_HOME="$(cd "{{ smp_gerbil_bin }}/.." && pwd -P)" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      common.ss

[private]
build-smp-libs: build-smp-substrate
    cd "{{ justfile_directory() }}/benchmarks/lib" && GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      common.ss adaptive-scheduler.ss compare-tree-workloads.ss compare-agent-workloads.ss metal-mvp0-workloads.ss smp-fork-baselines.ss

# Compile and run the multi-core True-SMP Fiber / Actor / SRFI-226 + C11/Accelerate inference benchmark.
[group('benchmark')]
bench-smp-fiber workers="8": build-smp-libs
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_bench_bin }}" benchmarks/smp-fiber-inference-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_bench_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the True-SMP Coalesced GEMM Batching, PLAS, 152k Bitset & safetensors benchmark.
[group('benchmark')]
bench-smp-coalesced workers="8": build-smp-libs
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_coalesced_bin }}" benchmarks/smp-coalesced-batch-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_coalesced_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the True-SMP SRFI-226 Delimited Continuation vs. vLLM/SGLang head-to-head evidence suite.
[group('benchmark')]
bench-smp-compare workers="8": build-smp-libs
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_compare_bin }}" benchmarks/smp-continuation-vs-vllm-sglang-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_compare_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the 12-core True-SMP + Apple M2 Pro Metal GPU Unified-Memory MVP-0 benchmark suite.
[group('benchmark')]
bench-smp-metal workers="12": build-smp-libs
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_metal_bin }}" benchmarks/smp-metal-gpu-mvp0-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_metal_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the MVP-1 real HuggingFace Qwen2.5-0.5B-Instruct FP16 Metal GPU + C11 BPE + Semantic Rollback suite.
[group('benchmark')]
bench-smp-qwen25 workers="8" model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-smp-libs
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_qwen25_bin }}" benchmarks/smp-qwen25-metal-mvp1-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ smp_qwen25_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the MVP-2A real HuggingFace Q4_0 (0.5B / 3B / 7B) Metal 0-ULP GPU suite.
[group('benchmark')]
bench-smp-qwen25-q4 workers="8" model_dir=".cache/models/Qwen2.5-3B-Instruct": build-smp-libs
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_qwen25_q4_bin }}" benchmarks/smp-qwen25-q4-3b-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ smp_qwen25_q4_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the Hardware-Adaptive True-SMP Fiber, Actor & Multi-Baseline Continuation suite.
[group('benchmark')]
bench-smp-adaptive workers=GERBIL_BUILD_CORES budget_ms="450": build-smp-libs
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_million_bin }}" benchmarks/smp-million-scale-bench.ss
    MIN_KB=$(( {{ workers }} * 32000 )); [ "$MIN_KB" -gt 256000 ] && MIN_KB=256000; [ "$MIN_KB" -lt 32000 ] && MIN_KB=32000; \
    KONTINUUM_WORKERS="{{ workers }}" KONTINUUM_BUDGET_MS="{{ budget_ms }}" "{{ smp_million_bin }}" "-:p{{ workers }},m${MIN_KB},max-heap=4G"

# Alias for `bench-smp-adaptive` preserving backward CLI compatibility.
[group('benchmark')]
bench-smp-million workers=GERBIL_BUILD_CORES budget_ms="450": (bench-smp-adaptive workers budget_ms)

# Experiment 1: Branching efficiency, COW scaling & memory ceiling probe on real Qwen2.5 (3B Q4_0 default).
[group('benchmark')]
bench-exp1 model_dir=".cache/models/Qwen2.5-3B-Instruct" quant="q4" workers="8": build-smp-libs
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_exp1_bin }}" benchmarks/exp1-branching-cow-bench.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" "{{ smp_exp1_bin }}" "-:p{{ workers }},max-heap=4G"

# Experiment 2: Rollback benefit & exact 4-bucket cost decomposition (check/restore/recompute/release).
[group('benchmark')]
bench-exp2 model_dir=".cache/models/Qwen2.5-3B-Instruct" quant="q4" workers="8": build-smp-libs
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_exp2_bin }}" benchmarks/exp2-rollback-decomp-bench.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" "{{ smp_exp2_bin }}" "-:p{{ workers }},max-heap=4G"

# Hypothesis H2: Native SRFI-226 Delimited Continuations vs. Explicit FSM over identical COW KV + Metal.
[group('benchmark')]
bench-h2 model_dir=".cache/models/Qwen2.5-3B-Instruct" quant="q4" workers="8": build-smp-common
    GERBIL_HOME="$(cd "{{ smp_gerbil_bin }}/.." && pwd -P)" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_h2_bin }}" benchmarks/h2-continuation-vs-fsm-bench.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" "{{ smp_h2_bin }}" "-:p{{ workers }},max-heap=4G"

# Hypotheses H1 & H3: Joint Continuation-Aware Co-Design Ablation & Composable Prefix-Packing on Live Metal.
[group('benchmark')]
bench-h1-h3 model_dir=".cache/models/Qwen2.5-3B-Instruct" quant="q4" workers="8": build-smp-common
    GERBIL_HOME="$(cd "{{ smp_gerbil_bin }}/.." && pwd -P)" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_h1_h3_bin }}" benchmarks/h1-h3-joint-co-design-bench.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" "{{ smp_h1_h3_bin }}" "-:p{{ workers }},max-heap=4G"

# Verify Runtime.concurrency, :std/actor ActorNursery, :std/control, and :std/sync/atomic live across host cores.
[group('verification')]
verify-concurrency-runtime workers="8": build-smp-substrate
    @set -eu; stage=$(mktemp -d "{{ gerbil_path }}/.conc-verify.XXXXXXXX"); trap 'rm -rf "$stage"' EXIT; \
      mkdir -p "$stage/lib" "$stage/bin"; \
      cd "{{ justfile_directory() }}" && \
      GERBIL_HOME="$(cd "{{ smp_gerbil_bin }}/.." && pwd -P)" \
      GERBIL_PATH="$stage" \
      GERBIL_LOADPATH="$stage/lib:{{ smp_lib_dir }}" \
      {{ darwin_env }} "{{ smp_gerbil_bin }}/gxi" -e \
        '(import :std/make) (let ((cc "-I{{ justfile_directory() }}/csrc") (ld "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}")) (make `((gxc: "runtime/concurrency/atomic") (gxc: "runtime/concurrency/control") (gxc: "runtime/concurrency/nursery") (gxc: "runtime/concurrency/objects") (exe: "benchmarks/concurrency-runtime-verify" bin: "kontinuum-concurrency-verify" "-cc-options" ,cc "-ld-options" ,ld)) srcdir: "." libdir: "'"$stage/lib"'" bindir: "'"$stage/bin"'" prefix: "tao3k/kontinuum" optimize: #t verbose: #t))'; \
      "$stage/bin/kontinuum-concurrency-verify" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Verify native `:std/actor` engine protocol (`proto:/tao3k/kontinuum/engine/v1`),
# zero-hop DirectReplyPeer, SRFI-226 context marks, `##wait-for-io!` wakeup, and zero-sleep COW reclaim.
[group('verification')]
verify-actor-protocol model_dir=".cache/models/Qwen2.5-0.5B-Instruct" workers="8": build-smp-substrate
    @set -eu; stage=$(mktemp -d "{{ gerbil_path }}/.actor-verify.XXXXXXXX"); trap 'rm -rf "$stage"' EXIT; \
      mkdir -p "$stage/lib" "$stage/bin"; \
      cd "{{ justfile_directory() }}" && \
      GERBIL_HOME="$(cd "{{ smp_gerbil_bin }}/.." && pwd -P)" \
      GERBIL_PATH="$stage" \
      GERBIL_LOADPATH="$stage/lib:{{ smp_lib_dir }}" \
      {{ darwin_env }} "{{ smp_gerbil_bin }}/gxi" -e \
        '(import :std/make) (let ((cc "-I{{ justfile_directory() }}/csrc") (ld "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}")) (make `((gxc: "runtime/concurrency/atomic") (gxc: "runtime/temporal-causality/store") (gxc: "compiler/contract-decoder/dfa-compiler") (gxc: "compiler/contract-decoder/tool-call-compiler") (gxc: "kernel/tile-schedule/funcs") (gxc: "kernel/tile-schedule/online-solver") (gxc: "server/http-gateway/http-json") (gxc: "server/http-gateway/fact-store") (gxc: "server/http-gateway/plan-owner") (gxc: "server/http-gateway/plan-repair") (gxc: "server/http-gateway/serve-types") (gxc: "server/http-gateway/joint-scheduler") (gxc: "server/http-gateway/merge-contract") (gxc: "server/http-gateway/plas-scheduler") (gxc: "server/http-gateway/scheduler-loop") (gxc: "server/actor-protocol/engine-actor") (exe: "benchmarks/actor-protocol-smp-verify" bin: "kontinuum-actor-protocol-verify" "-cc-options" ,cc "-ld-options" ,ld)) srcdir: "." libdir: "'"$stage/lib"'" bindir: "'"$stage/bin"'" prefix: "tao3k/kontinuum" optimize: #t verbose: #t))'; \
      KONTINUUM_MODEL_DIR="{{ model_dir }}" "$stage/bin/kontinuum-actor-protocol-verify" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Build the Kontinuum HTTP/SSE server from `server/http-gateway/build.ss` (`(.def Build)`).
# Links only SMP static modules, isolating from any regular package store build.
[group('build')]
build-server: build-smp-substrate
    @set -eu; stage=$(mktemp -d "{{ gerbil_path }}/.serve-build.XXXXXXXX"); trap 'rm -rf "$stage"' EXIT; \
      mkdir -p "$stage/lib" "$stage/bin"; \
      cd "{{ justfile_directory() }}" && \
      GERBIL_HOME="$(cd "{{ smp_gerbil_bin }}/.." && pwd -P)" \
      GERBIL_PATH="$stage" \
      GERBIL_LOADPATH="$stage/lib:{{ smp_lib_dir }}" \
      {{ darwin_env }} "{{ smp_gerbil_bin }}/gxi" -e \
        '(import :std/make) (let ((cc "-I{{ justfile_directory() }}/csrc") (ld "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}")) (make `((gxc: "runtime/concurrency/atomic") (gxc: "runtime/temporal-causality/store") (gxc: "runtime/evidence/store") (gxc: "runtime/evolution/engine") (gxc: "compiler/contract-decoder/dfa-compiler") (gxc: "compiler/contract-decoder/tool-call-compiler") (gxc: "kernel/tile-schedule/funcs") (gxc: "kernel/tile-schedule/online-solver") (gxc: "server/http-gateway/http-json") (gxc: "server/http-gateway/fact-store") (gxc: "server/http-gateway/plan-owner") (gxc: "server/http-gateway/plan-repair") (gxc: "server/http-gateway/serve-types") (gxc: "server/http-gateway/joint-scheduler") (gxc: "server/http-gateway/merge-contract") (gxc: "server/http-gateway/plas-scheduler") (gxc: "server/http-gateway/scheduler-loop") (gxc: "server/actor-protocol/engine-actor") (gxc: "server/http-gateway/tree-orchestrator") (gxc: "server/http-gateway/tree-search") (gxc: "server/http-gateway/live-evolution-routes") (gxc: "compiler/graph-kv-bridge/epoch-core") (gxc: "compiler/graph-kv-bridge/c11-custody") (gxc: "server/http-gateway/graph-kv-bridge-routes") (gxc: "server/http-gateway/http-routes") (exe: "server/http-gateway/main" bin: "kontinuum-serve" "-cc-options" ,cc "-ld-options" ,ld)) srcdir: "." libdir: "'"$stage/lib"'" bindir: "'"$stage/bin"'" prefix: "tao3k/kontinuum" optimize: #t verbose: #t))'; \
      if [ "$(uname -s)" = Darwin ]; then python3 "{{ justfile_directory() }}/server/http-gateway/package_macos_service.py" "$stage/bin/kontinuum-serve" "{{ smp_serve_dir }}"; \
      else mv "$stage/bin/kontinuum-serve" "{{ smp_serve_bin }}"; fi

[group('serve')]
serve port="8080" model_dir=".cache/models/Qwen2.5-0.5B-Instruct" quant="q4" workers="8": build-server
    KONTINUUM_PLAN_LOADPATH="{{ kontinuum_loadpath }}" KONTINUUM_PLAN_SOURCE="{{ justfile_directory() }}/server/http-gateway/plan-semantics.ss" KONTINUUM_PORT="{{ port }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" "{{ smp_serve_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Verify online multi-branch COW tree serving, early-cancel pruning, Depth-2 search,
# contract rollback, selective fact invalidation, and 32-branch cross-tenant dedup on live Metal.
[group('verification')]
verify-tree-serving model_dir=".cache/models/Qwen2.5-3B-Instruct" quant="q4": build-server
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" python3 t/integration/http/test_tree_serve.py
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" python3 t/integration/http/test_tree_search.py
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" python3 t/integration/http/test_tree_scale_and_contract.py
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" python3 t/integration/http/test_tree_live_fact_invalidation.py
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" python3 t/integration/http/test_merge_contract_adversarial.py
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" python3 t/integration/http/test_mixed_rw_dag.py
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" python3 t/integration/http/test_backpressure_and_0ulp.py
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" python3 t/integration/http/test_plas_hol_fairness.py

# Run the 5-arm RFC 0002 live Metal online tree co-design ablation (A0 flat vs A1..A4 Kontinuum).
[group('benchmark')]
bench-rfc0002-ablation model_dir=".cache/models/Qwen2.5-3B-Instruct" quant="q4": build-server
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" python3 benchmarks/rfc0002-online-tree-ablation.py

# Run the strictly task-equivalent C0..C5 factorized ablation, D0..D2 single-flight coalescing & adversarial abort audit.
[group('benchmark')]
bench-rfc0002-factorized model_dir=".cache/models/Qwen2.5-3B-Instruct" quant="q4": build-server
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" python3 benchmarks/rfc0002-factorized-ablation.py

# Run Phase C long-context scaling (512..3,072 tok), interleaved thermal-drift audit & arena budget-pressure stress.
[group('benchmark')]
bench-rfc0002-scaling model_dir=".cache/models/Qwen2.5-3B-Instruct" quant="q4" trials="3": build-server
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" python3 benchmarks/rfc0002-long-context-scaling.py --trials "{{ trials }}"

# Run the one-command RFC 0002 reproducibility gate (Lean 4 + Quint + all 7 live Metal suites).
[group('verification')]
verify-rfc0002-all model_dir=".cache/models/Qwen2.5-3B-Instruct" quant="q4": build-server
    KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" python3 benchmarks/rfc0002-reproduce-all.py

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

[group('proofs')]
verify-execution-checkpoint:
    quint typecheck dev/proofs/quint/transactional-plan-rollback/execution_checkpoint.qnt
    quint test --backend=typescript dev/proofs/quint/transactional-plan-rollback/execution_checkpoint.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/hybrid_checkpoint.qnt
    quint test --backend=typescript --match '^hybrid.*Test$' dev/proofs/quint/transactional-plan-rollback/hybrid_checkpoint.qnt

[private]
build-checkpoint-runtime: build-smp-substrate
    cd "{{ justfile_directory() }}/server/http-gateway" && GERBIL_HOME="$(cd "{{ smp_gerbil_bin }}/.." && pwd -P)" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}/kontinuum-serve" http-json.ss

# Optional native integration witness for one checkpoint on CPU and Metal.
[group('verification')]
verify-qwen-checkpoint smp_bin=smp_gerbil_bin model_dir=".cache/models/Qwen2.5-0.5B-Instruct":
    @test -x "{{ smp_bin }}/gxi"
    prefix="$(cd "{{ smp_bin }}/.." && pwd -P)"; GERBIL_HOME="$prefix" just --set smp_gerbil_bin "$prefix/bin" --set gerbil_path "{{ justfile_directory() }}/.cache/qwen-checkpoint-store" build-checkpoint-runtime >&2
    python3 dev/proofs/qwen-checkpoint/verify.py --smp-gxi "{{ smp_bin }}/gxi" --model-dir "{{ model_dir }}" --store "{{ justfile_directory() }}/.cache/qwen-checkpoint-store"

# Typecheck, adversarial-test, and bounded-verify all Quint formal protocol specs under dev/proofs/quint.
[group('proofs')]
verify-quint: verify-execution-checkpoint
    quint typecheck dev/proofs/quint/continuation-kv-lifecycle/continuation_kv_lifecycle.qnt
    quint run --invariant=invAll --max-steps=15 --max-samples=500 dev/proofs/quint/continuation-kv-lifecycle/continuation_kv_lifecycle.qnt
    quint typecheck dev/proofs/quint/tile-task-effect-safety/tile_task_effect_safety.qnt
    quint run --invariant=invAll --max-steps=15 --max-samples=500 dev/proofs/quint/tile-task-effect-safety/tile_task_effect_safety.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback_adversarial.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback.qnt
    quint test dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback_adversarial.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/clause_checkpoint_handoff.qnt
    quint test --backend=typescript dev/proofs/quint/transactional-plan-rollback/clause_checkpoint_handoff.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/shared_org_epoch_cas.qnt
    quint test --backend=typescript --max-samples=1 dev/proofs/quint/transactional-plan-rollback/shared_org_epoch_cas.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/structural_semantic_router.qnt
    quint test --backend=typescript --max-samples=1 dev/proofs/quint/transactional-plan-rollback/structural_semantic_router.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/zombie_kv_hbm_reclaim.qnt
    quint test --backend=typescript --max-samples=1 dev/proofs/quint/transactional-plan-rollback/zombie_kv_hbm_reclaim.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/clause_suffix_rejoin.qnt
    quint test --backend=typescript dev/proofs/quint/transactional-plan-rollback/clause_suffix_rejoin.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/entropy_branch_governor.qnt
    quint test --backend=typescript dev/proofs/quint/transactional-plan-rollback/entropy_branch_governor.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/native_plan_handoff.qnt
    quint test --backend=typescript dev/proofs/quint/transactional-plan-rollback/native_plan_handoff.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/resident_graph_selection.qnt
    quint test --backend=typescript dev/proofs/quint/transactional-plan-rollback/resident_graph_selection.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/graph_clause_handoff.qnt
    quint test --backend=typescript dev/proofs/quint/transactional-plan-rollback/graph_clause_handoff.qnt
    quint typecheck dev/proofs/quint/transactional-plan-rollback/branch_slot_reuse.qnt
    quint test --backend=typescript --match '^reuse' dev/proofs/quint/transactional-plan-rollback/branch_slot_reuse.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/transactional-plan-rollback/transactional_plan_rollback.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/async_metal_pipeline.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/tool_prefill_decode.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/shard_ticket_race.qnt
    quint test --backend=typescript --max-samples=1 dev/proofs/quint/async-metal-pipeline/shard_ticket_race.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/pool_issuer_restart.qnt
    quint test --backend=typescript --max-samples=1 dev/proofs/quint/async-metal-pipeline/pool_issuer_restart.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/metal_receipt_custody.qnt
    quint test --backend=typescript --max-samples=1 dev/proofs/quint/async-metal-pipeline/metal_receipt_custody.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/pool_retirement_progress.qnt
    quint test --backend=typescript --max-samples=1 --match '^(allHotOrders|twoLapsAreTight|hotOnlyRecovery|bypassStarves|unsafeRebase)Test$' dev/proofs/quint/async-metal-pipeline/pool_retirement_progress.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/ordered_pool_retirement.qnt
    quint test --backend=typescript --max-samples=1 --match '^(tightCut|capacityAndLateDrain|interleavedHelpers|frontInsertionStarves)Test$' dev/proofs/quint/async-metal-pipeline/ordered_pool_retirement.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/two_queue_receipt_merge.qnt
    quint test --backend=typescript --max-samples=1 --match '^(distinctNativeAndPoolCut|twoPredecessorsAndDelayedProbe|allMergeInterleavings|priorityStarvesBeforeImport|takeoverKeepsMergeCursor)Test$' dev/proofs/quint/async-metal-pipeline/two_queue_receipt_merge.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/pool_admission_wake.qnt
    quint test --backend=typescript --max-samples=1 --match '^(allParkDrainOrders|protectedCarrierTurns|lostWakeAndHotCarrier)Test$' dev/proofs/quint/async-metal-pipeline/pool_admission_wake.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/segmented_device_page_table.qnt
    quint test --backend=typescript --max-samples=1 --match '^(eightCommands|oldAndNew|sourceHazards|mutants|raceCuts)Test$' dev/proofs/quint/async-metal-pipeline/segmented_device_page_table.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/packed_row_publication.qnt
    quint test --backend=typescript --max-samples=1 --match '^(lateFirstNotice|rebuildOrRetry|noticeOnlyCounterexample|allPublicationCuts)Test$' dev/proofs/quint/async-metal-pipeline/packed_row_publication.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/cow_dispatch_join.qnt
    quint test --backend=typescript --max-samples=1 --match '^(delayedProducer|enrollmentFollowsWork|indistinguishableRoot|exactReceipt|everyCausalCut)Test$' dev/proofs/quint/async-metal-pipeline/cow_dispatch_join.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/descendant_cow_join.qnt
    quint test --backend=typescript --max-samples=1 --match '^(pendingGrandchild|authorityAndGap|tornTransferAndWithheld|deepAndEmpty|allDeliveryOrders)Test$' dev/proofs/quint/async-metal-pipeline/descendant_cow_join.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/sealed_cow_outbox.qnt
    quint test --backend=typescript --max-samples=1 --match '^(missingPacket|inlineTail|overlappingReaders|adversarialRepairs|allRepairOrders)Test$' dev/proofs/quint/async-metal-pipeline/sealed_cow_outbox.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/cow_seal_discovery.qnt
    quint test --backend=typescript --max-samples=1 --match '^(exitAndDiscovery|childSealedFirst|lossAndStarvationControls|allCustodyCuts)Test$' dev/proofs/quint/async-metal-pipeline/cow_seal_discovery.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/cow_join_park.qnt
    quint test --backend=typescript --max-samples=1 --match '^(allSealParkOrders|earlyServiceCuts|coalescedBacklog|idleAndLateRow|pendingPublisherAndReplay|missedAndCarrierControls)Test$' dev/proofs/quint/async-metal-pipeline/cow_join_park.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/cow_wake_help.qnt
    quint test --backend=typescript --max-samples=1 --match '^(independentTakeover|interruptedAfterWrite|allHelperCuts|lostHelperAndDuplicateControls)Test$' dev/proofs/quint/async-metal-pipeline/cow_wake_help.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/cow_timer_inbox.qnt
    quint test --backend=typescript --max-samples=1 --match '^inbox.*Test$' dev/proofs/quint/async-metal-pipeline/cow_timer_inbox.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/cow_timer_cas_inbox.qnt
    quint test --backend=typescript --max-samples=1 --match '^cas.*Test$' dev/proofs/quint/async-metal-pipeline/cow_timer_cas_inbox.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/cow_timer_watch.qnt
    quint test --backend=typescript --max-samples=1 --match '^watch.*Test$' dev/proofs/quint/async-metal-pipeline/cow_timer_watch.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/cow_watch_admission.qnt
    quint test --backend=typescript --max-samples=1 --match '^gate.*Test$' dev/proofs/quint/async-metal-pipeline/cow_watch_admission.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/cow_watch_cancel.qnt
    quint test --backend=typescript --max-samples=1 --match '^cancel.*Test$' dev/proofs/quint/async-metal-pipeline/cow_watch_cancel.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/pool_retirement_batch.qnt
    quint test --backend=typescript --max-samples=1 --match '^(weightedBatchEquivalence|staleBatchAndBadTail|partialFlushAndHeadBudget)Test$' dev/proofs/quint/async-metal-pipeline/pool_retirement_batch.qnt
    quint test --backend=typescript dev/proofs/quint/async-metal-pipeline/tool_prefill_decode.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/causal_chunk.qnt
    quint test --backend=typescript --match '^(mixedChunkOrders|physicalIsolation|compactReturn)Test$' dev/proofs/quint/async-metal-pipeline/causal_chunk.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/mixed_result.qnt
    quint test --backend=typescript --match '^(compactStream|returnCredit|independentOwners)Test$' dev/proofs/quint/async-metal-pipeline/mixed_result.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/fifo_head_observation.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --fifo-head
    quint typecheck dev/proofs/quint/async-metal-pipeline/flash_row_packing.qnt
    quint test --backend=typescript --match '^(splitOrder|stageCounts|compactScratch)Test$' dev/proofs/quint/async-metal-pipeline/flash_row_packing.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/host_device_overlap.qnt
    quint test --backend=typescript dev/proofs/quint/async-metal-pipeline/host_device_overlap.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/structured_batch.qnt
    quint test --backend=typescript dev/proofs/quint/async-metal-pipeline/structured_batch.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/mask_notification.qnt
    quint test --backend=typescript --match '^(handoffOrders|stalledNotifier|consumerClaim)Test$' dev/proofs/quint/async-metal-pipeline/mask_notification.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/mask_worker_crew.qnt
    quint test --backend=typescript --match '^crew.*Test$' dev/proofs/quint/async-metal-pipeline/mask_worker_crew.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/shared_syntax_mask.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py
    quint typecheck dev/proofs/quint/async-metal-pipeline/selected_decode.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --selected-decode
    quint typecheck dev/proofs/quint/async-metal-pipeline/peer_prefix_retirement.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --peer-prefix
    quint typecheck dev/proofs/quint/async-metal-pipeline/actor_permit_calendar.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --actor-calendar
    quint typecheck dev/proofs/quint/async-metal-pipeline/stream_renewal.qnt
    quint test --backend=typescript --match '^renewal.*Test$' dev/proofs/quint/async-metal-pipeline/stream_renewal.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/terminal_post.qnt
    quint test --backend=typescript --match '^post.*Test$' dev/proofs/quint/async-metal-pipeline/terminal_post.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/speculative_tree_budget.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --tree-cuts
    quint typecheck dev/proofs/quint/async-metal-pipeline/tree_mask_service.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --tree-masks
    quint typecheck dev/proofs/quint/async-metal-pipeline/sparse_slot_repair.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --sparse-slot
    quint typecheck dev/proofs/quint/async-metal-pipeline/speculative_tree_pages.qnt
    quint test --backend=typescript --match '^page.*Test$' dev/proofs/quint/async-metal-pipeline/speculative_tree_pages.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/speculative_winner_page.qnt
    quint test --backend=typescript --match '^winner.*Test$' dev/proofs/quint/async-metal-pipeline/speculative_winner_page.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/flash_tile_versions.qnt
    quint test --backend=typescript --match '^tile.*Test$' dev/proofs/quint/async-metal-pipeline/flash_tile_versions.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/decode_feedback.qnt
    quint test --backend=typescript --match '^feedback.*Test$' dev/proofs/quint/async-metal-pipeline/decode_feedback.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/replay_fifo.qnt
    quint test --backend=typescript --match '^replay.*Test$' dev/proofs/quint/async-metal-pipeline/replay_fifo.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/mask_shard_publication.qnt
    quint test --backend=typescript --match '^(shardOrders|packedPublication|latePublisher)Test$' dev/proofs/quint/async-metal-pipeline/mask_shard_publication.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/dense_mask_handoff.qnt
    quint test --backend=typescript --match '^(packedDeviceWords|overlappingDeviceSlots|deviceSlotOrders|deviceToStream)Test$' dev/proofs/quint/async-metal-pipeline/dense_mask_handoff.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/prompt_admission.qnt
    quint test --backend=typescript --match '^(bindingAndOperands|failedAndStale|sharedBufferCounterexample)Test$' dev/proofs/quint/async-metal-pipeline/prompt_admission.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/ranked_prompt.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --ranked-prompt
    quint typecheck dev/proofs/quint/async-metal-pipeline/direct_mask_reservation.qnt
    quint test --backend=typescript --match '^(heldPeer|priorityCommit|stagedFallback|frozenGroup)Test$' dev/proofs/quint/async-metal-pipeline/direct_mask_reservation.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/token_piece_wave.qnt
    quint test --backend=typescript --match '^piece.*Test$' dev/proofs/quint/async-metal-pipeline/token_piece_wave.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/branch_sampling.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/sampled_family_draw.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --sampled-family
    quint test --backend=typescript --match '^sampled.*Test$' dev/proofs/quint/async-metal-pipeline/branch_sampling.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/forced_span.qnt
    quint test --backend=typescript --match '^span.*Test$' dev/proofs/quint/async-metal-pipeline/forced_span.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/tokenizer_byte_wave.qnt
    quint test --backend=typescript --match '^(exactBytes|sharedImage|reviewerLifetime)Test$' dev/proofs/quint/async-metal-pipeline/tokenizer_byte_wave.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/head_wave.qnt
    quint test --backend=typescript --match '^(commonEntry|mixedSlots|singletonService|catalogCoverage)Test$' dev/proofs/quint/async-metal-pipeline/head_wave.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/weight_view.qnt
    quint test --backend=typescript --match '^weight.*Test$' dev/proofs/quint/async-metal-pipeline/weight_view.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/metal_context_wave.qnt
    quint test --backend=typescript --match '^context.*Test$' dev/proofs/quint/async-metal-pipeline/metal_context_wave.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/packed_decode_return.qnt
    quint test --backend=typescript --match '^packed.*Test$' dev/proofs/quint/async-metal-pipeline/packed_decode_return.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/greedy_score_return.qnt
    quint test --backend=typescript --match '^score.*Test$' dev/proofs/quint/async-metal-pipeline/greedy_score_return.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/shared_projection.qnt
    quint test --backend=typescript --match '^projection.*Test$' dev/proofs/quint/async-metal-pipeline/shared_projection.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/hidden_scratch.qnt
    quint test --backend=typescript --match '^scratch.*Test$' dev/proofs/quint/async-metal-pipeline/hidden_scratch.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/structured_writer.qnt
    quint test --backend=typescript --match '^(partitions|staleAndDuplicate|continuedDecode|disconnect)Test$' dev/proofs/quint/async-metal-pipeline/structured_writer.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/lineage_attention.qnt
    quint test --backend=typescript dev/proofs/quint/async-metal-pipeline/lineage_attention.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --lineage-packing
    quint typecheck dev/proofs/quint/async-metal-pipeline/lineage_prefix_cut.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --lineage-cut
    quint typecheck dev/proofs/quint/async-metal-pipeline/cohort_window.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --cohort-window
    quint typecheck dev/proofs/quint/async-metal-pipeline/cohort_planning.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --cohort-planning
    quint typecheck dev/proofs/quint/async-metal-pipeline/queue_evidence.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --queue-evidence
    quint typecheck dev/proofs/quint/async-metal-pipeline/late_mask_head.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --late-mask
    quint typecheck dev/proofs/quint/async-metal-pipeline/terminal_family.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --terminal-family
    quint typecheck dev/proofs/quint/async-metal-pipeline/ranked_receipt.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --ranked-receipt
    quint typecheck dev/proofs/quint/async-metal-pipeline/ranked_receipt_service.qnt
    quint test --backend=typescript --match '^ranked(PeerPressure|PhysicalWords)Test$' dev/proofs/quint/async-metal-pipeline/ranked_receipt_service.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/guarded_head_cells.qnt
    python3 dev/proofs/quint/check_shared_syntax_mutations.py --guarded-cells
    quint typecheck dev/proofs/quint/async-metal-pipeline/gerbil_actor_wave.qnt
    quint test --backend=typescript dev/proofs/quint/async-metal-pipeline/gerbil_actor_wave.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/continuous_decode.qnt
    quint test --backend=typescript dev/proofs/quint/async-metal-pipeline/continuous_decode.qnt
    quint typecheck dev/proofs/quint/async-metal-pipeline/async_metal_pipeline_adversarial.qnt
    quint test dev/proofs/quint/async-metal-pipeline/async_metal_pipeline.qnt
    quint test dev/proofs/quint/async-metal-pipeline/async_metal_pipeline_adversarial.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=2000 dev/proofs/quint/async-metal-pipeline/async_metal_pipeline.qnt
    quint typecheck dev/proofs/quint/continuation-kv-lifecycle/tree_cancel_radix_release.qnt
    quint test --backend=typescript dev/proofs/quint/continuation-kv-lifecycle/tree_cancel_radix_release.qnt
    quint run --invariant=invAll --max-steps=25 --max-samples=5000 dev/proofs/quint/continuation-kv-lifecycle/tree_cancel_radix_release.qnt

# Typecheck all unbounded Lean 4 algebraic & transactional safety theorems.
[group('proofs')]
verify-lean:
    lean dev/proofs/lean/ClauseSuffixRejoin.lean
    lean -DwarningAsError=true dev/proofs/lean/SharedOrgEpochAmortization.lean
    lean -DwarningAsError=true dev/proofs/lean/StructuralSemanticRouter.lean
    lean -DwarningAsError=true dev/proofs/lean/MetalSeqFmaAndFence.lean
    lean -DwarningAsError=true dev/proofs/lean/GraphKvLeveragePhaseDiagram.lean
    lean dev/proofs/lean/EntropyBranchGovernor.lean
    lean dev/proofs/lean/ContinuationKV.lean
    lean dev/proofs/lean/TreeCancelRadixRefinement.lean
    lean dev/proofs/lean/MultiLevelTreeRefinement.lean
    lean dev/proofs/lean/ContinuationTreeContract.lean

# Check the cancellation bridge with the supplied LeanPoo checkout and its Lean toolchain.
[group('proofs')]
verify-lean-poo-cancel lean_poo_dir:
    cd "{{lean_poo_dir}}" && lake env lean "{{justfile_directory()}}/dev/proofs/lean/GraphCancelCustody.lean"

[group('proofs')]
verify-lean-poo-service lean_poo_dir:
    cd "{{lean_poo_dir}}" && lake env lean "{{justfile_directory()}}/dev/proofs/lean/PrefillService.lean"

[group('proofs')]
verify-graph-kv-slot-edit lean_poo_dir ascent_dir:
    #!/usr/bin/env bash
    set -euo pipefail
    sources="{{justfile_directory()}}/dev/proofs/lean"
    choice_lib="$(cd "{{ascent_dir}}/packages/proofs/lean/.lake/build/lib/lean" && pwd)"
    artifacts="$(mktemp -d)"
    trap 'rm -rf "$artifacts"' EXIT
    cd "{{lean_poo_dir}}"
    export LEAN_PATH="$artifacts:$choice_lib${LEAN_PATH:+:$LEAN_PATH}"
    for module in C4ContextPrefix InheritedGraphQuery GraphKvSlotEdit GraphKvDonorChoice; do
      lake env lean --root="$sources" -o "$artifacts/$module.olean" "$sources/$module.lean"
    done
    lake env lean "$sources/GraphKvChoiceRelations.lean"
    lake env lean "$sources/GraphKvRegionReuse.lean"

[group('proofs')]
verify-lean-poo-engine lean_poo_dir:
    #!/usr/bin/env bash
    set -euo pipefail
    sources="{{justfile_directory()}}/dev/proofs/lean"
    artifacts="$(mktemp -d)"
    trap 'rm -rf "$artifacts"' EXIT
    cd "{{lean_poo_dir}}"
    lake env lean "$sources/HostDeviceOverlap.lean"
    for module in PlanStartup RopeScatter StructuredBatchService LineageAttention MetalRowOrder; do
      lake env lean --root="$sources" -o "$artifacts/$module.olean" "$sources/$module.lean"
    done
    export LEAN_PATH="$artifacts${LEAN_PATH:+:$LEAN_PATH}"
    lake env lean --root="$sources" -o "$artifacts/ActorServiceClock.olean" "$sources/ActorServiceClock.lean"
    lake env lean --root="$sources" -o "$artifacts/TokenPieceMask.olean" "$sources/TokenPieceMask.lean"
    lake env lean --root="$sources" -o "$artifacts/SharedSyntaxMask.olean" "$sources/SharedSyntaxMask.lean"
    lake env lean "$sources/SelectedDecode.lean"
    lake env lean "$sources/PeerPrefixRetirement.lean"
    lake env lean "$sources/ActorPermitCalendar.lean"
    lake env lean --root="$sources" -o "$artifacts/TokenizerByteView.olean" "$sources/TokenizerByteView.lean"
    lake env lean --root="$sources" -o "$artifacts/MaskShardPublication.olean" "$sources/MaskShardPublication.lean"
    lake env lean --root="$sources" -o "$artifacts/DenseMaskHandoff.olean" "$sources/DenseMaskHandoff.lean"
    lake env lean --root="$sources" -o "$artifacts/DirectMaskReservation.olean" "$sources/DirectMaskReservation.lean"
    lake env lean --root="$sources" -o "$artifacts/MaskWorkerCrew.olean" "$sources/MaskWorkerCrew.lean"
    lake env lean --root="$sources" -o "$artifacts/TreeMaskPlan.olean" "$sources/TreeMaskPlan.lean"
    lake env lean --root="$sources" -o "$artifacts/TreeMaskService.olean" "$sources/TreeMaskService.lean"
    lake env lean "$sources/SparseSlotRepair.lean"
    lake env lean --root="$sources" -o "$artifacts/StructuredStreamRenewal.olean" "$sources/StructuredStreamRenewal.lean"
    lake env lean "$sources/FifoHeadObservation.lean"
    lake env lean --root="$sources" -o "$artifacts/EngineRefinement.olean" "$sources/EngineRefinement.lean"
    lake env lean "$sources/NativePlanHandoff.lean"
    for module in C4ContextPrefix InheritedGraphQuery; do
      lake env lean --root="$sources" -o "$artifacts/$module.olean" "$sources/$module.lean"
    done
    lake env lean "$sources/GraphKvSlotEdit.lean"
    lake env lean --root="$sources" -o "$artifacts/HybridCheckpoint.olean" "$sources/HybridCheckpoint.lean"
    lake env lean "$sources/PackedRecovery.lean"
    lake env lean --root="$sources" -o "$artifacts/RankedPrompt.olean" "$sources/RankedPrompt.lean"
    lake env lean --root="$sources" -o "$artifacts/PromptAdmission.olean" "$sources/PromptAdmission.lean"
    lake env lean --root="$sources" -o "$artifacts/DecodeFeedback.olean" "$sources/DecodeFeedback.lean"
    lake env lean --root="$sources" -o "$artifacts/CutRecovery.olean" "$sources/CutRecovery.lean"
    lake env lean --root="$sources" -o "$artifacts/ReplayAdmission.olean" "$sources/ReplayAdmission.lean"
    lake env lean "$sources/ReservedHead.lean"
    lake env lean --root="$sources" -o "$artifacts/CausalChunk.olean" "$sources/CausalChunk.lean"
    lake env lean "$sources/FlashRowPacking.lean"
    lake env lean "$sources/MixedResult.lean"
    for module in BranchSampling MaskedHeadLowering SampledHeadLowering ContinuationTreeContract; do
      lake env lean --root="$sources" -o "$artifacts/$module.olean" "$sources/$module.lean"
    done
    lake env lean "$sources/SampledFamilyDraw.lean"
    lake env lean "$sources/QuantizedWeightView.lean"
    lake env lean --root="$sources" -o "$artifacts/GreedyScoreReturn.olean" "$sources/GreedyScoreReturn.lean"
    lake env lean "$sources/TerminalFamily.lean"
    lake env lean --root="$sources" -o "$artifacts/RankedHeadReceipt.olean" "$sources/RankedHeadReceipt.lean"
    lake env lean "$sources/GuardedHeadCells.lean"
    lake env lean --root="$sources" -o "$artifacts/ProducerSlice.olean" "$sources/ProducerSlice.lean"
    lake env lean --root="$sources" -o "$artifacts/HiddenScratch.olean" "$sources/HiddenScratch.lean"
    lake env lean "$sources/EncodedProjection.lean"
    lake env lean "$sources/ForcedDecodeSpan.lean"

# Check the observation verdict, since herd7 can return zero after a skipped test.
[group('proofs')]
verify-mask-publication herd="herd7":
    #!/usr/bin/env bash
    set -euo pipefail
    for name in MaskShardRelease MaskShardRelaxedProducer MaskShardRelaxedScan MaskSubmitHandoff MaskSubmitRelaxedHandoff; do
      expected=Sometimes
      if [[ "$name" == MaskShardRelease || "$name" == MaskSubmitHandoff ]]; then expected=Never; fi
      {{quote(herd)}} -model c11_orig.cat "dev/proofs/litmus/mask-publication/$name.litmus" | awk -v name="$name" -v expected="$expected" '
        $1 == "Observation" {
          print
          seen++
          if ($2 != name || $3 != expected || $5+0 <= 0 || (expected == "Never" ? $4 != 0 : $4+0 <= 0)) exit 1
        }
        END { if (seen != 1) exit 1 }'
    done

# Check the native row convention against Theorem 18 from the supplied Step C checkout.
[group('proofs')]
verify-speculative-return step_c_dir:
    #!/usr/bin/env bash
    set -euo pipefail
    source_dir="$(cd {{quote(step_c_dir)}}/dev/proofs/lean && pwd)"
    artifacts="$(mktemp -d)"
    trap 'rm -rf "$artifacts"' EXIT
    lean --root="$source_dir" -o "$artifacts/ContinuationKV.olean" "$source_dir/ContinuationKV.lean"
    LEAN_PATH="$artifacts${LEAN_PATH:+:$LEAN_PATH}" lean "{{justfile_directory()}}/dev/proofs/lean/SpeculativeReturn.lean"
    sources="{{justfile_directory()}}/dev/proofs/lean"
    export LEAN_PATH="$artifacts${LEAN_PATH:+:$LEAN_PATH}"
    lean --root="$sources" -o "$artifacts/TreeMaskPlan.olean" "$sources/TreeMaskPlan.lean"
    lean --root="$sources" -o "$artifacts/SpeculativeTreeBudget.olean" "$sources/SpeculativeTreeBudget.lean"
    lean --root="$sources" -o "$artifacts/SpeculativeTreePages.olean" "$sources/SpeculativeTreePages.lean"
    lean --root="$sources" -o "$artifacts/SpeculativeWinnerPage.olean" "$sources/SpeculativeWinnerPage.lean"
    lean "$sources/FlashTileVersions.lean"

# Compile the supplying Gambit models and the engine bridge with one Lean toolchain.
[group('proofs')]
verify-gambit-actor-handoff gambit_smp_dir:
    #!/usr/bin/env bash
    set -euo pipefail
    models="$(cd "{{gambit_smp_dir}}/dev/refactoring/modern-c/models" && pwd)"
    artifacts="$(mktemp -d)"
    trap 'rm -rf "$artifacts"' EXIT
    sources=(
      lean/FiberChannelCloseAndCrossSchedWakeRefinement
      lean/QuiescenceRootGuardFusedSwitchRefinement
      lean/ParallelWorkStealingForkJoinRefinement
      lean/VMResizeTransaction
      lean/Srfi230AtomicPairCasAndOrderRefinement
      lean/Slice3B2AtomicsChaseLevRefinement
      lean/TicketCapabilityAst
      lean/TicketIdentityAlgebra
      lean/FiberChannelDekkerCrossSchedNurseryRefinement
      lean/ComposableAndEffectResumeDynwindBarrierRefinement
      lean/EffectUnwindAndMultishotFreezeRefinement
      lean/Srfi226LockFreeOneShotRefinement
      lean4/FiberNurseryFinallyUnwindAndCloseAbaRefinement
      lean4/TwoPhaseWindingGuardAndGenFaultRefinement
      lean4/NurseryCasCloseContinuableFinallyAndParkerSeqRefinement
      lean4/FiberTimerCompactOneshotTimeoutRefinement
      lean4/ModalCapabilityRegionAndLifoResumeRefinement
      lean4/ParallelEffectsAndDynamicThreadsRefinement
      lean4/ScopeMatchedTailElisionAndFiberCtxRefinement
    )
    export LEAN_PATH="$artifacts${LEAN_PATH:+:$LEAN_PATH}"
    srfi_models="$models/lean4"
    if [[ -d "{{gambit_smp_dir}}/verification/srfi226-formal" ]]; then
      srfi_models="{{gambit_smp_dir}}/verification/srfi226-formal/lean4"
    fi
    barrier=Srfi226BarrierFullExtentAndOneshotPrecheckRefinement
    lean --root="$srfi_models" -o "$artifacts/$barrier.olean" "$srfi_models/$barrier.lean"
    for source in "${sources[@]}"; do
      lean --root="$models/${source%/*}" -o "$artifacts/${source##*/}.olean" "$models/$source.lean"
    done
    engine="{{justfile_directory()}}/dev/proofs/lean"
    lean --root="$engine" -o "$artifacts/GambitActorHandoff.olean" "$engine/GambitActorHandoff.lean"
    lean --root="$engine" -o "$artifacts/ContinuationRegionDemand.olean" "$engine/ContinuationRegionDemand.lean"
    lean --root="$engine" -o "$artifacts/PhaseShardAdmission.olean" "$engine/PhaseShardAdmission.lean"
    lean --root="$engine" -o "$artifacts/ShardTicketPublication.olean" "$engine/ShardTicketPublication.lean"
    lean --root="$engine" -o "$artifacts/PoolIssuerRestart.olean" "$engine/PoolIssuerRestart.lean"
    lean --root="$engine" -o "$artifacts/MetalReceiptCustody.olean" "$engine/MetalReceiptCustody.lean"
    lean --root="$engine" -o "$artifacts/PoolRetirementProgress.olean" "$engine/PoolRetirementProgress.lean"
    lean --root="$engine" -o "$artifacts/OrderedPoolRetirement.olean" "$engine/OrderedPoolRetirement.lean"
    lean --root="$engine" -o "$artifacts/TwoQueueReceiptMerge.olean" "$engine/TwoQueueReceiptMerge.lean"
    lean --root="$engine" -o "$artifacts/PoolAdmissionWake.olean" "$engine/PoolAdmissionWake.lean"
    lean "$engine/PoolRetirementBatch.lean"
    lean --root="$engine" -o "$artifacts/SharedPrefixLifetime.olean" "$engine/SharedPrefixLifetime.lean"
    lean --root="$engine" -o "$artifacts/SegmentedDevicePageTable.olean" "$engine/SegmentedDevicePageTable.lean"
    lean --root="$engine" -o "$artifacts/PackedRowPublication.olean" "$engine/PackedRowPublication.lean"
    lean --root="$engine" -o "$artifacts/CowDispatchJoin.olean" "$engine/CowDispatchJoin.lean"
    lean --root="$engine" -o "$artifacts/DescendantCowJoin.olean" "$engine/DescendantCowJoin.lean"
    lean --root="$engine" -o "$artifacts/SealedCowOutbox.olean" "$engine/SealedCowOutbox.lean"
    lean --root="$engine" -o "$artifacts/CowSealDiscovery.olean" "$engine/CowSealDiscovery.lean"
    lean --root="$engine" -o "$artifacts/CowJoinPark.olean" "$engine/CowJoinPark.lean"
    lean --root="$engine" -o "$artifacts/CowWakeHelp.olean" "$engine/CowWakeHelp.lean"
    lean --root="$engine" -o "$artifacts/CowTimerInbox.olean" "$engine/CowTimerInbox.lean"
    lean --root="$engine" -o "$artifacts/CowTimerCasInbox.olean" "$engine/CowTimerCasInbox.lean"
    lean --root="$engine" -o "$artifacts/CowTimerWatch.olean" "$engine/CowTimerWatch.lean"
    lean --root="$engine" -o "$artifacts/CowWatchAdmission.olean" "$engine/CowWatchAdmission.lean"
    lean "$engine/CowWatchCancellation.lean"

# Run the complete formal verification gate (Quint bounded + adversarial mutants + Lean 4).
[group('proofs')]
verify-formal: verify-quint verify-lean
