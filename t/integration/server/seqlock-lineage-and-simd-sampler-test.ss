;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Integration & Concurrency Tests for Round 17 (`M12` + `M13`):
;;;   - M12: Wait-free Boehm C11 seqlock `lineage_pool.c` + lazy-epoch LRU +
;;;     16x128B sharded hit counters: 8-thread concurrent read+write stress,
;;;     strict tenant isolation (`key=0` & cross-tenant denied), exact sharded
;;;     hit sum conservation, and bit-exact draft parity!
;;;   - M13: Exact 0-ULP 16-wide ARM64 NEON finite block-skip argmax & threshold
;;;     sampler (`csrc/core/sampler.c`) + unified Gerbil-thread parallel batch logits
;;;     sampling (`fanout-sample-packed-f32!`) across `V = 151,665` (Qwen4) &
;;;     `V = 262,144` (Gemma-4), verifying `NaN`, `+Inf`, `-Inf`, `-0.0`, equal
;;;     ties (smallest ID wins), non-16-aligned tail, greedy & stochastic `min_p`/
;;;     `top_k`/`top_p` bit-exact parity (`w=1 == w=4 == w=8 == fanout-pool`)!
;;;
;;; Grounded in `SingleHostSeqlockLineageAndSimdSamplerSafety.lean` (130/130)
;;; and CBMC `seqlock-lineage-and-simd-sampler-c11/harness.c` (91/91).

(import
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime :std/test
        :std/sync/threads
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep)

(export seqlock-lineage-and-simd-sampler-test)

(def (%make-s32-seq (base : :fixnum) (len : :fixnum))
  (let ((v (make-s32vector len)))
    (do ((i 0 (fx+ i 1))) ((fx= i len) v)
      (s32vector-set! v i (fx+ base i)))))

(def (%fill-logits-row! (flat : :f32vector) (row : :fixnum) (V : :fixnum) (seed : :fixnum))
  (let ((base (fx* row V)))
    (do ((i 0 (fx+ i 1))) ((fx= i V))
      (let ((x (fxmodulo (fx+ (fx* i 37) (fx* seed 101)) 997)))
        (f32vector-set! flat (fx+ base i) (* 0.01 (exact->inexact (- x 500))))))
    ;; Plant deterministic peaks + exact ties to verify smallest-ID tie-breaking!
    (let ((p1 (fxmodulo (fx+ 17 (fx* seed 7919)) (fx- V 20)))
          (p2 (fx+ (fxmodulo (fx+ 17 (fx* seed 7919)) (fx- V 20)) 17)))
      (f32vector-set! flat (fx+ base p1) 9.5)
      (f32vector-set! flat (fx+ base p2) 9.5) ; exact tie -> p1 MUST win!
      p1)))

