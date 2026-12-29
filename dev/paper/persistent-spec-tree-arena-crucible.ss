;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neural 4D Strict Pareto Crucible for Session-Persistent Zero-Allocation
;;; Speculative Epistemic Tree Arena (`stree-session-arena`: `0` warm helper
;;; spawns across `T` turns, `0` warm FP32 scratch reallocations, `0-ULP` exact
;;; bit-parity, `1/5` `LeanPoo.FFI` selective recertification)
;;; (`dev/paper/persistent-spec-tree-arena-crucible.ss`).

(import :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree)

(export run-live-persistent-spec-tree-arena-crucible!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%crucible-serial-check! m rseq pos root-tok toks fnvs)
  (let ((nl (model-n-layers m)))
    (let lp ((ts toks) (fs fnvs) (p pos) (in-tok root-tok))
      (cond
        ((null? ts) #t)
        ((null? fs) #f)
        (else
         (let-values (((nt _lg fnv) (forward-row-step! m rseq p in-tok #f #t 0 nl #f)))
           (and (fx= nt (car ts)) (= fnv (car fs))
                (lp (cdr ts) (cdr fs) (fx+ p 1) nt))))))))

(def (%crucible-draft-nodes m rseq pos root-tok vsz)
  (let* ((nl (model-n-layers m))
         (probe (emmu-seq-fork rseq)))
    (try
      (let-values (((t1 _l1 _f1) (forward-row-step! m probe pos root-tok #f #t 0 nl #f)))
        (let-values (((t2 _l2 _f2) (forward-row-step! m probe (fx+ pos 1) t1 #f #t 0 nl #f)))
          (list
            (make-speculative-tree-node 0 -1 root-tok 1 0 10 #f)
            (make-speculative-tree-node 1  0 t1       2 0 10 #f)
            (make-speculative-tree-node 2  0 (fxmodulo (fx+ t1 5) vsz) 3 0 12 #f)
            (make-speculative-tree-node 3  1 t2       4 0 10 #f)
            (make-speculative-tree-node 4  1 (fxmodulo (fx+ t2 9) vsz) 5 0 14 #f))))
      (finally
        (emmu-seq-release-all! probe)))))

(def (run-live-persistent-spec-tree-arena-crucible!)
  (reset-speculative-epistemic-tree-metrics!)
  (let* ((nl 3) (hdim 64) (vsz 64)
         (m (model-create-gqa-moe nl hdim 4 2 1 4 2 32 32 vsz 4 20261441))
         (akv (emmu-arena-create 160 (max 1024 (model-kv-block-bytes m))))
         (bseq (emmu-seq-create akv 32))
         (rseq (emmu-seq-create akv 32)))
    (try
      (call-with-stree-session-arena 4
        (lambda (sarena)
          (let lp ((turn 0) (pos 0) (root-tok 5) (parity-ok? #t) (leaks 0) (last-gain 1.0))
            (if (fx>= turn 4)
              (let* ((spawns  (stree-session-arena-pool-spawns sarena))
                     (reuses  (stree-session-arena-warm-reuses sarena))
                     (realloc (stree-session-arena-realloc-count sarena))
                     (avoided (stree-session-arena-layer-allocs-avoided sarena))
                     (obl5    (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
                     (pm      (formal-proof-kernel-pending-mask obl5 #b00001))
                     (cm      (formal-proof-kernel-close-pending-mask #b11111 #b11111 pm pm))
                     (ok?     (and parity-ok?
                                   (fx= leaks 0)
                                   (fx= spawns 3)
                                   (fx= reuses 3)
                                   (fx= realloc 0)
                                   (fx> avoided 0)
                                   (> last-gain 8.0)
                                   (fx= pm #b00001)
                                   (fx= cm #b11111))))
                (values ok? last-gain reuses))
              (let* ((nodes (%crucible-draft-nodes m rseq pos root-tok vsz))
                     (rcpt  (edvm-verify-speculative-epistemic-tree!
                              m bseq pos nodes
                              exact-0ulp?: #t smp-workers: 4 session-arena: sarena))
                     (toks  (speculative-epistemic-tree-receipt-accepted-tokens rcpt))
                     (fnvs  (speculative-epistemic-tree-receipt-accepted-logits-fnv64 rcpt))
                     (p-ok? (and parity-ok?
                                 (fx>= (length toks) 2)
                                 (%crucible-serial-check! m rseq pos root-tok toks fnvs)))
                     (lk    (fx+ leaks (speculative-epistemic-tree-receipt-leaked-cow-seqs rcpt)))
                     (g     (speculative-epistemic-tree-receipt-shannon-tree-gain rcpt)))
                (lp (fx+ turn 1) (fx+ pos (length toks)) (car (reverse toks)) p-ok? lk g))))))
      (finally
        (emmu-seq-release-all! bseq)
        (emmu-seq-release-all! rseq)
        (emmu-arena-destroy! akv)))))
