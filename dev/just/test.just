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
test-server-unit:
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

# Run the Phase 17A (ModelSpec Graph IR + Bare-Pointer MPS) & 17B (Live SRFI-226 + Byte-DFA COW Repair) E2E verifier.
[group('verification')]
verify-phase17 model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-serve
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe -o "{{ gerbil_path }}/bin/kontinuum-phase17-verify" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      benchmarks/phase17-directions-ab-verify.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ gerbil_path }}/bin/kontinuum-phase17-verify" -:p4,max-heap=1G

# Run the Phase 18A (Executing ModelSpec Graph IR + Real FP16 MPS) & 18B (Batched 4-Branch SRFI-226 COW Tree-Race) E2E verifier.
[group('verification')]
verify-phase18 model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-serve
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe -o "{{ gerbil_path }}/bin/kontinuum-phase18-verify" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      benchmarks/phase18-spec-tree-verify.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ gerbil_path }}/bin/kontinuum-phase18-verify" -:p4,max-heap=1G

# Run the Phase 19A (Cross-Backend ModelSpec CPU==Metal) & 19B (3-Process Distributed Parallel Tree-Race + Remote Cancel) E2E verifier.
[group('verification')]
verify-phase19 model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-serve
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe -o "{{ gerbil_path }}/bin/kontinuum-phase19-verify" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      benchmarks/phase19-distributed-race-verify.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ gerbil_path }}/bin/kontinuum-phase19-verify" -:p4,max-heap=1G

# Run the Phase 20A (CPU/Metal/CUDA/Ascend ModelSpec + Fast MPS HTTP) & 20B (4-Process SIGKILL-Resilient Distributed Tree-Race) E2E verifier.
[group('verification')]
verify-phase20 model_dir=".cache/models/Qwen2.5-0.5B-Instruct": build-serve
    @if [ -z "{{ smp_gerbil_bin }}" ] || [ ! -x "{{ smp_gerbil_bin }}/gxc" ]; then echo "ERROR: KONTINUUM_SMP_GERBIL_BIN not found"; exit 1; fi
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib:{{ native_runtime_dir }}" GERBIL_LOADPATH="{{ smp_lib_dir }}:{{ smp_gerbil_path }}/lib:{{ smp_gerbil_home }}/lib" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe -o "{{ gerbil_path }}/bin/kontinuum-phase20-verify" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}" \
      benchmarks/phase20-crash-resilient-and-spec-verify.ss
    KONTINUUM_MODEL_DIR="{{ model_dir }}" "{{ gerbil_path }}/bin/kontinuum-phase20-verify" -:p4,max-heap=1G
