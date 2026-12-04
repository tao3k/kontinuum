#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Official Gerbil v0.19 `:std/make` incremental build driver for True-SMP
;;; FFI modules, runtime/compiler/server libraries, and `kontinuum-serve`
;;; executable (ADR-0021 Stage 21C — zero hand-rolled incremental shell logic).

(import :std/make)

(def +ffi-modules+
  '("compiler/abi/spec-tables"
    "csrc/ffi-syntax"
    "csrc/ffi-platform"
    "csrc/ffi-arena"
    "csrc/ffi-model-props"
    "csrc/ffi-engine"
    "csrc/ffi-looped"
    "csrc/ffi-verify"
    "csrc/ffi"))

(def +server-lib-modules+
  '("runtime/concurrency/atomic"
    "runtime/concurrency/control"
    "runtime/concurrency/nursery"
    "runtime/evolution/atomic"
    "runtime/temporal-causality/store"
    "runtime/evidence/store"
    "runtime/evolution/engine"
    "kernel/tile-schedule/funcs"
    "kernel/tile-schedule/online-solver"
    "compiler/abi/c/tree"
    "compiler/abi/c/audit"
    "compiler/abi/c-ast"
    "compiler/abi/gpu-dsl"
    "kernel/tile-pipeline/msl-staging-core"
    "kernel/tile-pipeline/msl-staging-fwht"
    "kernel/tile-pipeline/msl-staging"
    "kernel/tile-pipeline/cross-backend-ast"
    "kernel/tile-pipeline/tile-algebra"
    "kernel/tile-pipeline/ssm-ast"
    "kernel/tile-pipeline/qwen35-ops-ast"
    "kernel/tile-pipeline/ptq1-amx-ast"
    "kernel/tile-pipeline/ptq1-s18-roofline-ast"
    "compiler/c4-graph-kv/core"
    "compiler/c4-graph-kv/ascent-live"
    "compiler/c4-graph-kv/agent-shield"
    "compiler/graph-ir/dag-flags"
    "compiler/graph-ir/dag-lowerer"
    "compiler/graph-ir/plan-bytecode"
    "compiler/contract-decoder/plan-validator"
    "compiler/contract-decoder/regex-ast"
    "compiler/contract-decoder/dfa-compiler"
    "compiler/contract-decoder/tool-call-compiler"
    "compiler/program-ir/core"
    "compiler/ascent-scheduler/admission"
    "profiles/inference-profiles/concurrency-core"
    "profiles/inference-profiles/profile-records"
    "profiles/inference-profiles/kernel-profile"
    "profiles/platforms/macos-apple-silicon"
    "profiles/platforms/cuda-nvidia"
    "profiles/inference-profiles/runtime-core"
    "models/profile/binding-core"
    "models/looped-depth/oracles"
    "models/oracles/core-spec-sampler-oracles"
    "models/oracles/core-oracles"
    "models/oracles/spec-and-looped-oracles"
    "models/oracles/spec-batch-oracles"
    "models/oracles/tokenizer-and-q2t-oracles"
    "models/oracles/container-and-lineage-oracles"
    "models/oracles/frontier-tier3-and-cuda-oracles"
    "models/oracles/dfa-and-lineage-mla-oracles"
    "server/smp-pool"
    "server/effect-handlers"
    "server/smp-executor"
    "server/smp-prep-batch"
    "server/smp-prep"
    "server/smp-quant"
    "server/route-contract"
    "server/http-json"
    "server/sampler-config"
    "server/fact-store"
    "server/plan-repair"
    "server/kv-scope"
    "server/graph-kv-serve"
    "server/agent-context-shield"
    "server/checkpoint-protocol"
    "server/serve-types"
    "server/kv-disk-store"
    "server/kv-slice-worker"
    "server/kv-offload"
    "server/kv-tiering"
    "server/memory-governor"
    "server/layer-slice-continuation"
    "server/lineage-pool"
    "server/prompt-prefix-cache"
    "server/spec-pipeline"
    "server/spec-tree-actors"
    "server/self-spec"
    "server/dfa-tools"
    "server/multi-choice"
    "server/hw-calibration"
    "server/runtime-profile"
    "server/online-profile-tuner"
    "server/dag-compiler"
    "server/kernel-staging"
    "server/mode-selector"
    "server/smp-spec-verify"
    "server/moe-strata-cache"
    "server/dual-slot-pipeline"
    "server/pareto-kdt-governor"
    "server/self-spec-coalesced"
    "server/spec-batch"
    "server/prefill-coalescer"
    "server/causal-dispatch"
    "server/online-cut-policy"
    "server/rollback-engine"
    "server/actor-protocol/semantic-repair-actor"
    "server/program-verifiers"
    "server/continuation-vm-spec"
    "server/continuation-vm-prefill"
    "server/continuation-vm-branches"
    "server/continuation-vm"
    "server/metrics-routes"
    "server/actor-protocol/portable-checkpoint-actor"
    "server/actor-protocol/tree-repair-actor"
    "server/scheduler-core"
    "server/actor-protocol/ensemble-host"
    "server/actor-protocol/epoch-ledger"
    "server/actor-protocol/engine-actor"
    "server/actor-protocol/cluster-router"
    "server/actor-protocol/serve-ensemble"))

