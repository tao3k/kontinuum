;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Apple M2 Pro Round 17 Benchmark (`M12` + `M13`):
;;;   1. M12 Wait-Free Boehm C11 Seqlock Lineage Pool (`csrc/core/lineage_pool.c`):
;;;      multi-core probe scaling `t = 1, 2, 4, 6, 8` P-cores (zero rwlock, zero
;;;      steady-state LRU write, 16x128B sharded hit stripes, 0 GC!).
;;;   2. M13 Exact 0-ULP 16-Wide ARM64 NEON + Wait-Free M7 SPSC Parallel Batch
;;;      Logits Sampling (`V = 151,665` Qwen4 & `V = 262,144` Gemma-4, `R = 16`):
;;;      greedy & stochastic (`temp=0.7, top_p=0.9, min_p=0.05, top_k=40`),
;;;      serial `w=1` vs mutex `smp-pool` (`w=4`) vs `M13` SPSC (`w=4` & `w=8`),
;;;      verifying `exact=#t` & `gc=0`!

(import :std/sync/threads
        :std/time/time
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/server/smp-plane/smp-pool
        :tao3k/kontinuum/server/smp-plane/smp-prep)

(export main)

(def (%now-ns) (inexact->exact (floor (* (time->seconds (current-time)) 1e9))))
(def (%gc-count) (inexact->exact (f64vector-ref (##process-statistics) 6)))
(def (%fmt2 x) (/ (round (* (exact->inexact x) 100.0)) 100.0))

(def (%make-s32-seq (base : :fixnum) (len : :fixnum))
  (let ((v (make-s32vector len)))
    (do ((i 0 (fx+ i 1))) ((fx= i len) v)
      (s32vector-set! v i (fx+ base i)))))

(def (%bench-m12-lineage-seqlock)
  (let ((pool (c-kont-lineage-pool-create 32 4096))
        (base-rate 0.0))
    (dynamic-wind void
      (lambda ()
        (do ((k 1 (fx+ k 1))) ((fx> k 8))
          (c-kont-lineage-pool-append-s32 pool k (%make-s32-seq (fx* k 1000) 256) 256 1))
        (for-each
          (lambda (nt)
            (let* ((iters-per-t 100000)
                   (total (* nt iters-per-t))
                   (gc0 (%gc-count))
                   (t0  (%now-ns))
                   (ths '()))
              (do ((tid 0 (fx+ tid 1))) ((fx= tid nt))
                (let* ((key (fx+ 1 (fxmodulo tid 8)))
                       (q   (s32vector (fx* key 1000) (fx+ (fx* key 1000) 1)
                                       (fx+ (fx* key 1000) 2) (fx+ (fx* key 1000) 3)))
                       (out (make-s32vector 8 0)))
                  (set! ths
                    (cons
                      (spawn/name 'm12-probe
                        (lambda ()
                          (do ((i 0 (fx+ i 1))) ((fx= i iters-per-t))
                            (c-kont-lineage-pool-propose-ngram-s32 pool key q 4 4 2 out))))
                      ths))))
              (for-each thread-join! ths)
              (let* ((dt-ns (max 1 (- (%now-ns) t0)))
                     (mops  (/ (* (exact->inexact total) 1e3) (exact->inexact dt-ns)))
                     (gc    (- (%gc-count) gc0)))
                (when (fx= nt 1) (set! base-rate mops))
                (for-each display
                  (list "BENCH_M12_LINEAGE_SEQLOCK threads=" nt
                        " m_probes_s=" (%fmt2 mops)
                        " scale_x=" (%fmt2 (/ mops (max 0.01 base-rate)))
                        " gc=" gc "\n"))
                (force-output))))
          '(1 2 4 6 8)))
      (lambda () (c-kont-lineage-pool-destroy pool)))))

(def (%bench-m13-batch-sampler)
  (for-each
    (lambda (spec)
      (let* ((label (car spec))
             (V     (cadr spec))
             (temp  (caddr spec))
             (R 16) (iters 100)
             (flat (make-f32vector (fx* R V) 0.0))
             (row-vecs (make-vector R #f))
             (jobs (make-vector R #f))
             (temps  (make-f64vector R temp))
             (top-ps (make-f64vector R 0.9))
             (min-ps (make-f64vector R 0.05))
             (top-ks (make-s32vector R 40))
             (seeds  (make-u64vector R 0))
             (steps  (make-u32vector R 5))
             (empty-s32 (make-s32vector 0))
             (empty-f64 (make-f64vector 0))
             (o-sp (make-s32vector R -1))
             (clp  (make-f64vector R 0.0))
             (tc   (make-s32vector R 0))
             (ti   (make-s32vector (fx* R 20) 0))
             (tl   (make-f64vector (fx* R 20) 0.0))
             (o1   (make-s32vector R -1))
             (o4   (make-s32vector R -1))
             (o8   (make-s32vector R -1)))
        (do ((r 0 (fx+ r 1))) ((fx= r R))
          (let ((rv (make-f32vector V 0.0))
                (base (fx* r V)))
            (do ((i 0 (fx+ i 1))) ((fx= i V))
              (let ((fv (* 0.01 (exact->inexact (- (fxmodulo (fx+ (fx* i 31) (fx* r 97)) 997) 500)))))
                (f32vector-set! flat (fx+ base i) fv)
                (f32vector-set! rv i fv)))
            (let ((pk (fxmodulo (fx+ 111 (fx* r 7919)) (fx- V 32))))
              (f32vector-set! flat (fx+ base pk) 12.0)
              (f32vector-set! rv pk 12.0)
              (f32vector-set! flat (fx+ base pk 1) 11.5)
              (f32vector-set! rv (fx+ pk 1) 11.5))
            (vector-set! row-vecs r rv)
            (u64vector-set! seeds r (+ 42000 r))
            (vector-set! jobs r
              (vector rv #f '() #f temp 0.9 0.05 40 1.0 0.0 0.0
                      (+ 42000 r) 5 0 empty-s32 empty-f64 0))))
        (dynamic-wind void
          (lambda ()
            ;; Warmup
            (smp-parallel-sample-packed-f32! flat R V temps top-ps min-ps top-ks seeds steps o1 active-w: 1)
            (smp-parallel-sample-packed-f32! flat R V temps top-ps min-ps top-ks seeds steps o4 active-w: 4)
            (smp-parallel-sample-packed-f32! flat R V temps top-ps min-ps top-ks seeds steps o8 active-w: 0)
            (smp-parallel-sample-logits-f32! V jobs o-sp clp tc ti tl 2 4)
            ;; 1. Serial NEON w=1
            (let ((t0 (%now-ns)))
              (do ((i 0 (fx+ i 1))) ((fx= i iters))
                (smp-parallel-sample-packed-f32! flat R V temps top-ps min-ps top-ks seeds steps o1 active-w: 1))
              (let* ((w1-us (/ (/ (exact->inexact (max 1 (- (%now-ns) t0))) 1000.0) (exact->inexact iters)))
                     ;; 2. Legacy mutex smp-pool w=4
                     (t1 (%now-ns)))
                (do ((i 0 (fx+ i 1))) ((fx= i iters))
                  (smp-parallel-sample-logits-f32! V jobs o-sp clp tc ti tl 2 4))
                (let* ((sp-us (/ (/ (exact->inexact (max 1 (- (%now-ns) t1))) 1000.0) (exact->inexact iters)))
                       ;; 3. M13 SPSC w=4
                       (gc4 (%gc-count)) (t2 (%now-ns)))
                  (do ((i 0 (fx+ i 1))) ((fx= i iters))
                    (smp-parallel-sample-packed-f32! flat R V temps top-ps min-ps top-ks seeds steps o4 active-w: 4))
                  (let* ((w4-us (/ (/ (exact->inexact (max 1 (- (%now-ns) t2))) 1000.0) (exact->inexact iters)))
                         ;; 4. M13 SPSC M10 auto (w=8 dual-L2!)
                         (gc8 (%gc-count)) (t3 (%now-ns)))
                    (do ((i 0 (fx+ i 1))) ((fx= i iters))
                      (smp-parallel-sample-packed-f32! flat R V temps top-ps min-ps top-ks seeds steps o8 active-w: 0))
                    (let* ((w8-us (/ (/ (exact->inexact (max 1 (- (%now-ns) t3))) 1000.0) (exact->inexact iters)))
                           (gc (- (%gc-count) gc4))
                           (ex (and (equal? o1 o4) (equal? o1 o8) (equal? o1 o-sp)))
                           (gb-s (/ (* (exact->inexact (* R V 4)) 1e-3) (max 0.001 w8-us))))
                      (for-each display
                        (list "BENCH_M13_SAMPLER mode=" label " V=" V " R=" R
                              " w1_us=" (%fmt2 w1-us)
                              " smp_pool_us=" (%fmt2 sp-us)
                              " smp4_us=" (%fmt2 w4-us)
                              " smp8_us=" (%fmt2 w8-us)
                              " vs_w1_x=" (%fmt2 (/ w1-us (max 0.01 w8-us)))
                              " vs_sp_x=" (%fmt2 (/ sp-us (max 0.01 w8-us)))
                              " eff_gbs=" (%fmt2 gb-s)
                              " exact=" ex " gc=" gc "\n"))
                      (force-output)))))))
          (lambda () (shutdown-default-smp-pool!)))))
    '(("qwen4-greedy" 151665 0.0)
      ("qwen4-stoch"  151665 0.7)
      ("gemma4-greedy" 262144 0.0)
      ("gemma4-stoch"  262144 0.7))))

(def (main . _args)
  (%bench-m12-lineage-seqlock)
  (%bench-m13-batch-sampler))
