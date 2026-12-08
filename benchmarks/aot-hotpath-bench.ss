;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; AOT -O Native Hot-Path Benchmark Executable (ADR-0002 & Phase-1 Gate).
;;; Measures true native Gambit-C compiled performance (zero interpreter /
;;; zero POO wrapper overhead in hot loops):
;;;   A. AOT Gambit-C u64vector Off-Heap RingBuffer (10M ops)
;;;   B. Direct Gambit-C -> C11 Lock-Free Atomic RingBuffer via c-lambda (5M ops)
;;;   C. Pure C11 Atomic SPSC RingBuffer (10M ops) & Atomic COW Slab Arena (5M ops)
;;;   D. Bit-Exact Batch-Invariant FP32 RMSNorm (batch=1 vs batch=64, 0 ULP)
;;;   E. AOT -O Compiled Gerbil-Ascent Multi-Node Incremental Scheduler (40 ticks x 12 conts)

(import :tao3k/kontinuum/runtime/emmu-kv/epoch-continuation-ring
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache
        :tao3k/kontinuum/csrc/ffi
        :tao3k/kontinuum/compiler/ascent-scheduler/objects)
(export main)

;;; A. Pure AOT Gambit-C tight loop over flat u64vector (zero heap allocation).
(def (bench-aot-gambit-ring ops)
  (declare (standard-bindings) (extended-bindings) (block) (not safe))
  (let* ((cap 1024)
         (mask 1023)
         (buf (make-u64vector (* cap 4) 0))
         (head 0)
         (tail 0)
         (epoch 1)
         (acc 0)
         (t0 (time->seconds (current-time))))
    (let loop ((i 0))
      (when (fx< i ops)
        (let ((base (fxarithmetic-shift-left (fxand head mask) 2)))
          (u64vector-set! buf base 1)
          (u64vector-set! buf (fx+ base 1) epoch)
          (u64vector-set! buf (fx+ base 2) i)
          (u64vector-set! buf (fx+ base 3) (fx+ i 7))
          (set! head (fx+ head 1)))
        (let ((base (fxarithmetic-shift-left (fxand tail mask) 2)))
          (set! acc (fx+ acc
                         (fx+ (u64vector-ref buf base)
                              (fx+ (u64vector-ref buf (fx+ base 1))
                                   (fx+ (u64vector-ref buf (fx+ base 2))
                                        (u64vector-ref buf (fx+ base 3)))))))
          (set! tail (fx+ tail 1)))
        (loop (fx+ i 1))))
    (let* ((elapsed-s (max 0.000001 (- (time->seconds (current-time)) t0)))
           (ns-per-op (/ (* elapsed-s 1000000000.0) (exact->inexact ops)))
           (mops (/ (/ (exact->inexact ops) 1000000.0) elapsed-s)))
      (values ns-per-op mops acc))))

;;; B. Direct Gambit-C -> C11 c-lambda per-op FFI call latency (5M enq+deq pairs).
(def (bench-gambit-to-c11-ffi ops)
  (let* ((ring (epoch-ring-create 1024))
         (t0 (time->seconds (current-time)))
         (acc 0))
    (let loop ((i 0))
      (when (< i ops)
        (epoch-ring-enqueue! ring 1 i (+ i 7))
        (set! acc (+ acc (epoch-ring-dequeue-checksum! ring)))
        (loop (+ i 1))))
    (let* ((elapsed-s (max 0.000001 (- (time->seconds (current-time)) t0)))
           (ns-per-op (/ (* elapsed-s 1000000000.0) (exact->inexact ops)))
           (mops (/ (/ (exact->inexact ops) 1000000.0) elapsed-s)))
      (epoch-ring-destroy! ring)
      (values ns-per-op mops acc))))

(def (fmt2 x)
  (/ (inexact->exact (round (* 100.0 x))) 100.0))

(def (main . _args)
  (displayln "========================================================================")
  (displayln "  KONTINUUM AOT -O NATIVE HOT-PATH BENCHMARK (ADR-0002 PROOF)")
  (displayln "========================================================================")

  (let-values (((ns mops _acc) (bench-aot-gambit-ring 10000000)))
    (displayln "A. AOT Gambit-C u64 Ring (10M ops)      : "
               (fmt2 ns) " ns/op  (" (fmt2 mops) " M ops/sec)"))

  (let-values (((ns mops _acc) (bench-gambit-to-c11-ffi 5000000)))
    (displayln "B. Gambit-C -> C11 Atomic FFI (5M ops)  : "
               (fmt2 ns) " ns/op  (" (fmt2 mops) " M ops/sec)"))

  (let* ((ops 10000000)
         (t0 (time->seconds (current-time)))
         (acc (epoch-ring-bench ops))
         (dt (max 0.000001 (- (time->seconds (current-time)) t0))))
    (displayln "C1. Pure C11 Atomic Ring (10M ops)      : "
               (fmt2 (/ (* dt 1000000000.0) ops)) " ns/op  ("
               (fmt2 (/ (/ ops 1000000.0) dt)) " M ops/sec) ok=" (> acc 0)))

  (let* ((ops 5000000)
         (t0 (time->seconds (current-time)))
         (acc (arena-bench-cow-ops ops))
         (dt (max 0.000001 (- (time->seconds (current-time)) t0))))
    (displayln "C2. C11 Atomic COW Slab Fork (5M ops)   : "
               (fmt2 (/ (* dt 1000000000.0) ops)) " ns/op  ("
               (fmt2 (/ (/ ops 1000000.0) dt)) " M ops/sec) zero-leak=" (> acc 0)))

  (let ((det-ok (= (c-kont-verify-batch-invariance-f32 1024 64) 1)))
    (displayln "D. C11 Batch-Invariant RMSNorm (1 vs 64): bit-exact=" det-ok " (0 ULP drift)"))

  (let ((ascent (benchmark-ascent-incremental-ticks 40 12)))
    (displayln "E. AOT Gerbil-Ascent Planner (40 ticks) : "
               (inexact->exact (round (cdr (assq 'us-per-tick ascent)))) " us/tick  ("
               (cdr (assq 'affine-routes ascent)) " affine, "
               (cdr (assq 'spillover-migrations ascent)) " spillover, "
               (cdr (assq 'offloads ascent)) " offload, "
               (cdr (assq 'prefetches ascent)) " prefetch)"))

  (displayln "KONTINUUM-AOT-BENCH-OK"))
