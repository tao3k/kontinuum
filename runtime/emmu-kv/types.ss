;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme EMMU-KV Graph Tree Types & 1120-Byte GPU POD Wire Offsets
;;; (`runtime/emmu-kv/types.ss`).
;;;
;;; Formally matches Lean 4 Theorem 16 (`scheme_emmu_kv_pod_plan_layout_sound`)
;;; and C11 `kont_emmu_kv_tree_plan_t` (`csrc/include/kont_emmu_kv_tree.h`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Record Object Function. String List Bool)
        (only-in :clan/poo/number Integer))

(export
  +emmu-kv-max-nodes+
  +emmu-kv-expert-words+
  +emmu-kv-plan-bytes+
  +emmu-kv-off-ancestor+
  +emmu-kv-off-depth+
  +emmu-kv-off-acc+
  +emmu-kv-off-is-tree+
  +emmu-kv-off-n-acc+
  +emmu-kv-off-spine-pos0+
  +emmu-kv-off-n-nodes+
  +emmu-kv-off-causal-mask+
  +emmu-kv-off-causal-active+
  +emmu-kv-off-expert-budget+
  +emmu-kv-off-compress-mode+
  +emmu-kv-off-reserved+
  (struct-out emmu-kv-tree-state)
  (struct-out emmu-kv-commit-result)
  EmmuKvTreeStateType
  EmmuKvProcedureType
  EmmuKvScopeType)

(def +emmu-kv-max-nodes+       64)
(def +emmu-kv-expert-words+    8)
(def +emmu-kv-plan-bytes+      1120)

;; Exact little-endian byte offsets inside the 1120-byte GPU POD transfer descriptor:
(def +emmu-kv-off-ancestor+      0)    ;; uint64[64]  (512 B)
(def +emmu-kv-off-depth+         512)  ;; uint32[64]  (256 B)
(def +emmu-kv-off-acc+           768)  ;; uint32[64]  (256 B)
(def +emmu-kv-off-is-tree+       1024) ;; uint32      (4 B)
(def +emmu-kv-off-n-acc+         1028) ;; uint32      (4 B)
(def +emmu-kv-off-spine-pos0+    1032) ;; uint32      (4 B)
(def +emmu-kv-off-n-nodes+       1036) ;; uint32      (4 B)
(def +emmu-kv-off-causal-mask+   1040) ;; uint64[8]   (64 B)
(def +emmu-kv-off-causal-active+ 1104) ;; uint32      (4 B)
(def +emmu-kv-off-expert-budget+ 1108) ;; uint32      (4 B)
(def +emmu-kv-off-compress-mode+ 1112) ;; uint32      (4 B)
(def +emmu-kv-off-reserved+      1116) ;; uint32      (4 B)

