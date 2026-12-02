# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Enforce Yuanxu Loader test ownership and t/yanxu/<Mount>/<owner>/ layout contract.
[group('test')]
test-layout: build
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} test -v 3 t/integration/module-publication/loader-ownership-test.ss

# Run the Yuanxu layout gate followed by every Loader-owned module suite under t/yanxu/.
[group('test')]
test: test-layout
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} test -v 3 't/yanxu/...'

# Run pure-Scheme True-SMP server module unit suites (zero live model weights required).
[group('test')]
test-server-unit: build-serve
    @test -n "{{ smp_gerbil_bin }}" || { echo "ERR: True-SMP Gerbil toolchain not found (set KONTINUUM_SMP_GERBIL_BIN)"; exit 1; }
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ justfile_directory() }}" {{ darwin_env }} "{{ smp_gerbil_bin }}/gerbil" -:p1,max-heap={{ gerbil_max_heap }},debug=q test -v 4 t/integration/server/*-test.ss </dev/null

# Run the pure-Scheme sealed 5-route OpenAI + tight-arena stress + Q8_0 KV + Tier-3 Disk KV live E2E suites.
[group('test')]
test-e2e: build-serve
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} test -v 3 t/integration/http/sealed-openai-e2e-test.ss t/integration/http/sealed-governance-stress-e2e-test.ss t/integration/http/sealed-kv-quant-e2e-test.ss t/integration/http/sealed-disk-kv-e2e-test.ss

# Run the pure-Scheme sealed 5-route OpenAI HTTP/SSE live E2E suite on Portable POSIX C11 SMP CPU (ZERO Metal/CUDA).
[group('test')]
test-e2e-cpu: build-serve
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} test -v 3 t/integration/http/sealed-cpu-openai-e2e-test.ss

# Run the pure-Scheme ADR-0013 Stage 4A multi-architecture (Qwen3 QK-RMSNorm & Llama-3) Safetensors+GGUF CPU/Metal live E2E parity suite.
[group('test')]
test-e2e-multiarch: build-serve
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} test -v 3 t/integration/http/sealed-multiarch-e2e-test.ss

# Run the pure-Scheme ADR-0018 Zero-Copy COW Multi-Choice (`n>1`) & Full OpenAI Sampling (penalties/min_p/logit_bias) live E2E suite.
[group('test')]
test-e2e-multi-choice: build-serve
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} test -v 3 t/integration/http/sealed-multi-choice-e2e-test.ss

# Run the pure-Scheme ADR-0020 Zero-Copy Quantized GGUF MLA/DSA & Sparse MoE live HTTP/SSE CPU/Metal parity & Disk warm-boot suite.
[group('test')]
test-e2e-mla-moe: build-serve
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} test -v 3 t/integration/http/sealed-mla-moe-e2e-test.ss

# Run the pure-Scheme ADR-0023 Zero-Copy Quantized GGUF Hybrid Gated DeltaNet SSM + GQA + MoE live HTTP/SSE CPU/Metal parity & Disk warm-boot suite.
[group('test')]
test-e2e-hybrid-ssm: build-serve
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gerbil {{ gerbil_runtime_opts }} test -v 3 t/integration/http/sealed-hybrid-ssm-e2e-test.ss

# Execute the RFC 0001 Phase-0 verification scenario through the Yuanxu Scenarios mount.
[group('verification')]
verify-phase0: build
    GERBIL_PATH="{{ gerbil_path }}" GERBIL_LOADPATH="{{ kontinuum_loadpath }}" {{ darwin_env }} gxi {{ gerbil_runtime_opts }} -e '(import (only-in :clan/poo/object .get) :tao3k/kontinuum/init) ((.get (.get Scenarios mvp-phase0) run-phase0-verification))'

# Run the live multi-process distributed Gerbil :std/ensemble/network + :std/actor cluster E2E verifier.
[group('verification')]
verify-distributed-cluster model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-serve
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe -o "{{ gerbil_path }}/bin/kontinuum-distributed-cluster-verify" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      benchmarks/distributed-cluster-e2e-verify.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ gerbil_path }}/bin/kontinuum-distributed-cluster-verify" -:p4,max-heap=1G

# Run the ModelSpec Graph IR + Bare-Pointer MPS + SRFI-226 Byte-DFA COW Repair E2E verifier.
[group('verification')]
verify-model-spec-repair model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-serve
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe -o "{{ gerbil_path }}/bin/kontinuum-model-spec-repair-verify" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      benchmarks/model-spec-and-srfi226-repair-verify.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ gerbil_path }}/bin/kontinuum-model-spec-repair-verify" -:p4,max-heap=1G

