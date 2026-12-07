;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Apple M2 Pro Round 16 Benchmark (`M10` + `M7b` + `M11`):
;;;   1. M10 Single-Pool Dynamic Sub-Wake: ONE 8-worker SPSC pool running
;;;      256-anchor M9a batch graft with `active-w = 0 (M10 auto -> 4)` vs
;;;      forced `active-w = 8` (proves M10 avoids cross-L2 coherency overhead
;;;      and saves 4 helper wakes/wave with 0 GC!).
;;;   2. M7b Live `server/smp-plane/smp-prep.ss` Prefix-Block FNV-64 Hashing (`R = 32, 64`
;;;      prompts x `2048` tokens, `tpb=16`): `smp-spsc-hash-prefix-packed!`
;;;      (1 FFI, 0 B GC) vs legacy mutex `smp-pool-hash-prefix-blocks!`.
;;;   3. M7b Fused `H19 x H21` 256-Request Wave Compaction (`1 FFI`, `0 B` GC).
;;;   4. M11 Persistent-P-Thread + `16 KiB` Double-Buffered Staging Triple-Overlap
;;;      vs Serial Execution (10 waves).

(import :std/time/time
        :tao3k/kontinuum/server/smp-plane/smp-pool
        :tao3k/kontinuum/server/smp-plane/smp-prep
        :tao3k/kontinuum/server/actor-protocol/offheap-data-lane
        :tao3k/kontinuum/server/actor-protocol/silicon-concurrency
        :tao3k/kontinuum/server/actor-protocol/triple-overlap-scheduler)

(export main)