;; Mutable per-session EMMU-KV Graph Tree state (100% Scheme-owned, zero per-wave heap alloc!).
(defstruct emmu-kv-tree-state
  (max-seq
   spine-len
   kv-compress-mode
   is-chain?
   eff-n
   eff-tokens         ;; s32vector[64]
   eff-parents        ;; s32vector[64]
   ancestor-masks     ;; u64vector[64]
   depths             ;; u32vector[64]
   acc-nodes          ;; u32vector[64]
   pred-tokens        ;; s32vector[64]
   causal-expert-mask ;; u64vector[8]
   causal-mask-active?
   expert-budget
   plan-u8            ;; u8vector[1120] pre-allocated GPU POD wire buffer
   trees-staged
   nodes-verified
   nodes-accepted
   compactions-run
   compactions-skipped)
  transparent: #t
  id: tao3k/kontinuum#emmu-kv-tree-state)

(defstruct emmu-kv-commit-result
  (n-acc
   needs-compact?
   new-spine-len)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#emmu-kv-commit-result)

(define-type (EmmuKvTreeStateType @ Type.)
  .element?: emmu-kv-tree-state?)

(define-type (EmmuKvProcedureType @ Type.)
  identity: 'emmu-kv/procedure
  .element?: procedure?)

(define-type EmmuKvScopeType
  (.cc (Record
        audit-c-scheme-boundary:   [(.cc Function. inputs: [] optional: [String] outputs: [(List String)])]
        assert-c-scheme-boundary!: [(.cc Function. inputs: [] optional: [String] outputs: [Bool])]
        make-emmu-kv-tree:         [(.cc Function. inputs: [Integer] outputs: [EmmuKvTreeStateType])]
        tier-cow-parent:                      [Integer optional: #t]
        tier-fast-elided:                     [Integer optional: #t]
        tier-fast-q4:                         [Integer optional: #t]
        tier-mid-q8:                          [Integer optional: #t]
        tier-slow-fp16:                       [Integer optional: #t]
        substrate-has-emmu-super32-attn?:     [EmmuKvProcedureType optional: #t]
        substrate-has-emmu-strat-gdn-wy?:     [EmmuKvProcedureType optional: #t]
        substrate-has-emmu-batched-super32?:  [EmmuKvProcedureType optional: #t]
        substrate-has-emmu-neon-strat-codec?: [EmmuKvProcedureType optional: #t]
        substrate-has-emmu-fused-pipeline?:   [EmmuKvProcedureType optional: #t]
        substrate-has-emmu-fp16-kv-2d?:       [EmmuKvProcedureType optional: #t]
        substrate-has-emmu-int8-i8mm-kv?:     [EmmuKvProcedureType optional: #t]
        substrate-has-emmu-mixed-kv-1024x?:   [EmmuKvProcedureType optional: #t]
        substrate-has-emmu-tier-migrate-overlap?: [EmmuKvProcedureType optional: #t]
        substrate-has-emmu-merkle-hybrid?:    [EmmuKvProcedureType optional: #t]
        substrate-has-emmu-spec-tree-i8mm-gdn?: [EmmuKvProcedureType optional: #t]
        substrate-has-emmu-metal-async-ffn?:  [EmmuKvProcedureType optional: #t]
        kv-planner:                  [Object optional: #t]
        strata-residency:            [Object optional: #t]
        fabric-session:              [Object optional: #t]
        mesh-serving-sync-governor:  [Object optional: #t]
        dram-residency:              [Object optional: #t]
        short-circuit-serving:       [Object optional: #t]
        lockfree-arena-directory:    [Object optional: #t]
        gguf-tensor-index:           [Object optional: #t]
        bitplane-pager:              [Object optional: #t]
        predictive-pager:            [Object optional: #t]
        spectral-basis:              [Object optional: #t]
        tensor-abi:                  [Object optional: #t]
        pingpong-lfu:                [Object optional: #t]
        mesh-emmu-cache:             [Object optional: #t]
        mesh-emmu-feedback:          [Object optional: #t]
        packstore-integrity-guard:   [Object optional: #t]
        emmu-scope-runtime:          [Object optional: #t]
        epistemic-mmu:               [Object optional: #t]
        subspace-head-bank:          [Object optional: #t]
        branch-lease-lane:           [Object optional: #t]
        slab-buffer-pool:            [Object optional: #t]
        epoch-ledger:                [Object optional: #t]
        super-warp:                  [Object optional: #t]
        strat-gdn:                   [Object optional: #t]
        pipeline:                    [Object optional: #t]
        half-precision-kv:           [Object optional: #t]
        int-matmul-kv:               [Object optional: #t]
        mixed-kv-tier:               [Object optional: #t]
        async-overlap:               [Object optional: #t]
        merkle-hybrid:               [Object optional: #t]
        spec-tree-verify:            [Object optional: #t]
        device-async-ffn:            [Object optional: #t]
        batched-tree-emmu:           [Object optional: #t]
        vpt-megawave:                [Object optional: #t]
        tiered-pyramid-ring:         [Object optional: #t]
        convergence-zerospill-wave:  [Object optional: #t]
        unified-end-to-end-wave:     [Object optional: #t]
        adaptive-serving-wave:       [Object optional: #t]
        graded-sparse-serving:       [Object optional: #t]
        ctx-governed-wave:           [Object optional: #t]
        escape-residency-wave:       [Object optional: #t]
        resumable-silicon-bank:      [Object optional: #t]
        streaming-silicon-fabric:    [Object optional: #t]
        durable-streaming-checkpoint:[Object optional: #t]
        graceful-drain-checkpoint:   [Object optional: #t]
        observability-quota-drain:   [Object optional: #t]
        audit-chain-policy-reload:   [Object optional: #t]
        distributed-protocol-bridge: [Object optional: #t]
        distributed-handoff-mesh:    [Object optional: #t]
        cluster-quorum-failover:     [Object optional: #t]
        federated-quorum-reconciler: [Object optional: #t]
        manifest-converged-topology: [Object optional: #t]
        federated-bloom-inventory:   [Object optional: #t]
        scheme-pure-boundary:        [Object optional: #t]
        epistemic-tlb:               [Object optional: #t]
        upward-compiler:             [Object optional: #t]
        residual-state:              [Object optional: #t]
        fault-elevator:              [Object optional: #t]
        federated-fabric:            [Object optional: #t]
        serving-lifecycle-governor:  [Object optional: #t]
        silicon-bank-governor:       [Object optional: #t]
        dag-sealing:                 [Object optional: #t]
        ascent-governance:           [Object optional: #t]
        wire-frame-codec:            [Object optional: #t]
        plas-epistemic-wavefront:    [Object optional: #t]
        endogenous-self-gate:        [Object optional: #t]
        pd-slab-stage:               [Object optional: #t]
        packstore-ab-rotation:       [Object optional: #t]
        protocol-registry:           [Object optional: #t]
        kv-scope:                    [Object optional: #t]
        graph-kv-session:            [Object optional: #t]
        lineage-session:             [Object optional: #t]
        prompt-prefix-cache:         [Object optional: #t]
        kv-slice-worker:             [Object optional: #t]
        kv-tiering:                  [Object optional: #t]
        kv-disk-store:               [Object optional: #t]
        certified-orchestrator:      [Object optional: #t])
       identity: 'emmu-kv/scope
       sealed: #t))
