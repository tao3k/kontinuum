# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Portable OS-agnostic C11 core + formats + tokenizers + CPU SIMD substrate sources.
# Shared identically across Linux (CPU/CUDA/Ascend/ROCm) and macOS (CPU/Metal) builds.
c_portable_sources := "core/topology core/platform_catalog core/dtype_traits core/arena core/arena_dram core/scheduler core/model core/registry core/speculative core/spec_batch core/lineage_pool core/dfa core/sampler verify/verify_dram verify/verify_spec_tiering verify/verify_spec_coexec verify/verify_multiarch formats/safetensors formats/quant_pack formats/gguf formats/gguf_writer tokenizers/hf_bpe_loader tokenizers/hf_bpe_encode tokenizers/gguf_vocab backends/cpu/cpu_kernels backends/cpu/cpu_backend"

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

# Build the modular audited C11 + pluggable backend engine substrate library & Gerbil FFI (ADR-0002, ADR-0006, ADR-0009).
[group('build')]
build-substrate: prepare-store
    if [ "$(uname -s)" = "Darwin" ]; then \
      objs=""; \
      for src in {{ c_portable_sources }}; do \
        obj="{{ native_runtime_dir }}/$(echo "$src" | tr '/' '_').o"; \
        {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra -fPIC -c \
          -I"{{ justfile_directory() }}/csrc/include" \
          -I"{{ justfile_directory() }}/csrc/core" \
          -I"{{ justfile_directory() }}/csrc/tokenizers" \
          -DKONT_ENABLE_ACCELERATE -DKONT_ENABLE_METAL \
          "{{ justfile_directory() }}/csrc/${src}.c" \
          -o "${obj}"; \
        objs="${objs} ${obj}"; \
      done; \
      for msrc in metal_runtime metal_eval_pso metal_quant_dispatch metal_lineage_gqa metal_ctx metal_exec; do \
        mobj="{{ native_runtime_dir }}/backends_metal_${msrc}.o"; \
        {{ darwin_env }} cc -O3 -fobjc-arc -Wall -Wextra -fPIC -c \
          -I"{{ justfile_directory() }}/csrc/include" \
          -I"{{ justfile_directory() }}/csrc/core" \
          -I"{{ justfile_directory() }}/csrc/backends/metal" \
          -DKONT_ENABLE_METAL \
          "{{ justfile_directory() }}/csrc/backends/metal/${msrc}.m" \
          -o "${mobj}"; \
        objs="${objs} ${mobj}"; \
      done; \
      {{ darwin_env }} cc -shared ${objs} \
        -framework Accelerate -framework Metal -framework MetalPerformanceShaders -framework Foundation -lpthread -lm \
        -install_name "{{ native_lib_path }}" \
        -o "{{ native_lib_path }}"; \
      {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra \
        -I"{{ justfile_directory() }}/csrc/include" \
        "{{ justfile_directory() }}/csrc/backends/metal/kontinuum_metal_eval_worker.c" \
        -L"{{ native_runtime_dir }}" -lkontinuum_substrate -Wl,-rpath,"{{ native_runtime_dir }}" \
        -o "{{ native_runtime_dir }}/kontinuum-metal-eval-worker"; \
    else \
      objs=""; \
      for src in {{ c_portable_sources }}; do \
        obj="{{ native_runtime_dir }}/$(echo "$src" | tr '/' '_').o"; \
        {{ darwin_env }} cc -O3 -std=c11 -D_POSIX_C_SOURCE=200809L -D_DEFAULT_SOURCE -Wall -Wextra -fPIC -c \
          -I"{{ justfile_directory() }}/csrc/include" \
          -I"{{ justfile_directory() }}/csrc/core" \
          -I"{{ justfile_directory() }}/csrc/tokenizers" \
          "{{ justfile_directory() }}/csrc/${src}.c" \
          -o "${obj}"; \
        objs="${objs} ${obj}"; \
      done; \
      {{ darwin_env }} cc -shared ${objs} -lpthread -lm -o "{{ native_lib_path }}"; \
    fi
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} \
      gxc -O -d "{{ gerbil_path }}/lib" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      csrc/ffi-platform.ss csrc/ffi-arena.ss csrc/ffi-engine.ss csrc/ffi.ss

# Verify strictly portable POSIX C11 CPU-only substrate (ZERO Metal, ZERO Accelerate) + execute native 0-ULP verifier on native SIMD & scalar fallback.
[group('build')]
verify-portable-c11: prepare-store
    mkdir -p "{{ native_runtime_dir }}/portable-check"
    objs=""; \
    for src in {{ c_portable_sources }} backends/ascend/ascend_backend backends/rocm/rocm_backend backends/vulkan/vulkan_backend; do \
      obj="{{ native_runtime_dir }}/portable-check/$(echo "$src" | tr '/' '_').o"; \
      {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra -Werror -fPIC -c \
        -I"{{ justfile_directory() }}/csrc/include" \
        -I"{{ justfile_directory() }}/csrc/core" \
        -I"{{ justfile_directory() }}/csrc/tokenizers" \
        "{{ justfile_directory() }}/csrc/${src}.c" \
        -o "${obj}"; \
      objs="${objs} ${obj}"; \
    done; \
    {{ darwin_env }} cc -shared ${objs} -lpthread -lm -o "{{ native_runtime_dir }}/portable-check/libkontinuum_portable.{{ native_lib_ext }}"; \
    {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra -Werror \
      -I"{{ justfile_directory() }}/csrc/include" \
      "{{ justfile_directory() }}/csrc/tools/verify_portable_cpu.c" ${objs} \
      -lpthread -lm -o "{{ native_runtime_dir }}/portable-check/verify_portable_native"; \
    "{{ native_runtime_dir }}/portable-check/verify_portable_native"; \
    {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra -Werror -DKONT_CPU_FORCE_SCALAR -fPIC -c \
      -I"{{ justfile_directory() }}/csrc/include" \
      -I"{{ justfile_directory() }}/csrc/core" \
      "{{ justfile_directory() }}/csrc/backends/cpu/cpu_kernels.c" \
      -o "{{ native_runtime_dir }}/portable-check/backends_cpu_cpu_kernels.o"; \
    {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra -Werror \
      -I"{{ justfile_directory() }}/csrc/include" \
      "{{ justfile_directory() }}/csrc/tools/verify_portable_cpu.c" ${objs} \
      -lpthread -lm -o "{{ native_runtime_dir }}/portable-check/verify_portable_scalar"; \
    "{{ native_runtime_dir }}/portable-check/verify_portable_scalar"; \
    {{ darwin_env }} c++ -O3 -std=c++17 -Wall -Wextra -Werror \
      -I"{{ justfile_directory() }}/csrc/include" \
      -I"{{ justfile_directory() }}/csrc/core" \
      -I"{{ justfile_directory() }}/csrc/verify" \
      "{{ justfile_directory() }}/csrc/tools/verify_cuda_vmm_ci.cc" ${objs} \
      -lpthread -lm -o "{{ native_runtime_dir }}/portable-check/verify_cuda_vmm_ci"; \
    "{{ native_runtime_dir }}/portable-check/verify_cuda_vmm_ci"; \
    {{ darwin_env }} cc -O3 -std=c11 -Wall -Wextra -Werror \
      -I"{{ justfile_directory() }}/csrc/include" \
      -I"{{ justfile_directory() }}/csrc/core" \
      -I"{{ justfile_directory() }}/csrc/verify" \
      "{{ justfile_directory() }}/csrc/tools/verify_accel_backends_ci.c" ${objs} \
      -lpthread -lm -o "{{ native_runtime_dir }}/portable-check/verify_accel_backends_ci"; \
    "{{ native_runtime_dir }}/portable-check/verify_accel_backends_ci"
    rm -rf "{{ native_runtime_dir }}/portable-check"
    @echo "PORTABLE_POSIX_C11_SUBSTRATE_OK (zero Metal/Accelerate, native SIMD + scalar + CUDA/Ascend/ROCm/Vulkan CI executed & verified)"

# Compile all Yuanxu domain mounts declared in init.ss via `gerbil build` (parallel GERBIL_BUILD_CORES).
[group('build')]
build *args: build-substrate
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} build {{ args }}

# Compile only the True-SMP FFI modules into `smp_lib_dir` (shared by serve & SMP benchmarks).
[private]
build-smp-ffi: build-substrate
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      csrc/ffi-platform.ss csrc/ffi-arena.ss csrc/ffi-engine.ss csrc/ffi.ss

# Incrementally compile local upstream `gerbil-poo` + `gebril-yuanxu` + `gerbil-ascent` + `tao3k/agentic-ai-lab`
# (temporal-causality, ai-agentic-context, funflow, cedar, graph-engine) under True-SMP Gerbil into `smp_gerbil_path/lib` (ADR-0014).
# Zero network access: reads solely from local `.gerbil/pkg/github.com/tao3k/*` and skips when fresh.
[private]
build-smp-upstream: prepare-store
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    @sentinel="{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/governance/policy/strict-mediation.o1"; \
    if [ -f "$sentinel" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/graph-engine/durable-event-bridge.o1" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/graph-engine/fleet-orchestrator.o1" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/graph-engine/cyclic-subgraph.o1" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/graph-engine/marlin-handoff.o1" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/graph-engine/governed-context-bridge.o1" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-epistemic-consolidation.o1" ] && [ -f "{{ smp_gerbil_path }}/lib/tao3k/agentic-ai-lab/modules/temporal-causality/evidence/calibration.o1" ]; then \
      exit 0; \
    fi; \
    pkg_root="{{ gerbil_path }}/pkg/github.com/tao3k"; \
    if [ ! -d "$pkg_root/gerbil-poo" ]; then pkg_root="{{ lab_cohort_root }}/pkg/github.com/tao3k"; fi; \
    lab_src="$pkg_root/agentic-ai-lab"; \
    out="{{ smp_gerbil_path }}/lib"; \
    echo "[build-smp-upstream] Compiling local gerbil-poo + gebril-yuanxu + gerbil-ascent + agentic-ai-lab into $out ..."; \
    (cd "$pkg_root/gerbil-poo" && GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="$out:{{ smp_lib_dir }}" {{ darwin_env }} "{{ smp_gerbil_bin }}/gxi" build.ss compile); \
    (cd "$pkg_root/gebril-yuanxu" && GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="$out:{{ smp_lib_dir }}" {{ darwin_env }} "{{ smp_gerbil_bin }}/gxi" -e '(import :std/make "./core-spec.ss") (def mods (quote ("module-system/selection/init-syntax" "module-system/source/autoload-declarations" "module-system/source/module-binding" "prelude" "types/contracts" "composition/roles" "module-system/source/observations" "module-system/building/program-products" "module-system/source/compiled-role" "object/role-syntax" "object/syntax" "ops/types" "ops/progress" "ops/func" "ops/config" "ops/process-script" "module-system/source/objects" "module-system/source/publication" "module-system/schema/relations" "module-system/types" "module-system/config" "module-system/objects" "module-system/authoring/roles" "module-system/source/interface" "module-system/source/role-forms" "utilities/algorithms" "module-system/authoring/import-policy" "utilities/product-syntax" "utilities/final-projection-syntax" "module-system/observability/presentation" "module-system/authoring/admission" "module-system/source/imports" "module-system/selection/flags" "module-system/selection/objects" "module-system/source/init" "module-system/source/admission" "module-system/graph/funs" "utilities/functional" "module-system/feature/model" "module-system/feature/resolver" "module-system/feature/feature-manifest" "module-system/feature/composition" "module-system/convergence/types" "module-system/source/selection" "module-system/feature/scope" "module-system/building/products" "module-system/building/source-package" "module-system/source/types" "module-system/source/deferred-declaration" "module-system/bootstrap/body-inclusion" "module-system/source/config-prelude" "module-system/source/module-prelude" "graph/types-core" "graph/algorithms-list-support" "graph/algorithms" "profile-composition/module-prototype-syntax" "configuration/slot-origin" "admission/source" "configuration/json" "configuration/diagnostics" "types/ports" "module-system/source/build-binding" "module-system/building/interface" "module-system/selection/init-expansion" "module-system/building/program-publication" "module-system/interface" "module-system/source/static-inputs" "module-system/building/build-projection" "module-system/loader/load-path" "module-system/source/collection" "module-system/source/directory" "module-system/source/reader-evaluation" "module-system/source/reader-support" "module-system/source/import-provenance" "module-system/source/reader-session" "module-system/source/role-context" "module-system/source/reader-preparation" "module-system/source/reader-guards" "module-system/source/configuration-reader" "module-system/source/publication-reader" "module-system/source/reader" "module-system/building/configuration-source" "module-system/building/source-closure" "lang" "module-system/source/preparation" "module-system/source/link" "module-system/feature/capability-model" "module-system/building/package" "module-system/building/artifacts" "module-system/source/build" "ops/selected-packages" "ops/objects"))) (def existing (filter (lambda (m) (file-exists? (string-append m ".ss"))) mods)) (def spec (map (lambda (m) (list (quote gxc:) m "-cc-options" "-O0 -D___SINGLE_HOST_LIMIT=512")) existing)) (make spec srcdir: "." libdir: "'"$out"'" optimize: #f)'); \
    (cd "$pkg_root/gerbil-ascent" && GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="$out:{{ smp_lib_dir }}" {{ darwin_env }} "{{ smp_gerbil_bin }}/gxi" -e '(import :std/make) (def (collect-ss d) (let lp ((fs (directory-files d)) (acc (quote ()))) (if (null? fs) acc (let ((f (car fs))) (if (and (> (string-length f) 3) (string=? (substring f (- (string-length f) 3) (string-length f)) ".ss")) (lp (cdr fs) (cons (string-append d "/" (substring f 0 (- (string-length f) 3))) acc)) (lp (cdr fs) acc)))))) (def spec (map (lambda (m) (list (quote gxc:) m "-cc-options" "-O0 -D___SINGLE_HOST_LIMIT=512")) (append (collect-ss "core") (collect-ss "table") (collect-ss "rules") (collect-ss "program")))) (make spec srcdir: "." libdir: "'"$out"'" optimize: #f)'); \
    (cd "$lab_src" && GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="$out:{{ smp_lib_dir }}" {{ darwin_env }} "{{ smp_gerbil_bin }}/gxi" -e '(import :std/make) (def spec (map (lambda (m) (list (quote gxc:) m "-cc-options" "-O0 -D___SINGLE_HOST_LIMIT=512")) (quote ("modules/temporal-causality/time/types" "modules/temporal-causality/time/funs" "modules/temporal-causality/time/objects" "modules/temporal-causality/time/bitemporal-cone" "modules/temporal-causality/revisions/types" "modules/temporal-causality/revisions/objects" "modules/temporal-causality/revisions/funs" "modules/temporal-causality/truth-maintenance/types" "modules/temporal-causality/truth-maintenance/objects" "modules/temporal-causality/truth-maintenance/funs" "modules/temporal-causality/evidence/types" "modules/temporal-causality/evidence/objects" "modules/temporal-causality/evidence/funs" "modules/temporal-causality/evidence/calibration" "modules/ai-agentic-context/types" "modules/ai-agentic-context/funs-features" "modules/ai-agentic-context/objects" "modules/ai-agentic-context/funs-scope" "modules/ai-agentic-context/funs-trust-lattice" "modules/ai-agentic-context/funs-epistemic-consolidation" "modules/ai-agentic-context/funs-assembly-pipeline" "modules/funflow/durable-dag" "modules/funflow/control-plane/projection-syntax" "modules/funflow/control-plane/failure" "modules/funflow/control-plane/signatures" "modules/funflow/control-plane/roles" "modules/funflow/control-plane/task" "modules/funflow/control-plane/flow-strand" "modules/funflow/control-plane/flow-declarations" "modules/funflow/control-plane/flow" "modules/funflow/control-plane/graph" "modules/funflow/control-plane/receipt" "modules/funflow/control-plane/strategy" "modules/funflow/control-plane/policy" "modules/funflow/control-plane/runtime-protocol" "modules/funflow/control-plane/runtime-command-invocation" "modules/funflow/control-plane/runtime-adapter" "modules/funflow/control-plane/runner-support/validation" "modules/funflow/control-plane/runner-support/receipt" "modules/funflow/control-plane/runner-support/adapter-dispatch" "modules/funflow/control-plane/replay" "modules/funflow/control-plane/runner" "modules/funflow/cas-store" "modules/funflow/governed-runner" "modules/authorization/providers/cedar/objects" "modules/graph-engine/obligation-graph" "modules/graph-engine/ascent-reconciler" "modules/graph-engine/dag-frontier-scheduler" "modules/graph-engine/synthesis-oracle" "modules/graph-engine/delegation-fence" "modules/graph-engine/convergent-tree" "modules/graph-engine/journal-handoff" "modules/graph-engine/task-actor" "modules/graph-engine/marlin-handoff" "modules/graph-engine/governed-context-bridge" "modules/graph-engine/cyclic-subgraph" "modules/graph-engine/atomic-effect-orchestrator" "modules/graph-engine/unified-effect-driver" "modules/graph-engine/fleet-orchestrator" "modules/graph-engine/durable-event-bridge" "modules/governance/policy/authorized-effect-token" "modules/governance/policy/strict-mediation")))) (make spec srcdir: "." libdir: "'"$out"'" optimize: #f)')

# Compile the shared True-SMP modular benchmark libraries into `smp_lib_dir`.
[private]
build-smp-libs: build-smp-ffi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      benchmarks/lib/common.ss benchmarks/lib/adaptive-scheduler.ss benchmarks/lib/compare-tree-workloads.ss benchmarks/lib/compare-agent-workloads.ss benchmarks/lib/metal-mvp0-workloads.ss benchmarks/lib/smp-fork-baselines.ss

# Gate G1 (Linux): Build audited NVIDIA CUDA VMM + 0-ULP FP16/Q4_0 backend on Linux+NVCC hosts (H100/B200).
[group('build')]
build-cuda arch="sm_90": prepare-store
    @if [ "$(uname -s)" != "Linux" ]; then echo "ERROR: CUDA production backend targets Linux"; exit 1; fi
    @if ! command -v nvcc >/dev/null 2>&1; then echo "ERROR: nvcc not found (run on Linux + NVIDIA GPU host)"; exit 1; fi
    srcs=""; \
    for src in {{ c_portable_sources }}; do srcs="${srcs} {{ justfile_directory() }}/csrc/${src}.c"; done; \
    nvcc -O3 -arch={{ arch }} -Xcompiler -fPIC -shared \
      -I"{{ justfile_directory() }}/csrc/include" \
      -I"{{ justfile_directory() }}/csrc/core" \
      -I"{{ justfile_directory() }}/csrc/tokenizers" \
      -DKONT_ENABLE_CUDA \
      "{{ justfile_directory() }}/csrc/backends/cuda/cuda_backend.cu" \
      ${srcs} \
      -lcuda -lcudart -lcublas -lpthread -lm \
      -o "{{ native_runtime_dir }}/libkontinuum_substrate.so"

# Gate G2 (Linux): Build Huawei Ascend 910B/910C CANN/AscendCL NPU backend on Linux+CANN hosts.
[group('build')]
build-ascend cann_root="/usr/local/Ascend/ascend-toolkit/latest": prepare-store
    @if [ "$(uname -s)" != "Linux" ]; then echo "ERROR: Ascend NPU backend targets Linux"; exit 1; fi
    @if [ ! -f "{{ cann_root }}/include/acl/acl.h" ]; then echo "ERROR: Ascend CANN SDK not found at {{ cann_root }}"; exit 1; fi
    objs=""; \
    for src in {{ c_portable_sources }} backends/ascend/ascend_backend; do \
      obj="{{ native_runtime_dir }}/$(echo "$src" | tr '/' '_').o"; \
      cc -O3 -std=c11 -D_POSIX_C_SOURCE=200809L -D_DEFAULT_SOURCE -Wall -Wextra -fPIC -c \
        -I"{{ justfile_directory() }}/csrc/include" \
        -I"{{ justfile_directory() }}/csrc/core" \
        -I"{{ justfile_directory() }}/csrc/tokenizers" \
        -I"{{ cann_root }}/include" \
        -DKONT_ENABLE_ASCEND \
        "{{ justfile_directory() }}/csrc/${src}.c" \
        -o "${obj}"; \
      objs="${objs} ${obj}"; \
    done; \
    cc -shared ${objs} -L"{{ cann_root }}/lib64" -lascendcl -lpthread -lm \
      -Wl,-rpath,"{{ cann_root }}/lib64" \
      -o "{{ native_runtime_dir }}/libkontinuum_substrate.so"

# Gate G3 (Linux): Build AMD ROCm/HIP backend on Linux+ROCm hosts (Instinct MI250/MI300X).
[group('build')]
build-rocm rocm_root="/opt/rocm": prepare-store
    @if [ "$(uname -s)" != "Linux" ]; then echo "ERROR: ROCm/HIP backend targets Linux"; exit 1; fi
    @if ! command -v hipcc >/dev/null 2>&1; then echo "ERROR: hipcc not found (run on Linux + AMD ROCm host)"; exit 1; fi
    srcs=""; \
    for src in {{ c_portable_sources }} backends/rocm/rocm_backend; do srcs="${srcs} {{ justfile_directory() }}/csrc/${src}.c"; done; \
    hipcc -O3 -fPIC -shared \
      -I"{{ justfile_directory() }}/csrc/include" \
      -I"{{ justfile_directory() }}/csrc/core" \
      -I"{{ justfile_directory() }}/csrc/tokenizers" \
      -I"{{ rocm_root }}/include" \
      -DKONT_ENABLE_ROCM \
      ${srcs} -lpthread -lm \
      -o "{{ native_runtime_dir }}/libkontinuum_substrate.so"

# Clean local compiled artifacts.
[group('build')]
clean:
    if [ -d "{{ gerbil_path }}" ]; then GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} clean || true; fi
    rm -rf "{{ gerbil_path }}/lib/tao3k/kontinuum" "{{ gerbil_path }}/lib/static/tao3k__kontinuum__"* "{{ smp_lib_dir }}" "{{ native_runtime_dir }}" "{{ gerbil_path }}/bin/kontinuum-"*
