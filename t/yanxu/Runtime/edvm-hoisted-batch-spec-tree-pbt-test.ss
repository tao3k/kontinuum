;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-VP Adversarial PBT Suite for Weight-Shared Hoisted-Batch SMP
;;; Speculative Epistemic Tree Kernels (`Runtime.Edvm`: raw-MoE, shared-expert,
;;; dense-FFN, cache-line-aligned `64B` SMP row-block actors, `0-ULP` parity).

(import :std/test
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        (only-in :tao3k/kontinuum/std/ops/tensor-ops dot-f32 swiglu-f32!)
        (only-in :tao3k/kontinuum/std/ops/tensor-batch-ops row-block-shard-bounds)
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree)

(export edvm-hoisted-batch-spec-tree-pbt-test)

(def (%fill-f32 (n : :fixnum) (seed : :fixnum)) => :f32vector
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0))
      (when (fx< i n)
        (f32vector-set! v i (fl* 0.125 (flsin (fl+ (exact->inexact seed) (fl* 0.37 (exact->inexact i))))))
        (lp (fx+ i 1))))
    v))

(def (%scalar-ref-raw-moe-group! wg wu wd eid xbs outs m hdim moed act-fn)
  (let ((b1 (fx* eid (fx* moed hdim)))
        (b3 (fx* eid (fx* hdim moed)))
        (gb (make-f32vector moed 0.0))
        (ub (make-f32vector moed 0.0))
        (ab (make-f32vector moed 0.0)))
    (let jlp ((j 0))
      (when (fx< j m)
        (let ((xb (vector-ref xbs j)) (ob (vector-ref outs j)))
          (let rlp ((r 0))
            (when (fx< r moed)
              (let ((ro (fx+ b1 (fx* r hdim))))
                (f32vector-set! gb r (dot-f32 wg ro xb 0 hdim))
                (f32vector-set! ub r (dot-f32 wu ro xb 0 hdim)))
              (rlp (fx+ r 1))))
          (act-fn gb ub ab moed)
          (let rlp ((r 0))
            (when (fx< r hdim)
              (f32vector-set! ob r (dot-f32 wd (fx+ b3 (fx* r moed)) ab 0 moed))
              (rlp (fx+ r 1)))))
        (jlp (fx+ j 1))))))

(def (%f32-exact-equal? (a : :f32vector) (b : :f32vector)) => :boolean
  (and (fx= (f32vector-length a) (f32vector-length b))
       (let lp ((i 0))
         (or (fx>= i (f32vector-length a))
             (and (fl= (f32vector-ref a i) (f32vector-ref b i))
                  (lp (fx+ i 1)))))))

