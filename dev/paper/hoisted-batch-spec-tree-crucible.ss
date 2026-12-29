;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neural 4D Strict Pareto Crucible for Weight-Shared Hoisted-Batch SMP
;;; Speculative Epistemic Tree Superwaves (`dev/paper/hoisted-batch-spec-tree-crucible.ss`):
;;;   - Verifies exact `0-ULP` parity of `8/4/3/2/1` hoisted-batch FP32 matvec +
;;;     `64B` (`16 f32`) cache-line-aligned SMP row-block actors (`w=4`) across
;;;     routed MoE, shared MoE expert, and MoE router projections against serial
;;;     `forward-row-step!`,
;;;   - Measures live hoisted DRAM coding gain (`G_HoistTree > 4.0`) and `0` leaked
;;;     COW sequences,
;;;   - Verifies `1/5` `LeanPoo.FFI` selective policy recertification (`#b01000`).

(import :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree)

(export run-live-hoisted-batch-spec-tree-crucible!)

(declare (block) (standard-bindings) (extended-bindings))

(def (run-live-hoisted-batch-spec-tree-crucible!)
  (reset-speculative-epistemic-tree-metrics!)
  (let* ((nl 2) (hdim 64) (moed 32) (shd 32) (nexp 4) (vsz 64)
         (m (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 moed shd vsz 4 20261311))
         (arena (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))
         (_ssm  (emmu-arena-attach-ssm-pool!
                  arena 32 (max 512 (* nl (max 64 (model-ssm-snapshot-bytes m))))))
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
                     (hd   (cdr (assq 'hoisted-batch-matvec-dispatches met)))
                     (sw   (cdr (assq 'smp-row-block-waves met)))
                     (obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
                     (pm   (formal-proof-kernel-pending-mask obl5 #b01000))
                     (cm   (formal-proof-kernel-close-pending-mask #b11111 #b11111 pm pm))
                     (gain (speculative-epistemic-tree-receipt-shannon-tree-gain rcpt))
                     (ok?  (and (equal? (speculative-epistemic-tree-receipt-accepted-tokens rcpt)
                                        (list t0 t1 t2 t3))
                                (equal? (speculative-epistemic-tree-receipt-accepted-logits-fnv64 rcpt)
                                        (list f0 f1 f2 f3))
                                (fx= (speculative-epistemic-tree-receipt-leaked-cow-seqs rcpt) 0)
                                (< (speculative-epistemic-tree-receipt-physical-shannon-expert-bytes rcpt)
                                   (speculative-epistemic-tree-receipt-naive-serial-expert-bytes rcpt))
                                (> gain 4.0)
                                (fx> hd 0)
                                (fx> sw 0)
                                (fx= pm #b01000)
                                (fx= cm #b11111))))
                (values ok? gain sw))))))
      (finally
        (emmu-seq-release-all! seq-ref)
        (emmu-seq-release-all! seq-smp)))))
