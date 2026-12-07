;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Apple M2 Pro Round 15 Benchmark (`M7` + `M5b` + `M8`):
;;;   - M7 NOOP round-trip floor (`w = 2, 4, 8`): measures sub-microsecond
;;;     wait-free 16 KiB SPSC worker dispatch+join & zero-syscall wake ratio %
;;;     vs legacy mutex `smp-pool.ss` (`msg-channel`)!
;;;   - M7 Parallel `H19/M9a` 64-anchor batch grafting from 1 caller thread
;;;     across `w = 1, 4, 8` P-cores in ONE FFI crossing (`0 B` GC).
;;;   - M7 Parallel SplitMix64 prefix block hashing (`1024 x 64 u32`, `w=1/4/8`).
;;;   - M8 Live 3-Engine Triple-Overlap (GPU/Lane-0 + P-core SPSC + E-core BG)
;;;     vs serial execution wall-time speedup!

(import :std/time/time
        :tao3k/kontinuum/server/smp-plane/smp-pool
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

(def (%make-seq (base : :fixnum) (len : :fixnum))
  (let ((v (make-u32vector len)))
    (do ((i 0 (fx+ i 1))) ((fx= i len) v)
      (u32vector-set! v i (fxand (fx+ base i) #x3ffff)))))

(def (%alu (iters : :fixnum) (seed : :fixnum)) => :fixnum
  (let lp ((i 0) (v (fxand seed #x3fffffff)))
    (if (fx>= i iters) v
        (lp (fx+ i 1)
            (fxand (fxxor (fx+ (fx* v 33) 17) (fxarithmetic-shift v -7)) #x3fffffff)))))

(def (%bench-m7-noop-vs-smp-pool)
  ;; Compare mutex `smp-pool` (`msg-channel`) vs `M7` 16KiB SPSC ring at w=4, 8!
  (for-each
    (lambda (w)
      (let ((sp (create-smp-worker-pool w 16))
            (mp (open-spsc-worker-pool! w spin-iters: 4096))
            (iters-sp 2000)
            (iters-mp 20000))
        (dynamic-wind void
          (lambda ()
            ;; Warmup both
            (do ((i 0 (fx+ i 1))) ((fx= i 50))
              (smp-pool-for-each-range! sp w (lambda (_t _s _l _h) (void)))
              (spsc-dispatch-noop! mp))
            (let* ((gc0 (%gc-count))
                   (t0 (%now-ns)))
              (do ((i 0 (fx+ i 1))) ((fx= i iters-sp))
                (smp-pool-for-each-range! sp w (lambda (_t _s _l _h) (void))))
              (let* ((sp-us (/ (/ (exact->inexact (max 1 (- (%now-ns) t0))) 1000.0)
                               (exact->inexact iters-sp)))
                     (sp-gc (- (%gc-count) gc0))
                     (st0 (spsc-pool-stats mp))
                     (gc1 (%gc-count))
                     (t1 (%now-ns)))
                (do ((i 0 (fx+ i 1))) ((fx= i iters-mp))
                  (spsc-dispatch-noop! mp))
                (let* ((mp-us (/ (/ (exact->inexact (max 1 (- (%now-ns) t1))) 1000.0)
                                 (exact->inexact iters-mp)))
                       (mp-gc (- (%gc-count) gc1))
                       (st1 (spsc-pool-stats mp))
                       (dw (- (%al st1 'waves) (%al st0 'waves)))
                       (dz (- (%al st1 'zero-syscall-wakes) (%al st0 'zero-syscall-wakes)))
                       (zpct (if (> dw 0) (* 100.0 (/ (exact->inexact dz) (exact->inexact dw))) 0.0)))
                  (for-each display
                    (list "BENCH_M7_DISPATCH_FLOOR workers=" w
                          " smp_pool_us=" (%fmt2 sp-us) " sp_gc=" sp-gc
                          " spsc_us=" (%fmt2 mp-us) " spsc_gc=" mp-gc
                          " speedup_x=" (%fmt2 (/ sp-us (max 0.001 mp-us)))
                          " zero_sys_pct=" (%fmt2 zpct) "\n"))
                  (force-output)))))
          (lambda ()
            (smp-worker-pool-close! sp)
            (close-spsc-worker-pool! mp)))))
    '(4 8)))

(def (%bench-m7-parallel-kernels)
  ;; Parallel prefix block hashing (1024 x 64 u32) & parallel M9a 256-item batch graft
  (let* ((cnt 1024) (stride 64)
         (in (%make-seq 100 (fx* cnt stride)))
         (out (make-u64vector cnt 0))
         (idx (open-spec-memo-index! cap-traces: 256 max-trace-len: 160))
         (md #x35b0001500000002)
         (bs 256) (mw 63)
         (tails (make-u32vector (fx* bs 4) 0))
         (otoks (make-u32vector (fx* bs mw) 0))
         (olens (make-u32vector bs 0))
         (h-base 0.0) (g-base 0.0))
    (dynamic-wind void
      (lambda ()
        (do ((i 0 (fx+ i 1))) ((fx= i 64))
          (spec-memo-record! idx md 4 1 (fx+ 10 i) (%make-seq (fx* i 400) 128)))
        (do ((i 0 (fx+ i 1))) ((fx= i bs))
          (let ((b (fx+ (fx* (fxmodulo i 64) 400) 10)))
            (u32vector-set! tails (fx* i 4) b)
            (u32vector-set! tails (fx+ (fx* i 4) 1) (fx+ b 1))
            (u32vector-set! tails (fx+ (fx* i 4) 2) (fx+ b 2))
            (u32vector-set! tails (fx+ (fx* i 4) 3) (fx+ b 3))))
        (for-each
          (lambda (w)
            (let ((p (open-spsc-worker-pool! w spin-iters: 4096)))
              (dynamic-wind void
                (lambda ()
                  (spsc-dispatch-hash-u32! p in cnt stride out)
                  (spsc-dispatch-memo-graft-batch! p idx md 4 tails bs mw otoks olens)
                  (let* ((hi 2000) (gc0 (%gc-count)) (t0 (%now-ns)))
                    (do ((i 0 (fx+ i 1))) ((fx= i hi))
                      (spsc-dispatch-hash-u32! p in cnt stride out))
                    (let* ((h-us (/ (/ (exact->inexact (max 1 (- (%now-ns) t0))) 1000.0)
                                    (exact->inexact hi)))
                           (h-gc (- (%gc-count) gc0))
                           (gi 2000) (gc1 (%gc-count)) (t1 (%now-ns)) (toks 0))
                      (do ((i 0 (fx+ i 1))) ((fx= i gi))
                        (set! toks (fx+ toks
                                        (spsc-dispatch-memo-graft-batch! p idx md 4 tails bs mw otoks olens))))
                      (let* ((dt-ns (max 1 (- (%now-ns) t1)))
                             (g-us (/ (/ (exact->inexact dt-ns) 1000.0) (exact->inexact gi)))
                             (b-tok (/ (exact->inexact toks) (exact->inexact dt-ns)))
                             (g-gc (- (%gc-count) gc1)))
                        (when (fx= w 1) (set! h-base h-us) (set! g-base g-us))
                        (for-each display
                          (list "BENCH_M7_KERNELS workers=" w
                                " hash_us=" (%fmt2 h-us) " hash_x=" (%fmt2 (/ h-base (max 0.01 h-us)))
                                " graft256_us=" (%fmt2 g-us) " graft_x=" (%fmt2 (/ g-base (max 0.01 g-us)))
                                " b_tok_s=" (%fmt2 b-tok)
                                " gc=" (+ h-gc g-gc) "\n"))
                        (force-output)))))
                (lambda () (close-spsc-worker-pool! p)))))
          '(1 4 8)))
      (lambda () (close-spec-memo-index! idx)))))

(def (%bench-m8-triple-overlap)
  (let* ((coord (open-triple-overlap-coordinator! p-workers: 4 spin-iters: 4096))
         (in (%make-seq 99 (fx* 2048 64)))
         (out (make-u64vector 2048 0))
         (gpu-it 1500000)
         (e-it   900000)
         (waves  10))
    (dynamic-wind void
      (lambda ()
        ;; Warmup
        (triple-overlap-run-wave! coord
          (lambda () (%alu 100000 1))
          (lambda (pp) (spsc-dispatch-hash-u32! pp in 2048 64 out))
          (lambda () (%alu 100000 2)))
        ;; Serial baseline: Lane 0 -> Lane 1 -> Lane 2 sequentially
        (let ((t0 (%now-ns))
              (pp (triple-overlap-p-pool coord)))
          (do ((w 0 (fx+ w 1))) ((fx= w waves))
            (%alu gpu-it w)
            (do ((r 0 (fx+ r 1))) ((fx= r 16))
              (spsc-dispatch-hash-u32! pp in 2048 64 out))
            (%alu e-it w))
          (let* ((ser-ms (/ (exact->inexact (max 1 (- (%now-ns) t0))) 1e6))
                 (t1 (%now-ns)))
            ;; Overlapped: all 3 engines run concurrently!
            (do ((w 0 (fx+ w 1))) ((fx= w waves))
              (triple-overlap-run-wave! coord
                (lambda () (%alu gpu-it w))
                (lambda (p)
                  (do ((r 0 (fx+ r 1))) ((fx= r 16))
                    (spsc-dispatch-hash-u32! p in 2048 64 out)))
                (lambda () (%alu e-it w))))
            (let ((ov-ms (/ (exact->inexact (max 1 (- (%now-ns) t1))) 1e6)))
              (for-each display
                (list "BENCH_M8_TRIPLE_OVERLAP waves=" waves
                      " serial_ms=" (%fmt2 ser-ms)
                      " overlap_ms=" (%fmt2 ov-ms)
                      " speedup_x=" (%fmt2 (/ ser-ms (max 0.01 ov-ms))) "\n"))
              (force-output)))))
      (lambda () (close-triple-overlap-coordinator! coord)))))

(def (main . _args)
  (%bench-m7-noop-vs-smp-pool)
  (%bench-m7-parallel-kernels)
  (%bench-m8-triple-overlap))
