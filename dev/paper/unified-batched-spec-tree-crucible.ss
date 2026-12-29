;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neural 4D Strict Pareto Crucible for Unified Full-Wave Batched
;;; Speculative Epistemic Tree (`GQA Q/K/V/O` + `MoE/FFN` + `LM-Head`) &
;;; Wave-Scoped Persistent Lock-Free SMP Pool
;;; (`dev/paper/unified-batched-spec-tree-crucible.ss`).

(import :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree)

(export run-live-unified-batched-spec-tree-crucible!)

(declare (block) (standard-bindings) (extended-bindings))

(def (run-live-unified-batched-spec-tree-crucible!)
  (reset-speculative-epistemic-tree-metrics!)
  (let* ((nl 3) (hdim 64) (vsz 64)
         (m (model-create-gqa-moe nl hdim 4 2 1 4 2 32 32 vsz 4 20261431))
         (arena (emmu-arena-create 96 (max 1024 (model-kv-block-bytes m))))
         (seq-ref (emmu-seq-create arena 16))
         (seq-smp (emmu-seq-create arena 16)))
    (try
      (let-values (((t0 _l0 f0) (forward-row-step! m seq-ref 0 5 #f #t 0 nl #f)))
        (let-values (((t1 _l1 f1) (forward-row-step! m seq-ref 1 t0 #f #t 0 nl #f)))
          (let-values (((t2 _l2 f2) (forward-row-step! m seq-ref 2 t1 #f #t 0 nl #f)))
            (let-values (((t3 _l3 f3) (forward-row-step! m seq-ref 3 t2 #f #t 0 nl #f)))
              (let* ((nodes
                       (list (make-speculative-tree-node 0 -1 5  1 0 10 #f)
                             (make-speculative-tree-node 1  0 t0 2 0 10 #f)
                             (make-speculative-tree-node 2  0 (fxmodulo (fx+ t0 7) vsz) 3 0 10 #f)
                             (make-speculative-tree-node 3  1 t1 4 0 10 #f)
                             (make-speculative-tree-node 4  1 (fxmodulo (fx+ t1 9) vsz) 5 0 10 #f)
                             (make-speculative-tree-node 5  3 t2 6 0 10 #f)))
                     (rcpt (edvm-verify-speculative-epistemic-tree!
                             m seq-smp 0 nodes exact-0ulp?: #t smp-workers: 4))
                     (met  (speculative-epistemic-tree-metrics))
                     (bgqa (cdr (assq 'batched-gqa-layer-waves met)))
                     (blmh (cdr (assq 'batched-lmhead-waves met)))
                     (spwn (cdr (assq 'persistent-pool-helper-spawns met)))
                     (obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
                     (pm   (formal-proof-kernel-pending-mask obl5 #b00100))
                     (cm   (formal-proof-kernel-close-pending-mask #b11111 #b11111 pm pm))
                     (gain (speculative-epistemic-tree-receipt-shannon-tree-gain rcpt))
                     (ok?  (and (equal? (speculative-epistemic-tree-receipt-accepted-tokens rcpt)
                                        (list t0 t1 t2 t3))
                                (equal? (speculative-epistemic-tree-receipt-accepted-logits-fnv64 rcpt)
                                        (list f0 f1 f2 f3))
                                (fx= (speculative-epistemic-tree-receipt-leaked-cow-seqs rcpt) 0)
                                (fx= bgqa nl)
                                (fx= blmh 1)
                                (fx= spwn 3)
                                (> gain 20.0)
                                (fx= pm #b00100)
                                (fx= cm #b11111))))
                (values ok? gain spwn))))))
      (finally
        (emmu-seq-release-all! seq-ref)
        (emmu-seq-release-all! seq-smp)))))
