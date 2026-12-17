;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Tier-4 Crucible Facade for Ordered-Spine Zero-ULP Inference Laws:
;;;   - Dim I-B (Idempotent Canonical Quotient Verification) owned by
;;;     `:tao3k/kontinuum/std/algorithms/entropy-tree-governor`
;;;   - Dim I-A / II / III / IV (Directed-Affine Annihilation, Ordered-Spine
;;;     `0-ULP` E-Graph, CPS Persistent Megakernel VM, Phase-Split Masked MIMO
;;;     `8x8` Dark-Slot Scheduler, Byzantine Trace-JIT Gate) owned by
;;;     `:tao3k/kontinuum/kernel/tile-schedule/ordered-egraph-cps-mimo`
;;;
;;; Zero duplicated implementation, strictly respecting the 4-layer acyclic
;;; Kernel DAG (`tile-lang -> tile-pipeline -> tile-schedule -> tile-crucible`).

(import (only-in :clan/poo/object .def .@ force-object object?)
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/kernel/tile-schedule/ordered-egraph-cps-mimo)

(declare (block) (standard-bindings) (extended-bindings))

(export
  QuotientSyscallModeSymbol
  MimoOperatorPhaseSymbol
  EGraphRewriteRuleSymbol
  KernelHardwareEnvelope.
  EGraphCpsMimoCrucible.
  crucible-operation-known?
  crucible-operation-ref
  crucible-quotient-mode-known?
  crucible-mimo-phase-known?
  crucible-rewrite-rule-known?
  crucible-rewrite-rule-zero-ulp-safe?
  egraph-cps-mimo-crucible-sealed?
  f32-round
  witness-ieee-f32-non-associativity
  compute-directed-affine-vs-isotropic-upper
  evaluate-super-affine-ieee-annihilation
  execute-super-affine-attention-step
  fnv1a-token-chain-digest
  verify-idempotent-quotient-wave
  make-ordered-tile-egraph
  egraph-find!
  egraph-add-expr!
  egraph-merge!
  egraph-propose-rewrite!
  egraph-saturate-ordered-zero-ulp!
  egraph-extract-best
  compile-egraph-to-cps-megakernel
  verify-agx-ticketed-ring-handoff
  schedule-phase-split-mimo-wave
  admit-epistemic-trace-cartridge)

(.def (EGraphCpsMimoCrucible. self [])
  limits:             KernelHardwareEnvelope.
  annihilation-eval:  evaluate-super-affine-ieee-annihilation
  quotient-verify:    verify-idempotent-quotient-wave
  make-egraph:        make-ordered-tile-egraph
  saturate-egraph!:   egraph-saturate-ordered-zero-ulp!
  compile-megakernel: compile-egraph-to-cps-megakernel
  schedule-mimo:      schedule-phase-split-mimo-wave
  admit-cartridge:    admit-epistemic-trace-cartridge)

;; Eagerly materialize concrete POO prototypes for lock-free multicore reads.
(force-object KernelHardwareEnvelope.)
(force-object EGraphCpsMimoCrucible.)

(def +crucible-absent+ (gensym 'crucible-absent))

;; Load-time immutable O(1) direct dispatch LUTs (zero dynamic POO lookup overhead).
(def +crucible-operation-lut+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'limits             (.@ EGraphCpsMimoCrucible. limits))
    (hash-put! ht 'annihilation-eval  (.@ EGraphCpsMimoCrucible. annihilation-eval))
    (hash-put! ht 'quotient-verify    (.@ EGraphCpsMimoCrucible. quotient-verify))
    (hash-put! ht 'make-egraph        (.@ EGraphCpsMimoCrucible. make-egraph))
    (hash-put! ht 'saturate-egraph!   (.@ EGraphCpsMimoCrucible. saturate-egraph!))
    (hash-put! ht 'compile-megakernel (.@ EGraphCpsMimoCrucible. compile-megakernel))
    (hash-put! ht 'schedule-mimo      (.@ EGraphCpsMimoCrucible. schedule-mimo))
    (hash-put! ht 'admit-cartridge    (.@ EGraphCpsMimoCrucible. admit-cartridge))
    ht))

(def +crucible-quotient-mode-set+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'strict-bit-zero-ulp #t)
    (hash-put! ht 'canonical-quotient-zero-ulp #t)
    ht))

(def +crucible-mimo-phase-set+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'dense-projection #t)
    (hash-put! ht 'attention-or-gdn #t)
    (hash-put! ht 'routed-moe #t)
    ht))

(def +crucible-rewrite-rule-safety-lut+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'soa-coalesced-load #t)
    (hash-put! ht 'fuse-rmsnorm-into-ordered-mma #t)
    (hash-put! ht 'fp-reassociate-reduction #f)
    (hash-put! ht 'unguarded-fma-contraction #f)
    ht))

(def (crucible-operation-known? op-sym) => :boolean
  (and (symbol? op-sym)
       (not (eq? (hash-ref +crucible-operation-lut+ op-sym +crucible-absent+)
                 +crucible-absent+))))

(def (crucible-operation-ref op-sym)
  (let ((v (and (symbol? op-sym)
                (hash-ref +crucible-operation-lut+ op-sym +crucible-absent+))))
    (if (or (not (symbol? op-sym)) (eq? v +crucible-absent+))
      (error "unknown egraph-cps-mimo-crucible operation" op-sym)
      v)))

(def (crucible-quotient-mode-known? mode-sym) => :boolean
  (and (symbol? mode-sym) (hash-ref +crucible-quotient-mode-set+ mode-sym #f) #t))

(def (crucible-mimo-phase-known? phase-sym) => :boolean
  (and (symbol? phase-sym) (hash-ref +crucible-mimo-phase-set+ phase-sym #f) #t))

(def (crucible-rewrite-rule-known? rule-sym) => :boolean
  (and (symbol? rule-sym)
       (not (eq? (hash-ref +crucible-rewrite-rule-safety-lut+ rule-sym +crucible-absent+)
                 +crucible-absent+))))

(def (crucible-rewrite-rule-zero-ulp-safe? rule-sym) => :boolean
  (and (symbol? rule-sym)
       (eq? (hash-ref +crucible-rewrite-rule-safety-lut+ rule-sym #f) #t)))

(def (egraph-cps-mimo-crucible-sealed?) => :boolean
  (and (object? KernelHardwareEnvelope.)
       (object? EGraphCpsMimoCrucible.)
       (fx= (hash-length +crucible-operation-lut+) 8)
       (eq? (crucible-operation-ref 'limits) KernelHardwareEnvelope.)
       (procedure? (crucible-operation-ref 'annihilation-eval))
       (procedure? (crucible-operation-ref 'admit-cartridge))))