(def (main . args)
  (let* ((mode        (cond
                        ((and (pair? args) (string=? (car args) "--ffi-only"))  'ffi)
                        ((and (pair? args) (string=? (car args) "--libs-only")) 'libs)
                        (else 'serve)))
         ;; BUILD CONTRACT: Full `exe:` builds (`mode == 'serve`) MUST keep
         ;; `parallelize: #t` (separate parallel `.c -> .o` compilation via
         ;; `compile-executable-module/separate`). Setting
         ;; `KONTINUUM_BUILD_PARALLEL=0` on `exe:` falls back to a monolithic
         ;; single-file `gsc -exe` C compile that stalls for 5+ minutes.
         ;; To diagnose link/compile failures, use `KONTINUUM_BUILD_DEBUG=1` or
         ;; `KONTINUUM_BUILD_VERBOSE=1` (or `just build-serve-debug`), which
         ;; keeps parallel compilation enabled while surfacing full diagnostics.
         (parallel?   (not (equal? (getenv "KONTINUUM_BUILD_PARALLEL" "1") "0")))
         (debug?      (equal? (getenv "KONTINUUM_BUILD_DEBUG" "0") "1"))
         (verbose?    (or debug? (equal? (getenv "KONTINUUM_BUILD_VERBOSE" "0") "1")))
         (_           (when (and (eq? mode 'serve) (not parallel?))
                        (error "BUILD CONTRACT VIOLATION: KONTINUUM_BUILD_PARALLEL=0 is forbidden for exe builds (`kontinuum-serve`) because serial monolithic `gsc -exe` stalls for 5+ minutes. Use `KONTINUUM_BUILD_DEBUG=1` or `just build-serve-debug` to inspect linker/compiler steps while keeping parallel separate-object compilation enabled.")))
         (srcdir      (or (getenv "KONTINUUM_SRCDIR" #f) "."))
         (libdir      (or (getenv "KONTINUUM_SMP_LIBDIR" #f) ".gerbil/smp-lib"))
         (bindir      (or (getenv "KONTINUUM_BINDIR" #f) ".gerbil/bin"))
         (deps-file   (or (getenv "KONTINUUM_SMP_BUILD_DEPS" #f)
                          (string-append libdir "/smp-serve-build-deps")))
         (runtime-dir (or (getenv "KONTINUUM_NATIVE_RUNTIME_DIR" #f) ".gerbil/runtime"))
         (cc-opts     (string-append "-I" srcdir "/csrc/include -D___SINGLE_HOST_LIMIT=512"))
         (ld-opts     (string-append "-L" runtime-dir " -lkontinuum_substrate"))
         ;; Emit -rpath once on the final executable only (never on library .ldd files,
         ;; and omit GERBIL_HOME/lib since gxc#gerbil-rpath already injects it — avoids
         ;; Apple ld64 `duplicate -rpath` warnings).
         (exe-ld-opts (string-append "-L" runtime-dir " -lkontinuum_substrate -Wl,-rpath," runtime-dir))
         (mk-ffi      (lambda (m) `(gxc: ,m "-cc-options" ,cc-opts "-ld-options" ,ld-opts)))
         (mk-mod      (lambda (m) `(gxc: ,m "-cc-options" ,cc-opts)))
         (spec        (case mode
                        ((ffi)
                         (map mk-ffi +ffi-modules+))
                        ((libs)
                         (append (map mk-ffi +ffi-modules+)
                                 (map mk-mod +server-lib-modules+)))
                        (else
                         (append (map mk-ffi +ffi-modules+)
                                 (map mk-mod +server-lib-modules+)
                                 `((exe: "bin/kontinuum-serve"
                                         bin: "kontinuum-serve"
                                         "-cc-options" ,cc-opts
                                         "-ld-options" ,exe-ld-opts)))))))
    (make spec
          srcdir: srcdir
          libdir: libdir
          bindir: bindir
          build-deps: deps-file
          optimize: (not debug?)
          debug: (if debug? 'src #f)
          verbose: verbose?
          parallelize: parallel?)))
