;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0043 Direct Head-to-Head Benchmark on Synced M16 `gerbil-smp-kontinuum`:
;;;   Serial (`W=1`) vs Ephemeral `:std/sync/nursery` (`W=4`) vs Persistent
;;;   Zero-Allocation Channel Pool (`runtime/concurrency/features/actor-worker-pool/pool.ss`, `W=4`) across 20 waves
;;;   of 64 requests x 4,096-token suffix scans (`262,144` tokens/wave).
;;;
;;; Reports median AND max/p95 tail latency across 9 trials and asserts 100%
;;; bit-exact draft checksum parity (`serial == nursery == persistent_pool`).

(import :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/runtime/residency/features/batch-prep-lanes/batch-prep)

(export main)

(def (fmt2 (x : :real)) => :number
  (/ (exact->inexact (inexact->exact (round (* 100.0 (exact->inexact x))))) 100.0))

(def (now-ms) => :number
  (* 1000.0 (time->seconds (current-time))))

(def (stage-ephemeral-nursery! (jobs : :vector) (out-drafts : :s32vector)
                               (out-lens : :s32vector) (stride : :fixnum) (w : :fixnum))
  (fanout-map-vector
   (lambda (idx job)
     (let* ((hist (vector-ref job 0))
            (hlen (vector-ref job 1))
            (mw (vector-ref job 2))
            (buf (make-s32vector stride 0))
            (nw (spec-propose-ngram! hist hlen mw 2 buf))
            (clamped (if (fx< nw 0) 0 (if (fx> nw stride) stride nw)))
            (base (fx* idx stride)))
       (let cp ((k 0))
         (when (fx< k clamped)
           (s32vector-set! out-drafts (fx+ base k) (s32vector-ref buf k))
           (cp (fx+ k 1))))
       (s32vector-set! out-lens idx clamped)
       clamped))
   jobs
   w))

(def (wave-checksum (out-drafts : :s32vector) (out-lens : :s32vector)
                    (n : :fixnum) (stride : :fixnum) (seed : :fixnum))
  => :fixnum
  (let lp ((i 0) (acc seed))
    (if (fx= i n)
      acc
      (let* ((dl (s32vector-ref out-lens i))
             (d0 (if (fx> dl 0) (s32vector-ref out-drafts (fx* i stride)) 0))
             (mix (fx+ (fx* dl 31) d0))
             (nxt (fxand (fx* (fxxor acc (fxand mix #x3fffffff)) 16777619) #x3fffffff)))
        (lp (fx+ i 1) nxt)))))

(def (insert-sorted (x : :real) (xs : :list)) => :list
  (cond
   ((null? xs) (list x))
   ((<= x (car xs)) (cons x xs))
   (else (cons (car xs) (insert-sorted x (cdr xs))))))

(def (sort-reals (xs : :list)) => :list
  (let lp ((rem xs) (acc '()))
    (if (null? rem) acc (lp (cdr rem) (insert-sorted (car rem) acc)))))

(def (bench-mode (label : :symbol) (trials : :fixnum) (waves : :fixnum)
                 (jobs : :vector) (out-drafts : :s32vector) (out-lens : :s32vector)
                 (stride : :fixnum) (run-wave : :procedure))
  (let ((n (vector-length jobs)))
    ;; Warmup 2 waves
    (run-wave)
    (run-wave)
    (let lp ((t 0) (times '()) (last-ck 0))
      (if (fx= t trials)
        (let* ((sorted (sort-reals times))
               (med (list-ref sorted (fxquotient trials 2)))
               (best (car sorted))
               (worst (list-ref sorted (fx- trials 1))))
          (displayln "FANOUT_POOL_ABBA"
                     " mode=" label
                     " trials=" trials
                     " best_ms=" (fmt2 best)
                     " median_ms=" (fmt2 med)
                     " max_ms=" (fmt2 worst)
                     " ck=" last-ck)
          (values med worst last-ck))
        (let* ((t0 (now-ms))
               (ck (let wlp ((w 0) (h 216613626))
                     (if (fx= w waves)
                       h
                       (begin
                         (run-wave)
                         (wlp (fx+ w 1) (wave-checksum out-drafts out-lens n stride h))))))
               (dt (max 0.01 (- (now-ms) t0))))
          (lp (fx+ t 1) (cons dt times) ck))))))

(def (main . _args)
  (let* ((n-reqs 64)
         (waves 20)
         (trials 9)
         (stride 16)
         (long-len 4096)
         (jobs (make-vector n-reqs #f))
         (out-drafts (make-s32vector (fx* n-reqs stride) 0))
         (out-lens (make-s32vector n-reqs 0))
         (pool4 (create-actor-worker-pool 4 stride)))
    (let rlp ((i 0))
      (when (fx< i n-reqs)
        (let ((hist (make-s32vector long-len 0)))
          (let jlp ((j 0))
            (when (fx< j (fx- long-len 4))
              (s32vector-set! hist j (fxmodulo (fx+ (fx* i 31) (fx* j 17)) 1024))
              (jlp (fx+ j 1))))
          (let klp ((k 0))
            (when (fx< k 4)
              (s32vector-set! hist (fx+ (fx- long-len 4) k) (s32vector-ref hist (fx+ 16 k)))
              (klp (fx+ k 1))))
          (vector-set! jobs i (vector hist long-len 8 0 #f)))
        (rlp (fx+ i 1))))
    (let-values (((m1 _w1 ck1)
                  (bench-mode 'serial-w1 trials waves jobs out-drafts out-lens stride
                              (lambda () (fanout-stage-spec-drafts! jobs out-drafts out-lens stride 4 1))))
                 ((mn wn ckn)
                  (bench-mode 'ephemeral-nursery-w4 trials waves jobs out-drafts out-lens stride
                              (lambda () (stage-ephemeral-nursery! jobs out-drafts out-lens stride 4))))
                 ((mp wp ckp)
                  (bench-mode 'persistent-pool-w4 trials waves jobs out-drafts out-lens stride
                              (lambda () (actor-pool-stage-spec-drafts! pool4 jobs out-drafts out-lens stride)))))
      (actor-worker-pool-close! pool4)
      (unless (and (fx= ck1 ckn) (fx= ck1 ckp))
        (error "FANOUT_POOL_ABBA checksum mismatch" ck1 ckn ckp))
      (displayln "FANOUT_POOL_SUMMARY"
                 " runtime=" (fanout-prep-runtime-kind)
                 " pool_vs_serial_speedup=" (fmt2 (/ m1 mp)) "x"
                 " pool_vs_nursery_median_speedup=" (fmt2 (/ mn mp)) "x"
                 " pool_vs_nursery_max_tail_ratio=" (fmt2 (/ wn wp)) "x"
                 " bit_exact=" #t))))
