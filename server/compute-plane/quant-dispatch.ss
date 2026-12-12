;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Modular POO-lowered AOT Persistent-Pool Actor-Fanout Multi-Row Quantization &
;;; Dequantization Kernels (ADR-0050 / ADR-0188 Wave-9).
;;;
;;; Dispatches disjoint row slices `[lo, hi)` across the persistent zero-alloc
;;; Gambit-Multicore worker pool (`runtime/concurrency/features/actor-worker-pool/pool.ss`) directly into
;;; zero-FFI `QuantCodecEngine.` (`std/algorithms/quant-codecs.ss`), ensuring
;;; 100% bit-exact parity across `W=1` and `W>=2` with ZERO C FFI.
;;;
;;; Strictly Typed AOT module compiling identically
;;; into Yuanxu test suites AND AOT Actor-Fanout `kontinuum-serve` (`gsc -O`).

(import :tao3k/kontinuum/runtime/emmu-kv/dtype-cluster-sampler
        :tao3k/kontinuum/runtime/concurrency/atomic
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        (only-in :tao3k/kontinuum/std/algorithms/quant-codecs
                 quant-mxfp4-rows-f32!
                 dequant-rows-f32!))

(export fanout-quant-mxfp4-rows!
        fanout-dequant-rows-f32!
        fanout-quant-waves-count)

(def *fanout-quant-waves* (make-fx-counter 0))

(def (fanout-quant-waves-count) => :fixnum
  (fx-counter-ref *fanout-quant-waves*))

;; Persistent-pool Gambit-Multicore multi-row FP32 -> OCP MXFP4 weight quantizer.
;; `src-f32` holds `rows * cols` FP32 weights (`cols % 32 == 0`); `dst-u8` holds
;; `rows * (cols / 32) * 17` packed MXFP4 bytes. Returns `1` on success, `0` on
;; fail-closed rejection (invalid dims, short buffers, or kernel rejection).
(def (fanout-quant-mxfp4-rows! (src-f32 : :f32vector)
                                     (dst-u8 : :u8vector)
                                     (rows : :fixnum)
                                     (cols : :fixnum)
                                     (workers : :fixnum := -1)) => :fixnum
  (if (or (fx<= rows 0)
          (fx<= cols 0)
          (not (fx= (fxand cols 31) 0)))
    0
    (let* ((need-f32 (* rows cols))
           (need-u8  (* rows (fxquotient cols 32) 17)))
      (if (or (< (f32vector-length src-f32) need-f32)
              (< (u8vector-length dst-u8) need-u8))
        0
        (let* ((eff-w  (if (fx> workers 0) workers (actor-exec-pool-workers)))
               (ok-flag (make-fx-counter 1))
               (ran-p? (if (>= need-f32 65536)
                         (actor-exec-parallel-range!
                           'quant rows
                           (lambda (_tid _sbuf lo hi)
                             (when (fx< lo hi)
                               (when (fx= (quant-mxfp4-rows-f32! src-f32 dst-u8 lo hi cols) 0)
                                 (fx-counter-set! ok-flag 0))))
                           8 eff-w)
                         (begin
                           (when (fx= (quant-mxfp4-rows-f32! src-f32 dst-u8 0 rows cols) 0)
                             (fx-counter-set! ok-flag 0))
                           #f))))
          (when ran-p? (fx-counter-add! *fanout-quant-waves* 1))
          (fx-counter-ref ok-flag))))))

;; Persistent-pool Gambit-Multicore multi-row universal dtype -> FP32 dequantizer.
;; Supports all row-contiguous Kontinuum dtypes (`F32`, `F16`, `BF16`,
;; `FP8_E4M3`, `FP8_E5M2`, `Q8_0`, `Q4_K_M`, `Q6_K`, `MXFP4`, `PTQ1_0`) and
;; rejects `AWQ_INT4` (9) and matrix split-SoA `Q4_0` (2) fail-closed (`0`).
(def (fanout-dequant-rows-f32! (dtype-int : :fixnum)
                                     (src-u8 : :u8vector)
                                     (dst-f32 : :f32vector)
                                     (rows : :fixnum)
                                     (cols : :fixnum)
                                     (workers : :fixnum := -1)) => :fixnum
  (if (or (fx<= rows 0)
          (fx<= cols 0)
          (fx< dtype-int 0)
          (fx>= dtype-int 12)
          (fx= dtype-int 2)
          (fx= dtype-int 9))
    0
    (let* ((need-u8  (dtype-matrix-bytes dtype-int rows cols))
           (need-f32 (* rows cols)))
      (if (or (= need-u8 0)
              (< (u8vector-length src-u8) need-u8)
              (< (f32vector-length dst-f32) need-f32))
        0
        (let* ((eff-w  (if (fx> workers 0) workers (actor-exec-pool-workers)))
               (ok-flag (make-fx-counter 1))
               (ran-p? (if (>= need-f32 65536)
                         (actor-exec-parallel-range!
                           'quant rows
                           (lambda (_tid _sbuf lo hi)
                             (when (fx< lo hi)
                               (when (fx= (dequant-rows-f32! dtype-int src-u8 dst-f32 lo hi cols) 0)
                                 (fx-counter-set! ok-flag 0))))
                           8 eff-w)
                         (begin
                           (when (fx= (dequant-rows-f32! dtype-int src-u8 dst-f32 0 rows cols) 0)
                             (fx-counter-set! ok-flag 0))
                           #f))))
          (when ran-p? (fx-counter-add! *fanout-quant-waves* 1))
          (fx-counter-ref ok-flag))))))