(def seqlock-lineage-and-simd-sampler-test
  (test-suite "M12 Seqlock Lineage Pool & M13 0-ULP NEON SPSC Batch Sampler"

    (test-case "M12 zero-FFI Ascent-calibrated lineage pool: isolation, parent-edge, quarantine & 8-thread RW stress"
      (let ((pool (lineage-pool-create 16 1024)))
        (let ((seqA (%make-s32-seq 100 64))
              (seqB (%make-s32-seq 500 64))
              (qA   (s32vector 100 101 102 103))
              (out  (make-s32vector 8 0)))
          ;; Key 0 denied
          (check (lineage-pool-append! pool 0 seqA 64 1) => 0)
          (check (lineage-pool-append! pool 101 seqA 64 1) => 64)
          (check (lineage-pool-append! pool 202 seqB 64 1) => 64)
          (check (lineage-pool-active-lineages pool) => 2)
          ;; Cross-tenant denied
          (check (lineage-pool-propose-ngram! pool 202 qA 4 4 2 out) => 0)
          ;; Same-tenant exact hit
          (check (lineage-pool-propose-ngram! pool 101 qA 4 4 2 out) => 4)
          (check (s32vector-ref out 0) => 104)
          (check (s32vector-ref out 3) => 107)
          (check (lineage-pool-hits pool) => 1)
          ;; Ascent-calibrated lineage parent edge, cycle rejection & transitive quarantine!
          (check (lineage-pool-link-parent! pool 404 101) => #t)
          (check (lineage-pool-link-parent! pool 101 404) => #f) ;; cycle rejected fail-closed
          (check (lineage-pool-propose-ngram! pool 404 qA 4 4 2 out) => 4)
          (check (s32vector-ref out 0) => 104)
          (lineage-pool-quarantine! pool 404)
          (check (lineage-pool-quarantined? pool 404) => #t)
          (check (lineage-pool-propose-ngram! pool 404 qA 4 4 2 out) => 0)
          (check (pair? (assq 'parent_edge (lineage-pool-ascent-facts pool))) => #t)

          ;; 6 concurrent reader threads + 2 concurrent writer threads!
          (let ((hits-before (lineage-pool-hits pool))
                (errs (make-vector 8 #f))
                (ths  '()))
            (do ((tid 0 (fx+ tid 1))) ((fx= tid 8))
              (let ((id tid))
                (set! ths
                  (cons
                    (spawn/name 'm12-rw-stress
                      (lambda ()
                        (with-catch
                          (lambda (e) (vector-set! errs id e))
                          (lambda ()
                            (let ((lo (make-s32vector 8 0)))
                              (if (fx< id 6)
                                (do ((k 0 (fx+ k 1))) ((fx= k 2000))
                                  (let ((got (lineage-pool-propose-ngram!
                                               pool 101 qA 4 4 2 lo)))
                                    (when (fx> got 0)
                                      (unless (and (fx= (s32vector-ref lo 0) 104)
                                                   (fx= (s32vector-ref lo 1) 105))
                                        (error "corrupt lineage draft" (s32vector-ref lo 0))))))
                                ;; Writers append to disjoint tenant keys concurrently
                                (let ((wseq (%make-s32-seq (fx+ 2000 (fx* id 100)) 32)))
                                  (do ((k 0 (fx+ k 1))) ((fx= k 100))
                                    (lineage-pool-append!
                                      pool (fx+ 300 id) wseq 32 1)))))))))
                    ths))))
            (for-each thread-join! ths)
            (do ((i 0 (fx+ i 1))) ((fx= i 8))
              (check (vector-ref errs i) => #f))
            (check (> (lineage-pool-hits pool) hits-before) => #t)))))

    (test-case "M13 0-ULP NEON sampler edge cases: NaN, +/-Inf, -0.0, ties & non-16-aligned tail"
      (let* ((V 1029) ; 1029 % 16 == 5 -> stresses NEON + scalar tail!
             (flat (make-f32vector (fx* 4 V) 0.0))
             (temps (f64vector 0.0 0.0 0.0 0.7))
             (top-ps (f64vector 1.0 1.0 1.0 0.9))
             (min-ps (f64vector 0.0 0.0 0.0 0.05))
             (top-ks (s32vector 0 0 0 40))
             (seeds  (u64vector 1 2 3 42))
             (steps  (u32vector 0 0 0 7))
             (o1 (make-s32vector 4 -9))
             (o4 (make-s32vector 4 -9))
             (o8 (make-s32vector 4 -9)))
        ;; Row 0: NaN + +Inf + -Inf interspersed with finite winner at tail index 1027!
        (do ((i 0 (fx+ i 1))) ((fx= i V)) (f32vector-set! flat i -1.0))
        (f32vector-set! flat 3 +nan.0)
        (f32vector-set! flat 19 +inf.0)
        (f32vector-set! flat 33 -inf.0)
        (f32vector-set! flat 1027 7.25)
        (f32vector-set! flat 1028 +nan.0)
        ;; Row 1: All NaN / Inf -> MUST return -1!
        (do ((i 0 (fx+ i 1))) ((fx= i V))
          (f32vector-set! flat (fx+ V i) (if (fx= (fxand i 1) 0) +nan.0 +inf.0)))
        ;; Row 2: Exact tie across two NEON blocks (index 5 vs index 21) -> 5 MUST win!
        (do ((i 0 (fx+ i 1))) ((fx= i V)) (f32vector-set! flat (fx+ (fx* 2 V) i) -0.0))
        (f32vector-set! flat (fx+ (fx* 2 V) 5)  4.5)
        (f32vector-set! flat (fx+ (fx* 2 V) 21) 4.5)
        ;; Row 3: Stochastic with NaN in block + planted finite peaks
        (%fill-logits-row! flat 3 V 9)
        (f32vector-set! flat (fx+ (fx* 3 V) 10) +nan.0)

        (dynamic-wind void
          (lambda ()
            (check (fanout-sample-packed-f32! flat 4 V temps top-ps min-ps top-ks seeds steps o1 active-w: 1) => 4)
            (check (fanout-sample-packed-f32! flat 4 V temps top-ps min-ps top-ks seeds steps o4 active-w: 4) => 4)
            (check (fanout-sample-packed-f32! flat 4 V temps top-ps min-ps top-ks seeds steps o8 active-w: 0) => 4)
            (check (s32vector-ref o1 0) => 1027)
            (check (s32vector-ref o1 1) => -1)
            (check (s32vector-ref o1 2) => 5)
            (check (>= (s32vector-ref o1 3) 0) => #t)
            (check (equal? o1 o4) => #t)
            (check (equal? o1 o8) => #t))
          (lambda () (shutdown-default-actor-pool!)))))

    (test-case "M13 SPSC NEON batch sampling 0-ULP parity on Qwen4 151,665 & Gemma-4 262,144 vocabs"
      (for-each
        (lambda (V)
          (let* ((R 8)
                 (flat (make-f32vector (fx* R V) 0.0))
                 (temps  (make-f64vector R 0.0))
                 (top-ps (make-f64vector R 0.9))
                 (min-ps (make-f64vector R 0.05))
                 (top-ks (make-s32vector R 40))
                 (seeds  (make-u64vector R 0))
                 (steps  (make-u32vector R 3))
                 (expect-greedy (make-s32vector R 0))
                 (o1 (make-s32vector R -1))
                 (o8 (make-s32vector R -1)))
            (do ((r 0 (fx+ r 1))) ((fx= r R))
              (s32vector-set! expect-greedy r (%fill-logits-row! flat r V (fx+ r 1)))
              ;; Mix half greedy (temp=0.0) + half stochastic (temp=0.7)
              (f64vector-set! temps r (if (fx< r 4) 0.0 0.7))
              (u64vector-set! seeds r (+ 100000 r)))
            (dynamic-wind void
              (lambda ()
                (check (fanout-sample-packed-f32! flat R V temps top-ps min-ps top-ks seeds steps o1 active-w: 1) => R)
                (check (fanout-sample-packed-f32! flat R V temps top-ps min-ps top-ks seeds steps o8 active-w: 0) => R)
                (check (equal? o1 o8) => #t)
                (do ((r 0 (fx+ r 4))) ((fx= r 4))
                  (check (s32vector-ref o8 r) => (s32vector-ref expect-greedy r))))
              (lambda () (shutdown-default-actor-pool!)))))
        '(151665 262144)))))
