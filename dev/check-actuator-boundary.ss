;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Standalone Build-Time Scheme/C Actuator & Zero-Legacy Metal Boundary Gate
;;; (`dev/check-actuator-boundary.ss`, invoked by `dev/build-smp-serve.ss`).
;;;
;;; Enforces (aligned with `runtime/emmu-kv/actuator-boundary.json`, Lean Thms 16–17,
;;; Quint INV-15..16):
;;;   - 0 forbidden C control-plane / legacy shader files (`emmu_kv_tree.c`, `metal_*_msl_*.h`, dead VPT headers)
;;;   - 0 Graph-Tree / speculative control-plane / per-model symbols in `metal_graph_*`
;;;   - 0 hardcoded `kernel void` shaders ANYWHERE in `csrc/backends/metal/`
;;;   - Strictly `<= 68` files in `csrc/backends/metal/`

(export assert-pure-scheme-control-plane-boundary!)

(def (%sub-contains? (hay : :string) (needle : :string)) => :boolean
  (let ((hlen (string-length hay)) (nlen (string-length needle)))
    (if (or (= nlen 0) (> nlen hlen))
      #f
      (let lp ((i 0))
        (cond ((> (+ i nlen) hlen) #f)
              ((string=? (substring hay i (+ i nlen)) needle) #t)
              (else (lp (+ i 1))))))))

(def (%str-pfx? (pfx : :string) (s : :string)) => :boolean
  (let ((pl (string-length pfx)))
    (and (>= (string-length s) pl)
         (string=? (substring s 0 pl) pfx))))

(def (assert-pure-scheme-control-plane-boundary! (srcdir : :string)) => :void
  (let ((forb-files '("csrc/core/emmu_kv_tree.c"
                      "csrc/backends/metal/metal_graph_tree.m"
                      "csrc/backends/metal/metal_graph_batch.m"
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
                      "csrc/core/substrate_durable_streaming_checkpoint.c"))
        (forb-pfxs  '("metal_graph_msl_" "metal_vpt_msl_"))
        (aud-files  '("csrc/include/kont_emmu_kv_tree.h"
                      "csrc/include/kont_mtl_graph.h"
                      "csrc/core/mtl_graph_stubs.c"
                      "csrc/backends/metal/metal_graph_internal.h"
                      "csrc/backends/metal/metal_graph_exec.m"
                      "csrc/backends/metal/metal_graph_op_encode.m"
                      "csrc/backends/metal/metal_graph_actuator.m"))
        (forb-syms  '("kont_mtl_graph_verify_batch"
                      "kont_mtl_graph_verify_tree"
                      "kont_mtl_graph_verify_tree_emmu_kv"
                      "kont_mtl_graph_forward_batch"
                      "kont_mtl_graph_forward_plan"
                      "kont_mg_forward_batch_ex"
                      "kont_mtl_graph_self_draft"
                      "kont_mtl_graph_set_emmu_kv_causal_experts"
                      "kont_emmu_kv_tree_stage"
                      "kont_emmu_kv_tree_commit_path"
                      "kont_emmu_kv_tree_set_causal_experts"
                      "kont_emmu_kv_tree_init"
                      "kont_emmu_kv_tree_reset"
                      "\"gemma4\"" "\"qwen4\"" "\"qwen3\"" "\"llama\""))
        (metal-dir  (string-append srcdir "/csrc/backends/metal"))
        (max-files  68)
        (leaks      '()))
    (for-each
      (lambda (rel)
        (when (file-exists? (string-append srcdir "/" rel))
          (set! leaks (cons (string-append "FORBIDDEN_C_FILE: " rel) leaks))))
      forb-files)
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
        "kernel/tile-pipeline/profiles"))
    (unless (null? leaks)
      (error "BUILD CONTRACT VIOLATION (Quint INV-15/16): 0 C control-plane leaks & 0 hardcoded Metal shaders enforced!"
             (reverse leaks))))
  (void))