(def edvm-hoisted-batch-spec-tree-pbt-test
  (test-suite "EDVM Hoisted-Batch SMP Speculative Epistemic Tree Kernels"

    (test-case "hoisted weight passes strictly beat scalar m and SMP row-block shards are 16-f32 aligned disjoint cover"
      (for-each
        (lambda (m)
          (check (< (speculative-tree-hoisted-weight-passes m) m) => #t))
        '(2 3 4 5 6 7 8 9 11 16))
      (check (speculative-tree-hoisted-weight-passes 1) => 1)
      (check (speculative-tree-hoisted-weight-passes 8) => 1)
      (check (speculative-tree-hoisted-weight-passes 9) => 2)
      (let ((rows 128) (ns 4))
        (let lp ((k 0) (prev 0))
          (if (fx>= k ns)
            (check prev => rows)
            (let-values (((lo hi) (row-block-shard-bounds rows ns k)))
              (check lo => prev)
              (check (fx<= lo hi) => #t)
              (when (and (fx> k 0) (fx< k ns))
                (check (fxmodulo lo 16) => 0))
              (lp (fx+ k 1) hi))))))

    (test-case "0-ULP bit-exact parity of hoisted raw-MoE and shared-FFN kernels across 8/4/3/2/1 tilings and SMP workers"
      (reset-speculative-epistemic-tree-metrics!)
      (let* ((hdim 64) (moed 64) (nexp 2) (eid 1)
             (wg (%fill-f32 (fx* nexp (fx* moed hdim)) 11))
             (wu (%fill-f32 (fx* nexp (fx* moed hdim)) 23))
             (wd (%fill-f32 (fx* nexp (fx* hdim moed)) 37))
             (act (lambda (g u a d) (swiglu-f32! g 0 u 0 a 0 d))))
        (for-each
          (lambda (m)
            (let ((xbs   (make-vector m #f))
                  (gbs   (make-vector m #f)) (ubs (make-vector m #f)) (abs (make-vector m #f))
                  (o-ref (make-vector m #f)) (o-w1 (make-vector m #f)) (o-w4 (make-vector m #f)))
              (let ilp ((j 0))
                (when (fx< j m)
                  (vector-set! xbs j (%fill-f32 hdim (fx+ 100 j)))
                  (vector-set! gbs j (make-f32vector moed 0.0))
                  (vector-set! ubs j (make-f32vector moed 0.0))
                  (vector-set! abs j (make-f32vector moed 0.0))
                  (vector-set! o-ref j (make-f32vector hdim 0.0))
                  (vector-set! o-w1  j (make-f32vector hdim 0.0))
                  (vector-set! o-w4  j (make-f32vector hdim 0.0))
                  (ilp (fx+ j 1))))
              (%scalar-ref-raw-moe-group! wg wu wd eid xbs o-ref m hdim moed act)
              (speculative-tree-exec-raw-moe-group!
                wg wu wd eid xbs gbs ubs abs o-w1 m hdim moed act smp-workers: 1)
              (speculative-tree-exec-raw-moe-group!
                wg wu wd eid xbs gbs ubs abs o-w4 m hdim moed act smp-workers: 4)
              (let clp ((j 0))
                (when (fx< j m)
                  (check (%f32-exact-equal? (vector-ref o-ref j) (vector-ref o-w1 j)) => #t)
                  (check (%f32-exact-equal? (vector-ref o-ref j) (vector-ref o-w4 j)) => #t)
                  (clp (fx+ j 1))))))
          '(1 2 3 4 5 8 11))
        ;; Shared-FFN batch parity (`eid = 0` offset)
        (let* ((m 6) (ffnd 64)
               (sg (%fill-f32 (fx* ffnd hdim) 51))
               (su (%fill-f32 (fx* ffnd hdim) 61))
               (sd (%fill-f32 (fx* hdim ffnd) 71))
               (xbs (make-vector m #f))
               (o-ref (make-vector m #f)) (o-smp (make-vector m #f)))
          (let ilp ((j 0))
            (when (fx< j m)
              (vector-set! xbs j (%fill-f32 hdim (fx+ 200 j)))
              (vector-set! o-ref j (make-f32vector hdim 0.0))
              (vector-set! o-smp j (make-f32vector hdim 0.0))
              (ilp (fx+ j 1))))
          (%scalar-ref-raw-moe-group! sg su sd 0 xbs o-ref m hdim ffnd act)
          (speculative-tree-exec-shared-ffn-batch!
            sg su sd xbs o-smp m hdim ffnd act smp-workers: 4)
          (let clp ((j 0))
            (when (fx< j m)
              (check (%f32-exact-equal? (vector-ref o-ref j) (vector-ref o-smp j)) => #t)
              (clp (fx+ j 1)))))
        (let ((met (speculative-epistemic-tree-metrics)))
          (check (> (cdr (assq 'hoisted-batch-matvec-dispatches met)) 0) => #t)
          (check (> (cdr (assq 'smp-row-block-waves met)) 0) => #t))))

    (test-case "live hybrid MoE + shared-expert speculative tree matches serial 0-ULP under SMP w=4 with strict DRAM dominance"
      (reset-speculative-epistemic-tree-metrics!)
      (let* ((nl 2) (hdim 64) (moed 32) (shd 32) (nexp 4) (vsz 64)
             (m (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SG" nexp 2 moed shd vsz 4 20261301))
             (arena (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))
             (_ssm  (emmu-arena-attach-ssm-pool!
                      arena 32 (max 512 (* nl (max 64 (model-ssm-snapshot-bytes m))))))
             (seq-ref (emmu-seq-create arena 16))
             (seq-w1  (emmu-seq-create arena 16))
             (seq-w4  (emmu-seq-create arena 16)))
        (try
          ;; Compute 4-step exact serial greedy trajectory from prompt token 5.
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
                         (r1 (edvm-verify-speculative-epistemic-tree!
                               m seq-w1 0 nodes exact-0ulp?: #t smp-workers: 1))
                         (r4 (edvm-verify-speculative-epistemic-tree!
                               m seq-w4 0 nodes exact-0ulp?: #t smp-workers: 4)))
                    (check (speculative-epistemic-tree-receipt-accepted-tokens r1) => (list t0 t1 t2 t3))
                    (check (speculative-epistemic-tree-receipt-accepted-tokens r4) => (list t0 t1 t2 t3))
                    (check (speculative-epistemic-tree-receipt-accepted-logits-fnv64 r1) => (list f0 f1 f2 f3))
                    (check (speculative-epistemic-tree-receipt-accepted-logits-fnv64 r4) => (list f0 f1 f2 f3))
                    (check (speculative-epistemic-tree-receipt-leaked-cow-seqs r4) => 0)
                    (check (< (speculative-epistemic-tree-receipt-physical-shannon-expert-bytes r4)
                              (speculative-epistemic-tree-receipt-naive-serial-expert-bytes r4)) => #t)
                    (check (> (speculative-epistemic-tree-receipt-shannon-tree-gain r4) 4.0) => #t))))))
          (finally
            (emmu-seq-release-all! seq-ref)
            (emmu-seq-release-all! seq-w1)
            (emmu-seq-release-all! seq-w4)))))))
