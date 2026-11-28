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

# Build the audited C11 + Apple Accelerate + Metal GPU native substrate library and Gerbil FFI bindings (ADR-0002).
[group('build')]
build-native: prepare-store
    if [ "$(uname -s)" = "Darwin" ]; then \
      {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra -fPIC -c \
        -I"{{ justfile_directory() }}/csrc" \
        -DKONT_ENABLE_ACCELERATE -DKONT_ENABLE_METAL \
        "{{ justfile_directory() }}/csrc/kontinuum_substrate.c" \
        -o "{{ native_runtime_dir }}/kontinuum_substrate.o"; \
      {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra -fPIC -c \
        -I"{{ justfile_directory() }}/csrc" \
        "{{ justfile_directory() }}/csrc/kontinuum_tokenizer.c" \
        -o "{{ native_runtime_dir }}/kontinuum_tokenizer.o"; \
      {{ darwin_env }} cc -O3 -fobjc-arc -Wall -Wextra -fPIC -c \
        -I"{{ justfile_directory() }}/csrc" \
        -DKONT_ENABLE_METAL \
        "{{ justfile_directory() }}/csrc/kontinuum_metal.m" \
        -o "{{ native_runtime_dir }}/kontinuum_metal.o"; \
      {{ darwin_env }} cc -shared \
        "{{ native_runtime_dir }}/kontinuum_substrate.o" \
        "{{ native_runtime_dir }}/kontinuum_tokenizer.o" \
        "{{ native_runtime_dir }}/kontinuum_metal.o" \
        -framework Accelerate -framework Metal -framework MetalPerformanceShaders -framework Foundation -lm \
        -install_name "{{ native_lib_path }}" \
        -o "{{ native_lib_path }}"; \
    else \
      {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra -fPIC -shared \
        -I"{{ justfile_directory() }}/csrc" \
        "{{ justfile_directory() }}/csrc/kontinuum_substrate.c" \
        "{{ justfile_directory() }}/csrc/kontinuum_tokenizer.c" \
        -lm \
        -o "{{ native_lib_path }}"; \
    fi
    cd "{{ justfile_directory() }}/csrc" && GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxc -O -d "{{ gerbil_path }}/lib" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      kontinuum-ffi.ss

# Compile all Yuanxu domain mounts declared in init.ss via `gerbil build` (parallel GERBIL_BUILD_CORES).
[group('build')]
build *args: build-native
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

# Compile and run the multi-core True-SMP Fiber / Actor / SRFI-226 + C11/Accelerate inference benchmark.
[group('benchmark')]
bench-smp-fiber workers="8": build-native
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    cd "{{ justfile_directory() }}/csrc" && GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      kontinuum-ffi.ss
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_bench_bin }}" benchmarks/smp-fiber-inference-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_bench_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the True-SMP Coalesced GEMM Batching, PLAS, 152k Bitset & safetensors benchmark.
[group('benchmark')]
bench-smp-coalesced workers="8": build-native
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    cd "{{ justfile_directory() }}/csrc" && GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      kontinuum-ffi.ss
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_coalesced_bin }}" benchmarks/smp-coalesced-batch-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_coalesced_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the True-SMP SRFI-226 Delimited Continuation vs. vLLM/SGLang head-to-head evidence suite.
[group('benchmark')]
bench-smp-compare workers="8": build-native
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    cd "{{ justfile_directory() }}/csrc" && GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      kontinuum-ffi.ss
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_compare_bin }}" benchmarks/smp-continuation-vs-vllm-sglang-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_compare_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the 12-core True-SMP + Apple M2 Pro Metal GPU Unified-Memory MVP-0 benchmark suite.
[group('benchmark')]
bench-smp-metal workers="12": build-native
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    cd "{{ justfile_directory() }}/csrc" && GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      kontinuum-ffi.ss
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_metal_bin }}" benchmarks/smp-metal-gpu-mvp0-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_metal_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the MVP-1 real HuggingFace Qwen2.5-0.5B-Instruct FP16 Metal GPU + C11 BPE + Semantic Rollback suite.
[group('benchmark')]
bench-smp-qwen25 workers="8" model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-native
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    cd "{{ justfile_directory() }}/csrc" && GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      kontinuum-ffi.ss
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_qwen25_bin }}" benchmarks/smp-qwen25-metal-mvp1-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ smp_qwen25_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the MVP-2A real HuggingFace Q4_0 (0.5B / 3B / 7B) Metal 0-ULP GPU suite.
[group('benchmark')]
bench-smp-qwen25-q4 workers="8" model_dir=".cache/models/Qwen2.5-3B-Instruct": build-native
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    cd "{{ justfile_directory() }}/csrc" && GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      kontinuum-ffi.ss
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_qwen25_q4_bin }}" benchmarks/smp-qwen25-q4-3b-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ smp_qwen25_q4_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Compile and run the Million-Scale True-SMP Fiber, Actor & SRFI-226 Continuation parallel stress suite.
[group('benchmark')]
bench-smp-million workers="12": build-native
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    cd "{{ justfile_directory() }}/csrc" && GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      kontinuum-ffi.ss
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_million_bin }}" benchmarks/smp-million-scale-bench.ss
    KONTINUUM_WORKERS="{{ workers }}" "{{ smp_million_bin }}" "-:p{{ workers }},max-heap=4G"

# Compile and launch the MVP-2C OpenAI-compatible HTTP/SSE Metal inference server (zero Python/Rust).
[group('serve')]
serve port="8080" model_dir=".cache/models/Qwen2.5-0.5B-Instruct" quant="q4" workers="8": build-native
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    cd "{{ justfile_directory() }}/csrc" && GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      kontinuum-ffi.ss
    GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      -o "{{ smp_serve_bin }}" bin/kontinuum-serve.ss
    KONTINUUM_PORT="{{ port }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_QUANT="{{ quant }}" "{{ smp_serve_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"

# Gate G1: Build audited NVIDIA CUDA VMM + 0-ULP FP16/Q4_0 backend on Linux+NVCC hosts (H100/B200).
[group('build')]
build-cuda arch="sm_90": prepare-store
    @if ! command -v nvcc >/dev/null 2>&1; then echo "ERROR: nvcc not found (run on Linux + NVIDIA GPU host)"; exit 1; fi
    nvcc -O3 -arch={{ arch }} -Xcompiler -fPIC -shared -I"{{ justfile_directory() }}/csrc" \
      -DKONT_ENABLE_CUDA \
      "{{ justfile_directory() }}/csrc/kontinuum_cuda.cu" \
      "{{ justfile_directory() }}/csrc/kontinuum_substrate.c" \
      "{{ justfile_directory() }}/csrc/kontinuum_tokenizer.c" \
      -lcuda -lcudart -lcublas -lpthread -lm \
      -o "{{ native_runtime_dir }}/libkontinuum_substrate.so"

# Typecheck and bounded-verify all Quint formal protocol specs under dev/proofs/quint.
[group('proofs')]
verify-quint:
    quint typecheck dev/proofs/quint/continuation-kv-lifecycle/continuation_kv_lifecycle.qnt
    quint run --invariant=invAll --max-steps=15 --max-samples=500 dev/proofs/quint/continuation-kv-lifecycle/continuation_kv_lifecycle.qnt
    quint typecheck dev/proofs/quint/tile-task-effect-safety/tile_task_effect_safety.qnt
    quint run --invariant=invAll --max-steps=15 --max-samples=500 dev/proofs/quint/tile-task-effect-safety/tile_task_effect_safety.qnt