# Run the Executing ModelSpec Graph IR + Batched 4-Branch SRFI-226 Tree-Race E2E verifier.
[group('verification')]
verify-spec-tree-race model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-serve
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe -o "{{ gerbil_path }}/bin/kontinuum-spec-tree-race-verify" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      benchmarks/spec-exec-and-tree-race-verify.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ gerbil_path }}/bin/kontinuum-spec-tree-race-verify" -:p4,max-heap=1G

# Run the Cross-Backend ModelSpec (CPU==Metal) + 3-Process Distributed Parallel Tree-Race & Remote Cancel E2E verifier.
[group('verification')]
verify-distributed-tree-race model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-serve
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe -o "{{ gerbil_path }}/bin/kontinuum-dist-tree-race-verify" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      benchmarks/distributed-tree-race-cancel-verify.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ gerbil_path }}/bin/kontinuum-dist-tree-race-verify" -:p4,max-heap=1G

# Run the Multi-Backend ModelSpec + 4-Process SIGKILL-Resilient Distributed Tree-Race E2E verifier.
[group('verification')]
verify-crash-resilient-race model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-serve
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe -o "{{ gerbil_path }}/bin/kontinuum-crash-resilient-verify" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      benchmarks/crash-resilient-distributed-race-verify.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ gerbil_path }}/bin/kontinuum-crash-resilient-verify" -:p4,max-heap=1G

# Run the Dual-Plane Production `kontinuum-serve` (HTTP + Native `:std/ensemble/network` Actor) 3-Process Cluster E2E verifier.
[group('verification')]
verify-serve-ensemble-cluster model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-serve
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe -o "{{ gerbil_path }}/bin/kontinuum-serve-ensemble-cluster-verify" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      benchmarks/production-serve-ensemble-cluster-verify.ss
    KONTINUUM_SERVE_BIN="{{ gerbil_path }}/bin/kontinuum-serve" KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ gerbil_path }}/bin/kontinuum-serve-ensemble-cluster-verify" -:p4,max-heap=1G

# Run the Unified Checkpoint Protocol contract tests, O(prefix_blocks) COW scaling micro-probe, and 3-arm warm-prefix-cache attribution benchmark.
[group('verification')]
verify-checkpoint-attribution model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-serve
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxi" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" \
      KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ smp_gerbil_bin }}/gxi" -:p4,max-heap=1G benchmarks/checkpoint-repair-baseline-bench.ss

# Run the compiled One-Shot vs Multi-Shot live inference bridge & 3-serve Cost-Aware State-Placement Routing verifier.
[group('verification')]
verify-oneshot-and-placement model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-serve
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" benchmarks/oneshot-and-placement-inference-bench.ss
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" \
      KONTINUUM_SERVE_BIN="{{ gerbil_path }}/bin/kontinuum-serve" KONTINUUM_MODEL_DIR="{{ model_dir }}" \
      "{{ smp_gerbil_bin }}/gxi" -:p4,max-heap=1G -e '(import :tao3k/kontinuum/benchmarks/oneshot-and-placement-inference-bench)' -e '(main)' < /dev/null

# Run the GC-isolated concurrent SMP one-shot wave, organic queue-saturation placement, and live SIGKILL lost-KV failed-branch failover E2E.
[group('verification')]
verify-concurrent-placement-and-crash-recovery model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-serve
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" benchmarks/concurrent-placement-and-crash-recovery-bench.ss
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" \
      KONTINUUM_SERVE_BIN="{{ gerbil_path }}/bin/kontinuum-serve" KONTINUUM_MODEL_DIR="{{ model_dir }}" \
      "{{ smp_gerbil_bin }}/gxi" -:p4,max-heap=1G -e '(import :tao3k/kontinuum/benchmarks/concurrent-placement-and-crash-recovery-bench)' -e '(main)' < /dev/null

# Run custody-isolated Tier-3 shared-disk warm SIGKILL failover & live OS-process coordinator restart handover E2E.
[group('verification')]
verify-tier3-warm-failover-and-coordinator-ha model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-serve
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" benchmarks/tier3-warm-failover-and-coordinator-ha-bench.ss
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" \
      KONTINUUM_SERVE_BIN="{{ gerbil_path }}/bin/kontinuum-serve" KONTINUUM_SMP_GXI="{{ smp_gerbil_bin }}/gxi" KONTINUUM_MODEL_DIR="{{ model_dir }}" \
      "{{ smp_gerbil_bin }}/gxi" -:p4,max-heap=1G -e '(import :tao3k/kontinuum/benchmarks/tier3-warm-failover-and-coordinator-ha-bench)' -e '(main)' < /dev/null
