# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

[private]
prepare-store:
    mkdir -p "{{ gerbil_path }}/lib" "{{ smp_gerbil_path }}/lib" "{{ smp_lib_dir }}" "{{ gerbil_path }}/bin" "{{ native_runtime_dir }}"
    if [ ! -e "{{ gerbil_path }}/pkg" ] && [ "{{ lab_cohort_root }}" != "{{ gerbil_path }}" ] && [ -d "{{ lab_cohort_root }}/pkg" ]; then ln -s "{{ lab_cohort_root }}/pkg" "{{ gerbil_path }}/pkg"; fi

# Install standalone dependency cohort via agentic-ai-lab (Gerbil package root).
[group('dependency')]
deps:
    mkdir -p "{{ gerbil_path }}"
    if [ -L "{{ gerbil_path }}/pkg" ]; then rm "{{ gerbil_path }}/pkg"; fi
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} deps --install

# Build the modular audited C11 + pluggable backend engine substrate library & Gerbil FFI (ADR-0002 & ADR-0006).
[group('build')]
build-substrate: prepare-store
    if [ "$(uname -s)" = "Darwin" ]; then \
      for src in core/topology core/arena core/scheduler core/model core/registry core/speculative core/spec_batch core/lineage_pool core/dfa formats/safetensors formats/quant_pack formats/gguf tokenizers/hf_bpe_loader tokenizers/hf_bpe_encode tokenizers/gguf_vocab backends/cpu/cpu_backend; do \
        obj="{{ native_runtime_dir }}/$(echo "$src" | tr '/' '_').o"; \
        {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra -fPIC -c \
          -I"{{ justfile_directory() }}/csrc/include" \
          -I"{{ justfile_directory() }}/csrc/core" \
          -I"{{ justfile_directory() }}/csrc/tokenizers" \
          -DKONT_ENABLE_ACCELERATE -DKONT_ENABLE_METAL \
          "{{ justfile_directory() }}/csrc/${src}.c" \
          -o "${obj}"; \
      done; \
      for msrc in metal_runtime metal_eval_pso metal_quant_dispatch metal_lineage_gqa metal_exec; do \
        {{ darwin_env }} cc -O3 -fobjc-arc -Wall -Wextra -fPIC -c \
          -I"{{ justfile_directory() }}/csrc/include" \
          -I"{{ justfile_directory() }}/csrc/core" \
          -I"{{ justfile_directory() }}/csrc/backends/metal" \
          -DKONT_ENABLE_METAL \
          "{{ justfile_directory() }}/csrc/backends/metal/${msrc}.m" \
          -o "{{ native_runtime_dir }}/backends_metal_${msrc}.o"; \
      done; \
      {{ darwin_env }} cc -shared \
        "{{ native_runtime_dir }}/core_topology.o" \
        "{{ native_runtime_dir }}/core_arena.o" \
        "{{ native_runtime_dir }}/core_scheduler.o" \
        "{{ native_runtime_dir }}/core_model.o" \
        "{{ native_runtime_dir }}/core_registry.o" \
        "{{ native_runtime_dir }}/core_speculative.o" \
        "{{ native_runtime_dir }}/core_spec_batch.o" \
        "{{ native_runtime_dir }}/core_lineage_pool.o" \
        "{{ native_runtime_dir }}/core_dfa.o" \
        "{{ native_runtime_dir }}/formats_safetensors.o" \
        "{{ native_runtime_dir }}/formats_quant_pack.o" \
        "{{ native_runtime_dir }}/formats_gguf.o" \
        "{{ native_runtime_dir }}/tokenizers_hf_bpe_loader.o" \
        "{{ native_runtime_dir }}/tokenizers_hf_bpe_encode.o" \
        "{{ native_runtime_dir }}/tokenizers_gguf_vocab.o" \
        "{{ native_runtime_dir }}/backends_cpu_cpu_backend.o" \
        "{{ native_runtime_dir }}/backends_metal_metal_runtime.o" \
        "{{ native_runtime_dir }}/backends_metal_metal_eval_pso.o" \
        "{{ native_runtime_dir }}/backends_metal_metal_quant_dispatch.o" \
        "{{ native_runtime_dir }}/backends_metal_metal_lineage_gqa.o" \
        "{{ native_runtime_dir }}/backends_metal_metal_exec.o" \
        -framework Accelerate -framework Metal -framework MetalPerformanceShaders -framework Foundation -lm \
        -install_name "{{ native_lib_path }}" \
        -o "{{ native_lib_path }}"; \
      {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra \
        -I"{{ justfile_directory() }}/csrc/include" \
        "{{ justfile_directory() }}/csrc/backends/metal/kontinuum_metal_eval_worker.c" \
        -L"{{ native_runtime_dir }}" -lkontinuum_substrate -Wl,-rpath,"{{ native_runtime_dir }}" \
        -o "{{ native_runtime_dir }}/kontinuum-metal-eval-worker"; \
    else \
      {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra -fPIC -shared \
        -I"{{ justfile_directory() }}/csrc/include" \
        -I"{{ justfile_directory() }}/csrc/core" \
        -I"{{ justfile_directory() }}/csrc/tokenizers" \
        "{{ justfile_directory() }}/csrc/core/topology.c" \
        "{{ justfile_directory() }}/csrc/core/arena.c" \
        "{{ justfile_directory() }}/csrc/core/scheduler.c" \
        "{{ justfile_directory() }}/csrc/core/model.c" \
        "{{ justfile_directory() }}/csrc/core/registry.c" \
        "{{ justfile_directory() }}/csrc/core/speculative.c" \
        "{{ justfile_directory() }}/csrc/core/spec_batch.c" \
        "{{ justfile_directory() }}/csrc/core/lineage_pool.c" \
        "{{ justfile_directory() }}/csrc/core/dfa.c" \
        "{{ justfile_directory() }}/csrc/formats/safetensors.c" \
        "{{ justfile_directory() }}/csrc/formats/quant_pack.c" \
        "{{ justfile_directory() }}/csrc/formats/gguf.c" \
        "{{ justfile_directory() }}/csrc/tokenizers/hf_bpe_loader.c" \
        "{{ justfile_directory() }}/csrc/tokenizers/hf_bpe_encode.c" \
        "{{ justfile_directory() }}/csrc/tokenizers/gguf_vocab.c" \
        "{{ justfile_directory() }}/csrc/backends/cpu/cpu_backend.c" \
        -lpthread -lm \
        -o "{{ native_lib_path }}"; \
    fi
    cd "{{ justfile_directory() }}/csrc" && GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxc -O -d "{{ gerbil_path }}/lib" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      ffi.ss

# Compile all Yuanxu domain mounts declared in init.ss via `gerbil build` (parallel GERBIL_BUILD_CORES).
[group('build')]
build *args: build-substrate
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} build {{ args }}

# Compile only the True-SMP FFI module into `smp_lib_dir` (shared by serve & SMP benchmarks).
[private]
build-smp-ffi: build-substrate
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    cd "{{ justfile_directory() }}/csrc" && GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      ffi.ss

# Compile the shared True-SMP modular benchmark libraries into `smp_lib_dir`.
[private]
build-smp-libs: build-smp-ffi
    cd "{{ justfile_directory() }}/benchmarks/lib" && GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      common.ss adaptive-scheduler.ss compare-tree-workloads.ss compare-agent-workloads.ss metal-mvp0-workloads.ss smp-fork-baselines.ss

# Gate G1: Build audited NVIDIA CUDA VMM + 0-ULP FP16/Q4_0 backend on Linux+NVCC hosts (H100/B200).
[group('build')]
build-cuda arch="sm_90": prepare-store
    @if ! command -v nvcc >/dev/null 2>&1; then echo "ERROR: nvcc not found (run on Linux + NVIDIA GPU host)"; exit 1; fi
    nvcc -O3 -arch={{ arch }} -Xcompiler -fPIC -shared \
      -I"{{ justfile_directory() }}/csrc/include" \
      -I"{{ justfile_directory() }}/csrc/core" \
      -I"{{ justfile_directory() }}/csrc/tokenizers" \
      -DKONT_ENABLE_CUDA \
      "{{ justfile_directory() }}/csrc/backends/cuda/cuda_backend.cu" \
      "{{ justfile_directory() }}/csrc/core/topology.c" \
      "{{ justfile_directory() }}/csrc/core/arena.c" \
      "{{ justfile_directory() }}/csrc/core/scheduler.c" \
      "{{ justfile_directory() }}/csrc/core/model.c" \
      "{{ justfile_directory() }}/csrc/core/registry.c" \
      "{{ justfile_directory() }}/csrc/core/speculative.c" \
      "{{ justfile_directory() }}/csrc/core/spec_batch.c" \
      "{{ justfile_directory() }}/csrc/core/lineage_pool.c" \
      "{{ justfile_directory() }}/csrc/core/dfa.c" \
      "{{ justfile_directory() }}/csrc/formats/safetensors.c" \
      "{{ justfile_directory() }}/csrc/formats/quant_pack.c" \
      "{{ justfile_directory() }}/csrc/formats/gguf.c" \
      "{{ justfile_directory() }}/csrc/tokenizers/hf_bpe_loader.c" \
      "{{ justfile_directory() }}/csrc/tokenizers/hf_bpe_encode.c" \
      "{{ justfile_directory() }}/csrc/tokenizers/gguf_vocab.c" \
      "{{ justfile_directory() }}/csrc/backends/cpu/cpu_backend.c" \
      -lcuda -lcudart -lcublas -lpthread -lm \
      -o "{{ native_runtime_dir }}/libkontinuum_substrate.so"

# Clean local compiled artifacts.
[group('build')]
clean:
    if [ -d "{{ gerbil_path }}" ]; then GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} clean || true; fi
    rm -rf "{{ gerbil_path }}/lib/tao3k/kontinuum" "{{ gerbil_path }}/lib/static/tao3k__kontinuum__"* "{{ smp_lib_dir }}" "{{ native_runtime_dir }}" "{{ gerbil_path }}/bin/kontinuum-"*
