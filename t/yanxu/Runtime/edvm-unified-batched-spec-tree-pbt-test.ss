;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-VP Adversarial PBT Suite for Unified Full-Wave Batched Speculative
;;; Epistemic Tree (`GQA Q/K/V/O` + `MoE/FFN` + `LM-Head`) and Wave-Scoped
;;; Persistent Lock-Free `HostThreadCap.` SMP Pool (`Runtime.Edvm`).

(import :std/test
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree)

(export edvm-unified-batched-spec-tree-pbt-test)

(def (%make-allow-mask (vsz : :fixnum) (allowed : :list))
  (let ((bs (vocab-bitset-create vsz)))
    (for-each (lambda (tid) (vocab-bitset-allow! bs tid)) allowed)
    bs))

(def edvm-unified-batched-spec-tree-pbt-test
  (test-suite "EDVM Unified Full-Wave Batched Speculative Tree (GQA + MoE/FFN + LM-Head + Persistent Pool)"

    (test-case "persistent wave-scoped SMP pool reuses O(1) helpers across multi-layer all-GQA MoE + LM-Head with 0-ULP parity"
      (reset-speculative-epistemic-tree-metrics!)
      (let* ((nl 3) (hdim 64) (vsz 64)
             (m (model-create-gqa-moe nl hdim 4 2 1 4 2 32 32 vsz 4 20261401))
             (arena (emmu-arena-create 96 (max 1024 (model-kv-block-bytes m))))
             (seq-ref (emmu-seq-create arena 16))
             (seq-w1  (emmu-seq-create arena 16))
             (seq-w4  (emmu-seq-create arena 16)))
        (try
          (let-values (((t0 _l0 f0) (forward-row-step! m seq-ref 0 3 #f #t 0 nl #f)))
            (let-values (((t1 _l1 f1) (forward-row-step! m seq-ref 1 t0 #f #t 0 nl #f)))
              (let-values (((t2 _l2 f2) (forward-row-step! m seq-ref 2 t1 #f #t 0 nl #f)))
                (let-values (((t3 _l3 f3) (forward-row-step! m seq-ref 3 t2 #f #t 0 nl #f)))
                  (let* ((nodes
                           (list (make-speculative-tree-node 0 -1 3  1 0 10 #f)
                                 (make-speculative-tree-node 1  0 t0 2 0 10 #f)
                                 (make-speculative-tree-node 2  0 (fxmodulo (fx+ t0 5) vsz) 3 0 10 #f)
                                 (make-speculative-tree-node 3  1 t1 4 0 10 #f)
                                 (make-speculative-tree-node 4  1 (fxmodulo (fx+ t1 11) vsz) 5 0 10 #f)
                                 (make-speculative-tree-node 5  3 t2 6 0 10 #f)))
                         (r1 (edvm-verify-speculative-epistemic-tree!
                               m seq-w1 0 nodes exact-0ulp?: #t smp-workers: 1))
                         (_  (reset-speculative-epistemic-tree-metrics!))
                         (r4 (edvm-verify-speculative-epistemic-tree!
                               m seq-w4 0 nodes exact-0ulp?: #t smp-workers: 4))
                         (met (speculative-epistemic-tree-metrics)))
                    (check (speculative-epistemic-tree-receipt-accepted-tokens r1) => (list t0 t1 t2 t3))
                    (check (speculative-epistemic-tree-receipt-accepted-tokens r4) => (list t0 t1 t2 t3))
                    (check (speculative-epistemic-tree-receipt-accepted-logits-fnv64 r1) => (list f0 f1 f2 f3))
                    (check (speculative-epistemic-tree-receipt-accepted-logits-fnv64 r4) => (list f0 f1 f2 f3))
                    (check (speculative-epistemic-tree-receipt-leaked-cow-seqs r4) => 0)
                    ;; All 3 layers used weight-shared batched GQA + 1 batched LM-Head pass!
                    (check (cdr (assq 'batched-gqa-layer-waves met)) => nl)
                    (check (cdr (assq 'batched-lmhead-waves met)) => 1)
                    ;; Persistent pool spawned ONLY (smp-w - 1) = 3 helpers ONCE for the entire wave!
                    (check (cdr (assq 'persistent-pool-helper-spawns met)) => 3)
                    (check (>= (cdr (assq 'smp-row-block-waves met)) 10) => #t)
                    ;; Full-wave Shannon DRAM gain includes Attn + FFN + LM-Head!
                    (check (< (speculative-epistemic-tree-receipt-physical-shannon-expert-bytes r4)
                              (speculative-epistemic-tree-receipt-naive-serial-expert-bytes r4)) => #t)
                    (check (> (speculative-epistemic-tree-receipt-shannon-tree-gain r4) 20.0) => #t))))))
          (finally
            (emmu-seq-release-all! seq-ref)
            (emmu-seq-release-all! seq-w1)
            (emmu-seq-release-all! seq-w4)))))

    (test-case "grammar-masked batched LM-Head + hybrid SSM/GQA MoE tree preserves exact 0-ULP parity under SMP w=4"
      (reset-speculative-epistemic-tree-metrics!)
      (let* ((nl 2) (hdim 64) (moed 32) (shd 32) (nexp 4) (vsz 64)
             (m (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 moed shd vsz 4 20261409))
             (arena (emmu-arena-create 96 (max 1024 (model-kv-block-bytes m))))
             (_ssm  (emmu-arena-attach-ssm-pool!
                      arena 32 (max 512 (* nl (max 64 (model-ssm-snapshot-bytes m))))))
             (seq-ref (emmu-seq-create arena 16))
             (seq-w4  (emmu-seq-create arena 16))
             (mask0   (%make-allow-mask vsz '(1 7 13 29 41)))
             (mask1   (%make-allow-mask vsz '(2 8 14 30 42))))
        (try
          (let-values (((t0 _l0 f0) (forward-row-step! m seq-ref 0 9 mask0 #t 0 nl #f)))
            (let-values (((t1 _l1 f1) (forward-row-step! m seq-ref 1 t0 mask1 #t 0 nl #f)))
              (let-values (((t2 _l2 f2) (forward-row-step! m seq-ref 2 t1 #f #t 0 nl #f)))
                (let* ((nodes
                         (list (make-speculative-tree-node 0 -1 9  1 0 10 mask0)
                               (make-speculative-tree-node 1  0 t0 2 0 10 mask1)
                               (make-speculative-tree-node 2  0 (fxmodulo (fx+ t0 3) vsz) 3 0 10 mask1)
                               (make-speculative-tree-node 3  1 t1 4 0 10 #f)
                               (make-speculative-tree-node 4  1 (fxmodulo (fx+ t1 4) vsz) 5 0 10 #f)))
                       (r4 (edvm-verify-speculative-epistemic-tree!
                             m seq-w4 0 nodes exact-0ulp?: #t smp-workers: 4))
                       (met (speculative-epistemic-tree-metrics)))
                  (check (speculative-epistemic-tree-receipt-accepted-tokens r4) => (list t0 t1 t2))
                  (check (speculative-epistemic-tree-receipt-accepted-logits-fnv64 r4) => (list f0 f1 f2))
                  (check (speculative-epistemic-tree-receipt-leaked-cow-seqs r4) => 0)
                  ;; Layer 0 is linear SSM (gracefully falls back), Layer 1 is GQA (batched!), plus 1 batched LM-Head!
                  (check (cdr (assq 'batched-gqa-layer-waves met)) => 1)
                  (check (cdr (assq 'batched-lmhead-waves met)) => 1)
                  (check (cdr (assq 'persistent-pool-helper-spawns met)) => 3)))))
          (finally
            (emmu-seq-release-all! seq-ref)
            (emmu-seq-release-all! seq-w4)))))))
