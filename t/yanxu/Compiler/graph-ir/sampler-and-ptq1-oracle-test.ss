;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Official `:clan/poo/testing/property` PBT Suite (200 cases):
;;;   1. Bidirectional Pure-Scheme vs C11 Deterministic Sampler Oracle
;;;      (`oracle-sampler-uniform`, `oracle-sampler-choice-seed`,
;;;       `oracle-sample-logits-ex` vs `c-kont-sampler-*` &
;;;       `sample-logits-ex-f32`, 120 cases).
;;;   2. Persistent-Pool Gambit-Multicore Parallel Batch Sampler (`W=1 == W=4`) &
;;;      CUDA Algebraic-Collapse `PTQ1_0` Compute DAG Flag Lowering (80 cases).

(import
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler
        :std/test
        :clan/poo/object
        (prefix-in :clan/poo/testing/property pbt.)
        (prefix-in :clan/poo/testing/property/generator gen.)
        (only-in :clan/poo/testing/property/test require-passed)
        :tao3k/kontinuum/models/oracles/core-oracles
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/init)
(export sampler-and-ptq1-oracle-test)

(def sampler-and-ptq1-oracle-test
  (test-suite "Compiler.graph-ir.sampler-and-ptq1-oracle"
    (test-case "PBT: pure-Scheme deterministic sampler oracle matches native C11 sampler.c bit-for-bit (120 cases)"
      (let* ((gen-fanout
              (gen.generator-sequence
                (list (gen.generator-integer-range 8 48)       ;; V vocab_size
                      (gen.generator-integer-range 0 2)        ;; temp mode (0=greedy, 1=0.7, 2=1.25)
                      (gen.generator-integer-range 0 3)        ;; filter mode (none / top_k / top_p / min_p)
                      (gen.generator-integer-range 0 2)        ;; mask mode (0=none, 1=half, 2=unsat)
                      (gen.generator-integer-range 0 1)        ;; inject NaN logit?
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-fanout
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 6)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-fanout
                (lambda (tup)
                  (let* ((V     (list-ref tup 0))
                         (tmode (list-ref tup 1))
                         (fmode (list-ref tup 2))
                         (mmode (list-ref tup 3))
                         (nan?  (= (list-ref tup 4) 1))
                         (sd    (list-ref tup 5))
                         (temp  (case tmode ((0) 0.0) ((1) 0.7) (else 1.25)))
                         (top-k (if (= fmode 1) 4 0))
                         (top-p (if (= fmode 2) 0.75 1.0))
                         (min-p (if (= fmode 3) 0.12 0.0))
                         (rep-p (if (= (modulo sd 2) 0) 1.15 1.0))
                         (pres-p (if (= (modulo sd 3) 0) 0.25 0.0))
                         (freq-p (if (= (modulo sd 5) 0) 0.15 0.0))
                         (step  (modulo sd 17))
                         (top-n 5)
                         ;; Check exact 64-bit SplitMix64 uniform & choice-seed parity first.
                         (u-ok? (= (oracle-sampler-uniform sd step)
                                   (sampler-uniform sd step)))
                         (cs-ok? (and (= (oracle-sampler-choice-seed sd 0)
                                         (sampler-choice-seed sd 0))
                                      (= (oracle-sampler-choice-seed sd (+ 1 (modulo sd 7)))
                                         (sampler-choice-seed sd (+ 1 (modulo sd 7))))))
                         (logits (make-f32vector V 0.0))
                         (mask-u8 (if (= mmode 0) #f (make-u8vector V 0)))
                         (bs (if (= mmode 0) #f (emmu-bitset-create V)))
                         (h0 (modulo sd V))
                         (h1 (modulo (+ sd 3) V))
                         (hist-list (list h0 h1 h0))
                         (hist-s32 (let ((v (make-s32vector 3 0)))
                                     (s32vector-set! v 0 h0)
                                     (s32vector-set! v 1 h1)
                                     (s32vector-set! v 2 h0)
                                     v))
                         (b0 (modulo (+ sd 2) V))
                         (b1 (modulo (+ sd 5) V))
                         (bias-alist (list (cons b0 0.75) (cons b1 -0.5) (cons b0 1.25)))
                         (bids (let ((v (make-s32vector 3 0)))
                                 (s32vector-set! v 0 b0)
                                 (s32vector-set! v 1 b1)
                                 (s32vector-set! v 2 b0)
                                 v))
                         (bvals (let ((v (make-f64vector 3 0.0)))
                                  (f64vector-set! v 0 0.75)
                                  (f64vector-set! v 1 -0.5)
                                  (f64vector-set! v 2 1.25)
                                  v))
                         (fp64 (let ((v (make-f64vector 6 0.0)))
                                 (f64vector-set! v 0 temp)
                                 (f64vector-set! v 1 top-p)
                                 (f64vector-set! v 2 min-p)
                                 (f64vector-set! v 3 rep-p)
                                 (f64vector-set! v 4 pres-p)
                                 (f64vector-set! v 5 freq-p)
                                 v))
                         (meta (make-f64vector 2 0.0))
                         (c-tids (make-s32vector 20 0))
                         (c-tlps (make-f64vector 20 0.0)))
                    ;; Populate dyadic FP32 logits (with intentional ties & optional stray NaN).
                    (let lp ((i 0))
                      (when (< i V)
                        (let ((lv (* 0.25 (exact->inexact (- (modulo (+ sd (* i 7)) 17) 8)))))
                          (f32vector-set! logits i lv))
                        (lp (+ i 1))))
                    (when nan?
                      (f32vector-set! logits (modulo (+ sd 1) V) +nan.0))
                    (when bs
                      (emmu-bitset-clear-all! bs)
                      (when (= mmode 1)
                        (let lp ((i 0))
                          (when (< i V)
                            (when (= (modulo (+ i sd) 2) 0)
                              (u8vector-set! mask-u8 i 1)
                              (emmu-bitset-allow! bs i))
                            (lp (+ i 1))))))
                    (let* ((c-tok (sample-logits-ex-f32
                                    logits V bs hist-s32 3 fp64 top-k sd step top-n
                                    bids bvals 3 meta c-tids c-tlps))
                           (c-clp (f64vector-ref meta 0))
                           (c-tc  (inexact->exact (floor (f64vector-ref meta 1))))
                           (s-res (oracle-sample-logits-ex
                                    logits mask-u8 hist-list bias-alist
                                    temp top-p min-p top-k rep-p pres-p freq-p
                                    sd step top-n #t))
                           (s-tok (vector-ref s-res 0))
                           (s-clp (vector-ref s-res 1))
                           (s-tids (vector-ref s-res 2))
                           (s-tlps (vector-ref s-res 3))
                           (tok-ok? (= c-tok s-tok))
                           (lp-ok? (and (finite? c-clp)
                                        (< (abs (- c-clp s-clp)) 1e-9)))
                           (top-ok?
                            (and (= c-tc (vector-length s-tids))
                                 (let cmp ((k 0))
                                   (if (= k c-tc)
                                     #t
                                     (and (= (s32vector-ref c-tids k) (vector-ref s-tids k))
                                          (< (abs (- (f64vector-ref c-tlps k)
                                                     (vector-ref s-tlps k))) 1e-9)
                                          (cmp (+ k 1))))))))
                      (when bs (emmu-bitset-destroy! bs))
                      (and u-ok? cs-ok? tok-ok? lp-ok? top-ok?))))
                spec-fanout
                name: 'scheme-vs-c11-sampler-oracle-parity
                cases: 120 seed: 20260501)))
        (require-passed rep)))

    (test-case "PBT: persistent-pool fan-out parallel batch sampler (W=1 == W=4) & CUDA PTQ1_0 DAG lowering (80 cases)"
      (let* ((mod (.get Compiler graph-ir))
             (compile-dag (.get mod compile-scheme-dag))
             (repair-dag  (.get mod repair-scheme-dag))
             (val-dag     (.get mod validate-lowered-dag))
             (eq-dag?     (.get mod lowered-dag-equivalent?))
             (gen-b
              (gen.generator-sequence
                (list (gen.generator-integer-range 4 12)       ;; R batch requests
                      (gen.generator-elements '(decode mixed prefill))
                      (gen.generator-elements '(#t #f))        ;; cuda-ptq1-alg-collapse?
                      (gen.generator-elements '(#t #f))        ;; audit-0ulp?
                      (gen.generator-integer-range 1 99999)))) ;; seed
             (spec-b
              (pbt.make-specification
                (lambda (v) (and (list? v) (= (length v) 5)))
                (lambda (v) (car v))))
             (rep
              (pbt.check-property gen-b
                (lambda (tup)
                  (let* ((R     (list-ref tup 0))
                         (reg   (list-ref tup 1))
                         (ptq1? (list-ref tup 2))
                         (aud?  (list-ref tup 3))
                         (sd    (list-ref tup 4))
                         (V     64)
                         (jobs  (make-vector R #f))
                         (empty-ids (make-s32vector 0 0))
                         (empty-vals (make-f64vector 0 0.0)))
                    (let ilp ((i 0))
                      (when (< i R)
                        (let ((lv (make-f32vector V 0.0)))
                          (let vlp ((j 0))
                            (when (< j V)
                              (f32vector-set! lv j (* 0.2 (exact->inexact (- (modulo (+ sd (* i 13) (* j 5)) 21) 10))))
                              (vlp (+ j 1))))
                          (vector-set! jobs i
                            (vector lv #f (list (modulo (+ sd i) V)) #t
                                    0.85 0.9 0.05 16 1.1 0.1 0.1
                                    (+ sd (* i 97)) (+ i 1) 4
                                    empty-ids empty-vals 0)))
                        (ilp (+ i 1))))
                    (let ((t1 (make-s32vector R -1)) (c1 (make-f64vector R 0.0))
                          (n1 (make-s32vector R 0))  (i1 (make-s32vector (* R 20) 0))
                          (l1 (make-f64vector (* R 20) 0.0))
                          (t4 (make-s32vector R -1)) (c4 (make-f64vector R 0.0))
                          (n4 (make-s32vector R 0))  (i4 (make-s32vector (* R 20) 0))
                          (l4 (make-f64vector (* R 20) 0.0)))
                      (fanout-sample-logits-f32! V jobs t1 c1 n1 i1 l1 4 1)
                      (fanout-sample-logits-f32! V jobs t4 c4 n4 i4 l4 4 4)
                      (let* ((fanout-ok?
                              (and (equal? t1 t4)
                                   (equal? c1 c4)
                                   (equal? n1 n4)
                                   (equal? i1 i4)
                                   (equal? l1 l4)))
                             ;; CUDA PTQ1_0 algebraic-collapse DAG lowering & repair parity
                             (ov (list (cons 'cuda-ptq1-alg-collapse? ptq1?)))
                             (d0 (compile-dag 'cuda-sm90 aud? 16 1 'mixed 'gqa-dense 4 #f '()))
                             (d1 (repair-dag d0 reg 16 aud? 4 #f ov))
                             (d2 (compile-dag 'cuda-sm90 aud? 16 9 reg 'gqa-dense 4 #f ov))
                             (dag-ok?
                              (and (eq? (val-dag d1 aud?) 'ok)
                                   (eq-dag? d1 d2))))
                        (and fanout-ok? dag-ok?)))))
                spec-b
                name: 'fanout-batch-sampler-and-cuda-ptq1-dag-laws
                cases: 80 seed: 20260502)))
        (shutdown-default-actor-pool!)
        (require-passed rep)))))
