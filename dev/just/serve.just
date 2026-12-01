# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

smp_serve_bin := gerbil_path + "/bin/kontinuum-serve"

# Compile the OpenAI HTTP/SSE True-SMP inference server binary without launching it.
# Links directly against True-SMP-compiled upstream `tao3k/agentic-ai-lab` (ASCENT + POO)
# in `smp_gerbil_path/lib` (ADR-0014).
[group('serve')]
build-serve: build-smp-ffi build-smp-upstream
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_gerbil_path }}/lib:{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      runtime/evolution/atomic.ss runtime/temporal-causality/store.ss runtime/evidence/store.ss runtime/evolution/engine.ss kernel/tile-schedule/funcs.ss kernel/tile-schedule/online-solver.ss compiler/c4-graph-kv/core.ss compiler/contract-decoder/plan-validator.ss compiler/contract-decoder/regex-ast.ss compiler/contract-decoder/dfa-compiler.ss compiler/contract-decoder/tool-call-compiler.ss compiler/ascent-scheduler/admission.ss
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_gerbil_path }}/lib:{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -d "{{ smp_lib_dir }}" \
      -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      server/route-contract.ss server/http-json.ss server/wire-schema.ss server/sampler-config.ss server/fact-store.ss server/plan-repair.ss server/control-envelope.ss server/trust-governance.ss server/marlin-dispatch.ss server/evolution-dispatch.ss server/graph-frontier.ss server/convergent-trunk.ss server/fleet-orchestrator.ss server/security-gates.ss server/epistemic-consolidation.ss server/context-assembly.ss server/control-pipeline.ss server/graph-kv-serve.ss server/serve-types.ss server/kv-slice-worker.ss server/kv-offload.ss server/kv-tiering.ss server/lineage-pool.ss server/spec-pipeline.ss server/dfa-tools.ss server/hw-calibration.ss server/mode-selector.ss server/spec-batch.ss server/prefill-coalescer.ss server/causal-dispatch.ss server/online-cut-policy.ss server/metrics-routes.ss server/rollback-engine.ss server/scheduler-core.ss
    GERBIL_PATH="{{ smp_gerbil_path }}" GERBIL_HOME="{{ smp_gerbil_home }}" GERBIL_GSC="{{ smp_gsc_bin }}" DYLD_FALLBACK_LIBRARY_PATH="{{ smp_gerbil_home }}/lib" GERBIL_LOADPATH="{{ smp_gerbil_path }}/lib:{{ smp_lib_dir }}" {{ darwin_env }} \
      "{{ smp_gerbil_bin }}/gxc" -O -exe \
      -cc-options "-I{{ justfile_directory() }}/csrc/include -D___SINGLE_HOST_LIMIT=512" \
      -ld-options "-L{{ native_runtime_dir }} -lkontinuum_substrate -Wl,-rpath,{{ native_runtime_dir }}{{ smp_rpath }}" \
      -o "{{ smp_serve_bin }}" bin/kontinuum-serve.ss

# Compile and launch the True-SMP Continuous-Batching OpenAI HTTP/SSE inference server (zero Python/Rust).
[group('serve')]
serve port="8080" model_dir=".cache/models/Qwen2.5-0.5B-Instruct" dtype="q4_0" backend="auto" format="auto" workers="8": build-serve
    KONTINUUM_PORT="{{ port }}" KONTINUUM_MODEL_DIR="{{ model_dir }}" KONTINUUM_DTYPE="{{ dtype }}" KONTINUUM_BACKEND="{{ backend }}" KONTINUUM_FORMAT="{{ format }}" "{{ smp_serve_bin }}" "-:p{{ workers }},max-heap={{ gerbil_max_heap }}"