(def (%now-ns) (inexact->exact (floor (* (time->seconds (current-time)) 1e9))))
(def (%gc-count) (inexact->exact (f64vector-ref (##process-statistics) 6)))
(def (%fmt2 x) (/ (round (* (exact->inexact x) 100.0)) 100.0))

(def (%al al k (d 0))
  (let ((p (and (list? al) (assq k al))))
    (if p (cdr p) d)))

(def (%make-u32-seq (base : :fixnum) (len : :fixnum))
  (let ((v (make-u32vector len)))
    (do ((i 0 (fx+ i 1))) ((fx= i len) v)
      (u32vector-set! v i (fxand (fx+ base i) #x3ffff)))))

(def (%make-s32-seq (base : :fixnum) (len : :fixnum))
  (let ((v (make-s32vector len)))
    (do ((i 0 (fx+ i 1))) ((fx= i len) v)
      (s32vector-set! v i (fxand (fx+ base i) #x3ffff)))))

(def (%alu (iters : :fixnum) (seed : :fixnum)) => :fixnum
  (let lp ((i 0) (v (fxand seed #x3fffffff)))
    (if (fx>= i iters) v
        (lp (fx+ i 1)
            (fxand (fxxor (fx+ (fx* v 33) 17) (fxarithmetic-shift v -7)) #x3fffffff)))))

(def (%bench-m10-subwake-and-h21)
  (let* ((idx (open-spec-memo-index! cap-traces: 256 max-trace-len: 160))
         (p8  (open-spsc-worker-pool! 8 spin-iters: 4096))
         (md  #x35b0001600000002)
         (bs 256) (mw 63) (fstride 8) (iters 2000)
         (tails (make-u32vector (fx* bs 4) 0))
         (ftoks (make-u32vector (fx* bs fstride) 0))
         (flens (make-u32vector bs 4))
         (otoks (make-u32vector (fx* bs mw) 0))
         (olens (make-u32vector bs 0))
         (omask (make-u64vector bs 0)))
    (dynamic-wind void
      (lambda ()
        (do ((i 0 (fx+ i 1))) ((fx= i 64))
          (spec-memo-record! idx md 4 1 (fx+ 10 i) (%make-u32-seq (fx* i 400) 128)))
        (do ((i 0 (fx+ i 1))) ((fx= i bs))
          (let ((b (fx+ (fx* (fxmodulo i 64) 400) 10)))
            (u32vector-set! tails (fx* i 4) b)
            (u32vector-set! tails (fx+ (fx* i 4) 1) (fx+ b 1))
            (u32vector-set! tails (fx+ (fx* i 4) 2) (fx+ b 2))
            (u32vector-set! tails (fx+ (fx* i 4) 3) (fx+ b 3)))
          (do ((j 0 (fx+ j 1))) ((fx= j 4))
            (u32vector-set! ftoks (fx+ (fx* i fstride) j) (fx+ 70000 j))))
        ;; Warmup
        (spsc-dispatch-memo-graft-batch-ex! p8 idx md 4 tails bs mw 8 otoks olens)
        (spsc-dispatch-memo-graft-batch-ex! p8 idx md 4 tails bs mw 0 otoks olens)
        ;; 1. Forced w=8 on 8-worker pool vs M10 auto (w=4 single P-L2 cluster)
        (let* ((gc0 (%gc-count)) (t0 (%now-ns)))
          (do ((i 0 (fx+ i 1))) ((fx= i iters))
            (spsc-dispatch-memo-graft-batch-ex! p8 idx md 4 tails bs mw 8 otoks olens))
          (let* ((w8-us (/ (/ (exact->inexact (max 1 (- (%now-ns) t0))) 1000.0) (exact->inexact iters)))
                 (w8-gc (- (%gc-count) gc0))
                 (st0 (spsc-pool-stats-ex p8))
                 (gc1 (%gc-count)) (t1 (%now-ns)) (toks 0))
            (do ((i 0 (fx+ i 1))) ((fx= i iters))
              (set! toks (fx+ toks
                              (spsc-dispatch-memo-graft-batch-ex! p8 idx md 4 tails bs mw 0 otoks olens))))
            (let* ((dt-ns (max 1 (- (%now-ns) t1)))
                   (ma-us (/ (/ (exact->inexact dt-ns) 1000.0) (exact->inexact iters)))
                   (ma-gc (- (%gc-count) gc1))
                   (st1 (spsc-pool-stats-ex p8))
                   (saved (- (%al st1 'saved-wakes) (%al st0 'saved-wakes)))
                   (btok (/ (exact->inexact toks) (exact->inexact dt-ns))))
              (for-each display
                (list "BENCH_M10_SUBWAKE_GRAFT256 forced_w8_us=" (%fmt2 w8-us)
                      " m10_auto_us=" (%fmt2 ma-us)
                      " speedup_x=" (%fmt2 (/ w8-us (max 0.01 ma-us)))
                      " b_tok_s=" (%fmt2 btok)
                      " saved_wakes=" saved " gc=" (+ w8-gc ma-gc) "\n"))
              (force-output))))
        ;; 2. Fused M7b H19 x H21 256-request batch compaction (M10 auto -> 4 P-cores)
        (spsc-dispatch-h21-compact-batch! p8 idx md 4 tails ftoks flens fstride bs mw otoks olens omask active-w: 0)
        (let* ((gc0 (%gc-count)) (t0 (%now-ns)) (toks 0))
          (do ((i 0 (fx+ i 1))) ((fx= i iters))
            (set! toks (fx+ toks
                            (spsc-dispatch-h21-compact-batch!
                              p8 idx md 4 tails ftoks flens fstride bs mw otoks olens omask active-w: 0))))
          (let* ((dt-ns (max 1 (- (%now-ns) t0)))
                 (us (/ (/ (exact->inexact dt-ns) 1000.0) (exact->inexact iters)))
                 (btok (/ (exact->inexact toks) (exact->inexact dt-ns)))
                 (gc (- (%gc-count) gc0)))
            (for-each display
              (list "BENCH_M7B_FUSED_H21_256 wave_us=" (%fmt2 us)
                    " b_tok_s=" (%fmt2 btok) " gc=" gc "\n"))
            (force-output))))
      (lambda ()
        (close-spsc-worker-pool! p8)
        (close-spec-memo-index! idx)))))

(def (%bench-m7b-prefix-hash)
  ;; Compare mutex `smp-pool-hash-prefix-blocks!` vs wait-free `smp-spsc-hash-prefix-packed!`
  (for-each
    (lambda (n-reqs)
      (let* ((toks-per-req 2048) (tpb 16) (blk-stride 128) (iters 400)
             (jobs (make-vector n-reqs #f))
             (flat (make-s32vector (fx* n-reqs toks-per-req) 0))
             (offs (make-u32vector n-reqs 0))
             (lens (make-u32vector n-reqs toks-per-req))
             (salts (make-u64vector n-reqs 0))
             (h-sp (make-u64vector (fx* n-reqs blk-stride) 0))
             (c-sp (make-s32vector n-reqs 0))
             (h-mp (make-u64vector (fx* n-reqs blk-stride) 0))
             (c-mp (make-s32vector n-reqs 0))
             (sp (create-smp-worker-pool 4 16)))
        (do ((i 0 (fx+ i 1))) ((fx= i n-reqs))
          (let ((tv (%make-s32-seq (fx* i 100) toks-per-req))
                (salt (+ #x55aa0001 i)))
            (vector-set! jobs i (vector tv toks-per-req salt))
            (u32vector-set! offs i (fx* i toks-per-req))
            (u64vector-set! salts i salt)
            (do ((k 0 (fx+ k 1))) ((fx= k toks-per-req))
              (s32vector-set! flat (fx+ (fx* i toks-per-req) k) (s32vector-ref tv k)))))
        (dynamic-wind void
          (lambda ()
            ;; Warmup
            (smp-pool-hash-prefix-blocks! sp jobs tpb h-sp c-sp blk-stride)
            (smp-spsc-hash-prefix-packed! flat offs lens salts n-reqs tpb blk-stride h-mp c-mp active-w: 0)
            (let* ((gc0 (%gc-count)) (t0 (%now-ns)))
              (do ((i 0 (fx+ i 1))) ((fx= i iters))
                (smp-pool-hash-prefix-blocks! sp jobs tpb h-sp c-sp blk-stride))
              (let* ((sp-us (/ (/ (exact->inexact (max 1 (- (%now-ns) t0))) 1000.0) (exact->inexact iters)))
                     (sp-gc (- (%gc-count) gc0))
                     (gc1 (%gc-count)) (t1 (%now-ns)))
                (do ((i 0 (fx+ i 1))) ((fx= i iters))
                  (smp-spsc-hash-prefix-packed! flat offs lens salts n-reqs tpb blk-stride h-mp c-mp active-w: 0))
                (let* ((dt-ns (max 1 (- (%now-ns) t1)))
                       (mp-us (/ (/ (exact->inexact dt-ns) 1000.0) (exact->inexact iters)))
                       (mp-gc (- (%gc-count) gc1))
                       (exact (and (equal? h-sp h-mp) (equal? c-sp c-mp)))
                       (m-blk-s (/ (* (exact->inexact (* iters n-reqs blk-stride)) 1e3)
                                   (exact->inexact dt-ns))))
                  (for-each display
                    (list "BENCH_M7B_PREFIX_HASH reqs=" n-reqs
                          " smp_pool_us=" (%fmt2 sp-us) " sp_gc=" sp-gc
                          " spsc_us=" (%fmt2 mp-us) " spsc_gc=" mp-gc
                          " speedup_x=" (%fmt2 (/ sp-us (max 0.01 mp-us)))
                          " m_blks_s=" (%fmt2 m-blk-s)
                          " exact=" exact "\n"))
                  (force-output)))))
          (lambda ()
            (smp-worker-pool-close! sp)
            (shutdown-default-smp-pool!)))))
    '(32 64)))

(def (%bench-m11-persistent-overlap)
  (let* ((coord (open-triple-overlap-coordinator! p-workers: 4 spin-iters: 4096 staging-bytes: 16384))
         (in (%make-u32-seq 99 (fx* 2048 64)))
         (out (make-u64vector 2048 0))
         (gpu-it 1500000) (e-it 900000) (waves 10))
    (dynamic-wind void
      (lambda ()
        (triple-overlap-run-wave! coord
          (lambda () (%alu 100000 1))
          (lambda (pp) (spsc-dispatch-hash-u32! pp in 2048 64 out))
          (lambda () (%alu 100000 2)))
        (let ((t0 (%now-ns)) (pp (triple-overlap-p-pool coord)))
          (do ((w 0 (fx+ w 1))) ((fx= w waves))
            (%alu gpu-it w)
            (do ((r 0 (fx+ r 1))) ((fx= r 16))
              (spsc-dispatch-hash-u32! pp in 2048 64 out))
            (%alu e-it w))
          (let* ((ser-ms (/ (exact->inexact (max 1 (- (%now-ns) t0))) 1e6))
                 (t1 (%now-ns)))
            (do ((w 0 (fx+ w 1))) ((fx= w waves))
              (triple-overlap-run-wave! coord
                (lambda () (%alu gpu-it w))
                (lambda (p)
                  (do ((r 0 (fx+ r 1))) ((fx= r 16))
                    (spsc-dispatch-hash-u32! p in 2048 64 out)))
                (lambda () (%alu e-it w))))
            (let ((ov-ms (/ (exact->inexact (max 1 (- (%now-ns) t1))) 1e6)))
              (for-each display
                (list "BENCH_M11_PERSISTENT_OVERLAP waves=" waves
                      " serial_ms=" (%fmt2 ser-ms)
                      " overlap_ms=" (%fmt2 ov-ms)
                      " speedup_x=" (%fmt2 (/ ser-ms (max 0.01 ov-ms))) "\n"))
              (force-output)))))
      (lambda () (close-triple-overlap-coordinator! coord)))))

(def (main . _args)
  (%bench-m10-subwake-and-h21)
  (%bench-m7b-prefix-hash)
  (%bench-m11-persistent-overlap))
