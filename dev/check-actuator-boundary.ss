;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Build-Time Scheme/C Actuator & Zero-Legacy Metal Boundary Gate
;;; (`dev/check-actuator-boundary.ss`, invoked by root `build.ss --server`).
;;;
;;; Enforces (aligned with `runtime/emmu-kv/actuator-boundary.json`, Lean Thms 16–17,
;;; Quint INV-15..16):
;;;   - 0 forbidden C control-plane / legacy shader files (`emmu_kv_tree.c`, `metal_*_msl_*.h`, dead VPT headers)
;;;   - 0 Graph-Tree / speculative control-plane / per-model symbols in `metal_graph_*`
;;;   - 0 hardcoded `kernel void` shaders ANYWHERE in `csrc/backends/metal/`
;;;   - Strictly `<= 67` files in `csrc/backends/metal/`
;;;   - 3 Anti-C-Escape Hard Boundaries (CPU_CAST_ESCAPE, GPU_CONTROL_PLANE_ESCAPE, VENDOR_SYNTAX_IN_PORTABLE_IR)

(export assert-pure-scheme-control-plane-boundary!
        assert-no-server-umbrella-ffi-imports!)

(def (%str-eq-at? (hay : :string) (off : :fixnum) (pat : :string)) => :boolean
  (let ((hn (string-length hay)) (pn (string-length pat)))
    (and (fx>= off 0)
         (fx<= (fx+ off pn) hn)
         (let lp ((i 0))
           (cond ((fx>= i pn) #t)
                 ((char=? (string-ref hay (fx+ off i)) (string-ref pat i)) (lp (fx+ i 1)))
                 (else #f))))))

(def (%sub-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hlen (string-length hay)) (nlen (string-length needle)))
    (if (or (fx= nlen 0) (fx> nlen hlen))
      #f
      (let ((limit (fx- hlen nlen)))
        (let lp ((i 0))
          (cond ((fx> i limit) #f)
                ((%str-eq-at? hay i needle) #t)
                (else (lp (fx+ i 1)))))))))

(def (%str-pfx? (pfx : :string) (s : :string)) => :boolean
  (%str-eq-at? s 0 pfx))

(def (%str-sfx? (sfx : :string) (s : :string)) => :boolean
  (string-suffix? sfx s))

(def (%strip-comment (ln : :string))
  (let ((n (string-length ln)))
    (let lp ((i 0) (in-s? #f) (esc? #f))
      (cond
        ((= i n) ln)
        (in-s?
         (let ((ch (string-ref ln i)))
           (cond (esc? (lp (+ i 1) #t #f))
                 ((char=? ch #\\) (lp (+ i 1) #t #t))
                 ((char=? ch #\") (lp (+ i 1) #f #f))
                 (else (lp (+ i 1) #t #f)))))
        ((char=? (string-ref ln i) #\") (lp (+ i 1) #t #f))
        ((char=? (string-ref ln i) #\;) (substring ln 0 i))
        (else (lp (+ i 1) #f #f))))))

(def (%for-each-ss (dir : :string) (rel-pfx : :string) proc)
  (when (file-exists? dir)
    (for-each
      (lambda (name)
        (let ((full (string-append dir "/" name))
              (rel  (string-append rel-pfx "/" name)))
          (when (file-exists? full)
            (cond
              ((eq? (file-type full) 'directory) (%for-each-ss full rel proc))
              ((%str-sfx? ".ss" name) (proc full rel))))))
      (directory-files dir))))

(def (assert-pure-scheme-control-plane-boundary! (srcdir : :string)) => :void
  (let ((forb-files '("csrc/core/emmu_kv_tree.c"
                      "csrc/backends/metal/metal_graph_tree.m"
                      "csrc/backends/metal/metal_graph_batch.m"
                      "csrc/backends/metal/metal_graph_op_encode.m"
                      "csrc/backends/metal/metal_graph_msl_quant.h"
                      "csrc/backends/metal/metal_graph_msl_ops.h"
                      "csrc/backends/metal/metal_graph_msl_ssm.h"
                      "csrc/backends/metal/metal_graph_msl_batch.h"
                      "csrc/backends/metal/metal_graph_msl_batch_moe.h"
                      "csrc/backends/metal/metal_vpt_moe_async.h"
                      "csrc/backends/metal/metal_vpt_moe_bucketed.h"
                      "csrc/backends/metal/metal_vpt_moe_full_ffn.h"
                      "csrc/backends/metal/metal_vpt_moe_hybrid_cb.h"
                      "csrc/backends/metal/metal_vpt_moe_oopp_cb.h"
                      "csrc/backends/metal/metal_vpt_moe_unified_layer.h"
                      "csrc/backends/metal/metal_vpt_moe_ws128_concurrent.h"
                      "csrc/core/substrate_distributed_protocol_bridge.c"
                      "csrc/core/substrate_distributed_handoff_mesh.c"
                      "csrc/core/substrate_cluster_quorum_failover.c"
                      "csrc/core/substrate_federated_quorum_reconciler.c"
                      "csrc/core/substrate_topology_governor.c"
                      "csrc/core/substrate_durable_streaming_checkpoint.c"
                      "csrc/core/substrate_resumable_silicon_bank.c"
                      "csrc/core/substrate_streaming_silicon_fabric.c"
                      "csrc/ffi-resumable-silicon-bank.ss"
                      "csrc/ffi-streaming-silicon-fabric.ss"
                      "csrc/ffi-observability-quota-drain.ss"
                      "csrc/core/substrate_observability_quota_drain.c"
                      "csrc/include/kont_emmu_observability_quota_drain.h"
                      "csrc/ffi-audit-chain-policy-reload.ss"
                      "csrc/core/substrate_audit_chain_policy_reload.c"
                      "csrc/include/kont_emmu_audit_chain_policy_reload.h"
                      "csrc/ffi-graceful-drain-checkpoint.ss"
                      "csrc/core/substrate_graceful_drain_checkpoint.c"
                      "csrc/include/kont_emmu_graceful_drain_checkpoint.h"
                      "csrc/core/branch_steal_ops.c"
                      "csrc/include/kont_branch_steal.h"
                      "csrc/core/scheduler.c"
                      "csrc/core/idwr_router.c"
                      "csrc/core/single_flight_and_transport.c"
                      "csrc/include/kont_single_flight.h"
                      "csrc/core/merkle_kv_chain.c"
                      ;; Zero-Graph C/FFI Purification: permanently forbid C-side Graph legacy!
                      "csrc/include/kont_mtl_graph.h"
                      "csrc/include/kont_graph_capture.h"
                      "csrc/core/mtl_graph_stubs.c"
                      "csrc/core/graph_capture_cache.c"
                      "csrc/core/prim_graph_engine.c"
                      "csrc/core/prim_graph_exec.c"
                      "csrc/backends/metal/metal_graph_internal.h"
                      "csrc/backends/metal/metal_graph_exec.m"
                      "csrc/backends/metal/metal_graph_actuator.m"
                      "csrc/backends/metal/metal_graph_store.m"
                      "csrc/backends/cuda/cuda_graph_capture.cuh"
                      "csrc/ffi-mtl-graph.ss"
                      "csrc/core/offheap_session_kdf.c"
                      "csrc/core/epoch_ledger.c"
                      "csrc/core/shm_slab_ring.c"
                      "csrc/core/shm_batch_ops.c"
                      "csrc/core/shm_offheap_io.c"
                      "csrc/core/spsc_worker_ring.c"))
        (forb-pfxs  '("metal_graph_msl_" "metal_vpt_msl_"))
        (aud-files  '("csrc/include/kont_emmu_kv_tree.h"
                      "csrc/include/kont_gpu_device.h"
                      "csrc/include/kont_gpu_dispatch.h"
                      "csrc/core/gpu_device_stubs.c"
                      "csrc/backends/metal/metal_device_internal.h"
                      "csrc/backends/metal/metal_device_actuator.m"
                      "csrc/backends/metal/metal_gguf_store.m"
                      "csrc/ffi-gpu-device.ss"))
        (forb-syms  '("kont_mtl_graph_"
                      "kont_mg_op_kind"
                      "kont_graph_cache_"
                      "kont_graph_capture_"
                      "kont_mg_forward_batch_ex"
                      "kont_mg_encode_batch_op"
                      "kont_emmu_kv_tree_stage"
                      "kont_emmu_kv_tree_commit_path"
                      "kont_emmu_kv_tree_set_causal_experts"
                      "kont_emmu_kv_tree_init"
                      "kont_emmu_kv_tree_reset"
                      "\"gemma4\"" "\"qwen4\"" "\"qwen3\"" "\"llama\""))
        (metal-dir  (string-append srcdir "/csrc/backends/metal"))
        (max-files  67)
        (leaks      '()))
    (for-each
      (lambda (rel)
        (when (file-exists? (string-append srcdir "/" rel))
          (set! leaks (cons (string-append "FORBIDDEN_C_FILE: " rel) leaks))))
      forb-files)
    ;; Zero-Graph C/FFI Hard Boundary: forbid ANY `*graph*` filename anywhere under `csrc/`.
    (let scan-csrc ((dir (string-append srcdir "/csrc")) (rel "csrc"))
      (when (file-exists? dir)
        (for-each
          (lambda (name)
            (let* ((full (string-append dir "/" name))
                   (r    (string-append rel "/" name)))
              (cond
                ((eq? (file-type full) 'directory) (scan-csrc full r))
                ((%sub-contains? (string-downcase name) "graph")
                 (set! leaks (cons (string-append "FORBIDDEN_C_GRAPH_FILENAME: " r) leaks))))))
          (directory-files dir))))
    (for-each
      (lambda (rel)
        (let ((full (string-append srcdir "/" rel)))
          (when (file-exists? full)
            (call-with-input-file full
              (lambda (p)
                (let lp ()
                  (let ((ln (read-line p)))
                    (unless (eof-object? ln)
                      (for-each
                        (lambda (sym)
                          (when (%sub-contains? ln sym)
                            (set! leaks (cons (string-append rel " :: " sym) leaks))))
                        forb-syms)
                      (lp)))))))))
      aud-files)
    (when (file-exists? metal-dir)
      (let ((n-files 0))
        (for-each
          (lambda (name)
            (let ((full (string-append metal-dir "/" name)))
              (when (and (file-exists? full)
                         (not (eq? (file-type full) 'directory)))
                (set! n-files (+ n-files 1))
                (for-each
                  (lambda (pfx)
                    (when (%str-pfx? pfx name)
                      (set! leaks (cons (string-append "FORBIDDEN_METAL_PREFIX: " name) leaks))))
                  forb-pfxs)
                (call-with-input-file full
                  (lambda (p)
                    (let lp ()
                      (let ((ln (read-line p)))
                        (unless (eof-object? ln)
                          (when (%sub-contains? ln "kernel void")
                            (set! leaks (cons (string-append "HARDCODED_C_SHADER: " name) leaks)))
                          (lp)))))))))
          (directory-files metal-dir))
        (when (> n-files max-files)
          (set! leaks (cons (string-append "METAL_DIR_FILE_CAP_EXCEEDED: "
                                           (number->string n-files) " > " (number->string max-files))
                            leaks)))))
    (for-each
      (lambda (sub)
        (let ((dir (string-append srcdir "/" sub)))
          (when (file-exists? dir)
            (for-each
              (lambda (name)
                (let ((full (string-append dir "/" name)))
                  (when (and (file-exists? full)
                             (not (eq? (file-type full) 'directory)))
                    (when (let has-digit? ((i 0))
                            (and (< i (string-length name))
                                 (let ((ch (string-ref name i)))
                                   (or (and (char>=? ch #\0) (char<=? ch #\9))
                                       (has-digit? (+ i 1))))))
                      (set! leaks (cons (string-append "NUMBERED_PIPELINE_FILENAME: " sub "/" name) leaks)))
                    (unless (string=? sub "kernel/tile-pipeline/profiles")
                      (call-with-input-file full
                        (lambda (p)
                          (let lp ()
                            (let ((ln (read-line p)))
                              (unless (eof-object? ln)
                                (when (%sub-contains? ln "kernel void")
                                  (set! leaks (cons (string-append "RAW_MSL_IN_SCHEME_AST: " sub "/" name) leaks)))
                                (lp))))))))))
              (directory-files dir)))))
      '("kernel/tile-pipeline/graph-ast"
        "kernel/tile-pipeline/vpt-shaders"
        "kernel/tile-pipeline/profiles"
        "runtime/decode/platforms"))
    ;; Anti-C-Escape Rule 1: ZERO `c-ast` / `gpu-dsl` imports in CPU control-plane Scheme dirs (recursive).
    (for-each
      (lambda (sub)
        (%for-each-ss (string-append srcdir "/" sub) sub
          (lambda (full rel)
            (call-with-input-file full
              (lambda (p)
                (let lp ()
                  (let ((ln (read-line p)))
                    (unless (eof-object? ln)
                      (let ((cl (%strip-comment ln)))
                        (for-each
                          (lambda (imp)
                            (when (%sub-contains? cl imp)
                              (set! leaks (cons (string-append "CPU_CAST_ESCAPE: " rel " :: " imp) leaks))))
                          '("compiler/abi/c-ast" "compiler/abi/gpu-dsl")))
                      (lp)))))))))
      '("std" "runtime/decode" "runtime/emmu-kv" "server/idwr-mesh"))
    ;; Anti-C-Escape Rule 2: ZERO control-plane policy symbols inside GPU kernel AST modules (recursive).
    (let ((forb-ctrl '("rollback_wave" "accept_reject" "lfu_evict" "lru_evict"
                       "engram_lookup" "bpe_merge" "utf8_decode" "tree_stage"
                       "kv_compact_policy" "c4_linearize")))
      (%for-each-ss (string-append srcdir "/kernel/tile-pipeline/graph-ast") "graph-ast"
        (lambda (full rel)
          (call-with-input-file full
            (lambda (p)
              (let lp ()
                (let ((ln (read-line p)))
                  (unless (eof-object? ln)
                    (let ((cl (%strip-comment ln)))
                      (for-each
                        (lambda (tok)
                          (when (%sub-contains? cl tok)
                            (set! leaks (cons (string-append "GPU_CONTROL_PLANE_ESCAPE: " rel " :: " tok) leaks))))
                        forb-ctrl))
                    (lp)))))))))
    ;; Anti-C-Escape Rule 3: ZERO raw vendor GPU tokens in governed portable Tile IR files.
    (let ((forb-v '("device const" "simd_sum" "tg-array" "tg-barrier"
                    "simdgroup_float8x8" "simdgroup_multiply_accumulate"
                    "threadgroup_position_in_grid" "simdgroup_index_in_threadgroup"
                    "thread_index_in_simdgroup" "__shared__" "__syncthreads"
                    "__shfl_xor_sync" "blockIdx" "gl_WorkGroupID" "subgroupAdd")))
      (for-each
        (lambda (rel)
          (let ((full (string-append srcdir "/" rel)))
            (when (file-exists? full)
              (call-with-input-file full
                (lambda (p)
                  (let lp ()
                    (let ((ln (read-line p)))
                      (unless (eof-object? ln)
                        (let ((cl (%strip-comment ln)))
                          (for-each
                            (lambda (vt)
                              (when (%sub-contains? cl vt)
                                (set! leaks (cons (string-append "VENDOR_SYNTAX_IN_PORTABLE_IR: " rel " :: " vt) leaks))))
                            forb-v))
                        (lp)))))))))
        '("kernel/tile-pipeline/graph-ast/batch-mv-wide.ss"
          "kernel/tile-pipeline/graph-ast/spec-quant-formats.ss"
          "kernel/tile-pipeline/graph-ast/spec-quant-tiles.ss"
          "kernel/tile-pipeline/graph-ast/sxhalf-quant-formats.ss"
          "kernel/tile-pipeline/graph-ast/sxhalf-quant-tiles.ss"
          "kernel/tile-pipeline/graph-ast/coal-amx-tiles.ss"
          "kernel/tile-pipeline/graph-ast/compact-amx-tiles.ss"
          "kernel/tile-pipeline/graph-ast/compact-moe-amx-tiles.ss"
          "kernel/tile-pipeline/graph-ast/compact-hc-amx-tiles.ss"
          "kernel/tile-pipeline/graph-ast/cegar-surgical-tiles.ss"
          "kernel/tile-pipeline/graph-ast/exact-lmhead-pruning-tiles.ss"
          "kernel/tile-pipeline/graph-ast/ptq-tglut-tiles.ss")))
    ;; Anti-C-Escape Rule 4: Architectural Module-Boundary Non-Overlap (ADR-0185 / ADR-0186 / ADR-0187).
    ;; - Top-level `std/` plane is 100% pure Scheme + POO (ZERO `csrc/ffi*` imports).
    ;; - EMMU & Verification/Oracle planes are 100% Scheme-owned (ZERO `csrc/ffi-emmu` or `csrc/ffi-verify` overlap).
    ;; - ZERO non-production C verifier/bench/self-test/fixture-emitter FFI bindings in `csrc/ffi*.ss`.
    ;; - Concurrency & multi-core pooling are 100% True-SMP Scheme-owned (ZERO C SPSC / par-pool / spin-barrier FFI).
    (%for-each-ss (string-append srcdir "/std") "std"
      (lambda (full rel)
        (call-with-input-file full
          (lambda (p)
            (let lp ()
              (let ((ln (read-line p)))
                (unless (eof-object? ln)
                  (let ((cl (%strip-comment ln)))
                    (when (%sub-contains? cl "csrc/ffi")
                      (set! leaks (cons (string-append "STD_FFI_BOUNDARY_VIOLATION: " rel) leaks))))
                  (lp))))))))
    (for-each
      (lambda (sub)
        (%for-each-ss (string-append srcdir "/" sub) sub
          (lambda (full rel)
            (call-with-input-file full
              (lambda (p)
                (let lp ()
                  (let ((ln (read-line p)))
                    (unless (eof-object? ln)
                      (let ((cl (%strip-comment ln)))
                        (when (%sub-contains? cl "csrc/ffi-emmu")
                          (set! leaks (cons (string-append "EMMU_FFI_OVERLAP: " rel) leaks)))
                        (when (%sub-contains? cl "csrc/ffi-verify")
                          (set! leaks (cons (string-append "VERIFY_FFI_OVERLAP: " rel) leaks))))
                      (lp)))))))))
      '("std" "runtime" "server" "kernel" "csrc"))
    (%for-each-ss (string-append srcdir "/csrc") "csrc"
      (lambda (full rel)
        (call-with-input-file full
          (lambda (p)
            (let lp ()
              (let ((ln (read-line p)))
                (unless (eof-object? ln)
                  (let ((cl (%strip-comment ln)))
                    (when (or (%sub-contains? cl "(c-kont-verify-")
                              (%sub-contains? cl "(c-kont-bench-")
                              (%sub-contains? cl "(c-kont-emit-")
                              (%sub-contains? cl "-self-test"))
                      (set! leaks (cons (string-append "NON_PROD_VERIFY_FFI_LEAK: " rel) leaks)))
                    (when (or (%sub-contains? cl "(c-kont-spsc-")
                              (%sub-contains? cl "(c-kont-shm-")
                              (%sub-contains? cl "(c-kont-oh-")
                              (%sub-contains? cl "(c-kont-m5b-")
                              (%sub-contains? cl "-batch-par")
                              (%sub-contains? cl "-batch-adaptive"))
                      (set! leaks (cons (string-append "C_CONCURRENCY_SHM_TCP_FFI_OVERLAP: " rel) leaks))))
                  (lp))))))))
    (unless (null? leaks)
      (error "BUILD CONTRACT VIOLATION (Quint INV-15/16): 0 C control-plane leaks & 0 hardcoded Metal shaders enforced!"
             (reverse leaks))))
  (void))

(def (assert-no-server-umbrella-ffi-imports! (raw-spec : :list)) => :void
  (let ((mods (filter-map (lambda (e)
                            (cond ((string? e) e)
                                  ((and (pair? e) (memq (car e) '(gxc gxc:))
                                        (pair? (cdr e)) (string? (cadr e)))
                                   (cadr e))
                                  (else #f)))
                          raw-spec)))
    (when (member "csrc/ffi" mods)
      (error "BUILD CONTRACT VIOLATION (Lever E): Yuanxu Server __std-make-spec MUST NOT import umbrella :tao3k/kontinuum/csrc/ffi"))
    (let ((leaks (filter (lambda (m) (%str-pfx? "kernel/tile-pipeline/shader-bundle" m)) mods)))
      (unless (null? leaks)
        (error "BUILD CONTRACT VIOLATION (Lever E): Yuanxu Server __std-make-spec MUST NOT pull build-time shader-bundle codegen modules"
               leaks)))))
