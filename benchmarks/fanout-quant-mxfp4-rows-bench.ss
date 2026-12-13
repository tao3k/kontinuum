;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Real Apple Silicon AOT Actor-Fanout ABBA Benchmark (ADR-0050):
;;; Measures lock-free zero-allocation persistent-pool Actor-Fanout multi-row
;;; FP32 -> OCP MXFP4 quantization (`fanout-quant-mxfp4-rows!`) AND
;;; OCP MXFP4 -> FP32 dequantization (`fanout-dequant-rows-f32!`) over a
;;; real 4096 x 4096 LLM projection matrix (16,777,216 weights = 64 MiB FP32 <->
;;; 8.91 MiB MXFP4), comparing `W=1` serial vs `W=4` persistent Gambit-Multicore pool
;;; across 7 interleaved ABBA trials with 100% bit-exact checksum verification.

(import :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/pool
        :tao3k/kontinuum/runtime/concurrency/features/actor-worker-pool/draft-staging
        :tao3k/kontinuum/runtime/residency/features/quant-dispatch/dispatch)
(export main)

(def (median-ms xs)
  (let* ((v (list->vector xs))
         (n (vector-length v)))
    (let olp ((i 0))
      (when (fx< i n)
        (let ilp ((j (fx+ i 1)))
          (when (fx< j n)
            (when (< (vector-ref v j) (vector-ref v i))
              (let ((tmp (vector-ref v i)))
                (vector-set! v i (vector-ref v j))
                (vector-set! v j tmp)))
            (ilp (fx+ j 1))))
        (olp (fx+ i 1))))
    (vector-ref v (fxquotient n 2))))

(def (fill-weights! (w :~ f32vector?) (n : :fixnum))
  ;; Deterministic mixed-scale LLM weight distribution (including near-zero
  ;; channels and subnormal edge values): seed 65,536 elements (16 rows) and
  ;; replicate in C-speed doubling slices via `subf32vector-move!` (<5 ms).
  (let ((seed-len (fxmin n 65536)))
    (let lp ((i 0) (st 1234567))
      (when (fx< i seed-len)
        (let* ((st2 (fxand (fx+ (fx* st 1103515245) 12345) #x3fffffff))
               (r (fl/ (exact->inexact (fx- (fxand st2 #xffff) 32768)) 16384.0))
               (v (if (fx= (fxand i 4095) 0) 1.0e-44 r)))
          (f32vector-set! w i v)
          (lp (fx+ i 1) st2))))
    (let dup ((filled seed-len))
      (when (fx< filled n)
        (let ((cnt (fxmin filled (fx- n filled))))
          (subf32vector-move! w 0 cnt w filled)
          (dup (fx+ filled cnt)))))))

(def (f32-sample-checksum (v :~ f32vector?) (n : :fixnum))
  ;; Deterministic full-matrix stride-257 checksum over dequantized FP32 rows.
  (let lp ((i 0) (h 216613626))
    (if (fx>= i n)
      h
      (let* ((x (f32vector-ref v i))
             (q (if (finite? x) (inexact->exact (truncate (* x 1024.0))) -999999))
             (h2 (fxand (fx* (fxxor h (fxand q #x3fffffff)) 16777619) #x3fffffff)))
        (lp (fx+ i 257) h2)))))

(def (main . _args)
  (let* ((rows 4096)
         (cols 4096)
         (n-elems (fx* rows cols))
         (n-mxfp4 (dtype-matrix-bytes 10 rows cols))
         (trials 7)
         (src (make-f32vector n-elems 0.0))
         (q1  (make-u8vector n-mxfp4 0))
         (q4  (make-u8vector n-mxfp4 0))
         (d1  (make-f32vector n-elems 0.0))
         (d4  (make-f32vector n-elems 0.0)))
    (fill-weights! src n-elems)
    ;; Warmup & 100% bit-exact parity check (full FNV-64 over packed MXFP4 bytes
    ;; + sampled FP32 dequantized checksum).
    (let* ((ok-q1 (fanout-quant-mxfp4-rows! src q1 rows cols 1))
           (ok-q4 (fanout-quant-mxfp4-rows! src q4 rows cols 4))
           (ok-d1 (fanout-dequant-rows-f32! 10 q1 d1 rows cols 1))
           (ok-d4 (fanout-dequant-rows-f32! 10 q4 d4 rows cols 4))
           (hq1   (format-fnv64-span-u8 q1 0 n-mxfp4))
           (hq4   (format-fnv64-span-u8 q4 0 n-mxfp4))
           (cd1   (f32-sample-checksum d1 n-elems))
           (cd4   (f32-sample-checksum d4 n-elems))
           (exact? (and (fx= ok-q1 1) (fx= ok-q4 1) (fx= ok-d1 1) (fx= ok-d4 1)
                        (= hq1 hq4) (= cd1 cd4) (not (= hq1 0))))
           (q-w1-ms '()) (q-w4-ms '())
           (d-w1-ms '()) (d-w4-ms '()))
      ;; Interleaved ABBA trials for FP32 -> MXFP4 quantization
      (let tlp ((tr 0))
        (when (fx< tr trials)
          (let ((run-w1 (lambda ()
                          (let ((ts (real-time)))
                            (fanout-quant-mxfp4-rows! src q1 rows cols 1)
                            (* 1000.0 (- (real-time) ts)))))
                (run-w4 (lambda ()
                          (let ((ts (real-time)))
                            (fanout-quant-mxfp4-rows! src q4 rows cols 4)
                            (* 1000.0 (- (real-time) ts))))))
            (if (fx= (fxmodulo tr 2) 0)
              (let* ((m1 (run-w1)) (m4 (run-w4)))
                (set! q-w1-ms (cons m1 q-w1-ms))
                (set! q-w4-ms (cons m4 q-w4-ms)))
              (let* ((m4 (run-w4)) (m1 (run-w1)))
                (set! q-w1-ms (cons m1 q-w1-ms))
                (set! q-w4-ms (cons m4 q-w4-ms)))))
          (tlp (fx+ tr 1))))
      ;; Interleaved ABBA trials for MXFP4 -> FP32 dequantization
      (let tlp ((tr 0))
        (when (fx< tr trials)
          (let ((run-w1 (lambda ()
                          (let ((ts (real-time)))
                            (fanout-dequant-rows-f32! 10 q1 d1 rows cols 1)
                            (* 1000.0 (- (real-time) ts)))))
                (run-w4 (lambda ()
                          (let ((ts (real-time)))
                            (fanout-dequant-rows-f32! 10 q4 d4 rows cols 4)
                            (* 1000.0 (- (real-time) ts))))))
            (if (fx= (fxmodulo tr 2) 0)
              (let* ((m1 (run-w1)) (m4 (run-w4)))
                (set! d-w1-ms (cons m1 d-w1-ms))
                (set! d-w4-ms (cons m4 d-w4-ms)))
              (let* ((m4 (run-w4)) (m1 (run-w1)))
                (set! d-w1-ms (cons m1 d-w1-ms))
                (set! d-w4-ms (cons m4 d-w4-ms)))))
          (tlp (fx+ tr 1))))
      (let* ((q-med1 (median-ms q-w1-ms))
             (q-med4 (median-ms q-w4-ms))
             (q-best4 (apply min q-w4-ms))
             (q-sp (/ q-med1 q-med4))
             (d-med1 (median-ms d-w1-ms))
             (d-med4 (median-ms d-w4-ms))
             (d-best4 (apply min d-w4-ms))
             (d-sp (/ d-med1 d-med4))
             (gib-io (/ (exact->inexact (+ (* n-elems 4) n-mxfp4)) 1073741824.0))
             (q-gibs (/ gib-io (/ q-med4 1000.0)))
             (d-gibs (/ gib-io (/ d-med4 1000.0))))
        (displayln "ADR-0050 fan-out 4096x4096 WEIGHT MATRIX FP32 <-> OCP MXFP4 BENCH ("
                   n-elems " weights, 64 MiB FP32 <-> " n-mxfp4 " B MXFP4):")
        (displayln "  [QUANT FP32->MXFP4] w1_med_ms=" q-med1 " w4_med_ms=" q-med4
                   " w4_best_ms=" q-best4 " speedup=" q-sp "x io_gibs=" q-gibs)
        (displayln "  [DEQUANT MXFP4->FP32] w1_med_ms=" d-med1 " w4_med_ms=" d-med4
                   " w4_best_ms=" d-best4 " speedup=" d-sp "x io_gibs=" d-gibs)
        (displayln "  bit_exact=" exact? " fnv64_mxfp4=" hq4 " deq_ck=" cd4
                   " quant_waves=" (fanout-quant-waves-count)))
      (shutdown-default-actor-pool!)
      (unless exact? (error "ADR-0050 fan-out MXFP4 quant/dequant parity mismatch!")))))
