;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; High-Performance Zero-FFI Typed `f32vector` Tensor & Vector Operator Primitives
;;; (`std/ops/tensor-ops.ss`, ADR-0187 Wave-8).
;;;
;;; Zero-allocation in-place pure Gambit/Gerbil Scheme numerical kernels using
;;; unboxed `fl+`/`fl*`/`fl/`/`flexp`/`flsqrt`/`flcos`/`flsin` arithmetic over
;;; `f32vector` slices, designed for direct single-thread reuse AND lock-free
;;; True-SMP row-range fan-out (`matvec-rows-f32!`) via `std/algorithms/smp-parallel`.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.))

(export dot-f32
        axpy-f32!
        argmax-f32
        rmsnorm-f32!
        silu-f64
        swiglu-f32!
        softmax-f32!
        rope-neox-f32!
        matvec-rows-f32!
        matvec-f32!
        TensorOps.)

;; Dot product over `a[a-off .. a-off + n)` and `b[b-off .. b-off + n)` in FP64 accumulator.
(def (dot-f32 (a : :f32vector) (a-off : :fixnum)
              (b : :f32vector) (b-off : :fixnum)
              (n : :fixnum)) => :flonum
  (let lp ((i 0) (acc 0.0))
    (if (fx>= i n)
      acc
      (lp (fx+ i 1)
          (fl+ acc (fl* (f32vector-ref a (fx+ a-off i))
                        (f32vector-ref b (fx+ b-off i))))))))

;; In-place `y[y-off + i] += alpha * x[x-off + i]`.
(def (axpy-f32! (alpha : :flonum)
                (x : :f32vector) (x-off : :fixnum)
                (y : :f32vector) (y-off : :fixnum)
                (n : :fixnum)) => :void
  (let lp ((i 0))
    (when (fx< i n)
      (let ((yi (fx+ y-off i)))
        (f32vector-set! y yi (fl+ (f32vector-ref y yi)
                                  (fl* alpha (f32vector-ref x (fx+ x-off i))))))
      (lp (fx+ i 1))))
  (void))

;; Deterministic finite smallest-index argmax over `x[off .. off + n)` (`-1` if none finite).
(def (argmax-f32 (x : :f32vector) (off : :fixnum) (n : :fixnum)) => :fixnum
  (let lp ((i 0) (best-idx -1) (best-val -inf.0))
    (if (fx>= i n)
      best-idx
      (let ((v (f32vector-ref x (fx+ off i))))
        (if (and (finite? v) (or (fx< best-idx 0) (fl> v best-val)))
          (lp (fx+ i 1) i v)
          (lp (fx+ i 1) best-idx best-val))))))

;; In-place / out-of-place RMSNorm: `out[i] = x[i] * inv_rms * w[i]`.
(def (rmsnorm-f32! (x : :f32vector) (x-off : :fixnum)
                   (w : :f32vector) (w-off : :fixnum)
                   (out : :f32vector) (out-off : :fixnum)
                   (n : :fixnum) (eps : :flonum := 1e-5)) => :void
  (when (fx> n 0)
    (let* ((ss (let lp ((i 0) (acc 0.0))
                 (if (fx>= i n) acc
                   (let ((v (f32vector-ref x (fx+ x-off i))))
                     (lp (fx+ i 1) (fl+ acc (fl* v v)))))))
           (inv-rms (fl/ 1.0 (flsqrt (fl+ (fl/ ss (exact->inexact n)) eps)))))
      (let lp ((i 0))
        (when (fx< i n)
          (f32vector-set! out (fx+ out-off i)
                          (fl* (fl* (f32vector-ref x (fx+ x-off i)) inv-rms)
                               (f32vector-ref w (fx+ w-off i))))
          (lp (fx+ i 1))))))
  (void))

(def (silu-f64 (v : :flonum)) => :flonum
  (fl/ v (fl+ 1.0 (flexp (fl- 0.0 v)))))

;; SwiGLU: `out[i] = silu(gate[i]) * up[i]`.
(def (swiglu-f32! (gate : :f32vector) (g-off : :fixnum)
                  (up : :f32vector) (u-off : :fixnum)
                  (out : :f32vector) (out-off : :fixnum)
                  (n : :fixnum)) => :void
  (let lp ((i 0))
    (when (fx< i n)
      (f32vector-set! out (fx+ out-off i)
                      (fl* (silu-f64 (f32vector-ref gate (fx+ g-off i)))
                           (f32vector-ref up (fx+ u-off i))))
      (lp (fx+ i 1))))
  (void))

;; Numerically stable Softmax over `x[x-off .. x-off + n)` -> `out[out-off .. out-off + n)`.
(def (softmax-f32! (x : :f32vector) (x-off : :fixnum)
                   (out : :f32vector) (out-off : :fixnum)
                   (n : :fixnum)) => :void
  (when (fx> n 0)
    (let ((mx (let lp ((i 1) (m (f32vector-ref x x-off)))
                (if (fx>= i n) m
                  (let ((v (f32vector-ref x (fx+ x-off i))))
                    (lp (fx+ i 1) (if (fl> v m) v m)))))))
      (let ((sum (let lp ((i 0) (s 0.0))
                   (if (fx>= i n) s
                     (let ((e (flexp (fl- (f32vector-ref x (fx+ x-off i)) mx))))
                       (f32vector-set! out (fx+ out-off i) e)
                       (lp (fx+ i 1) (fl+ s e)))))))
        (when (fl> sum 0.0)
          (let ((inv (fl/ 1.0 sum)))
            (let lp ((i 0))
              (when (fx< i n)
                (let ((oi (fx+ out-off i)))
                  (f32vector-set! out oi (fl* (f32vector-ref out oi) inv)))
                (lp (fx+ i 1)))))))))
  (void))

;; GPT-NeoX half-split RoPE in-place/out-of-place on `head-dim` slice at `pos`.
(def (rope-neox-f32! (x : :f32vector) (x-off : :fixnum)
                     (out : :f32vector) (out-off : :fixnum)
                     (head-dim : :fixnum) (pos : :fixnum)
                     (theta : :flonum := 10000.0)) => :void
  (let ((half (fxarithmetic-shift head-dim -1))
        (fpos (exact->inexact pos))
        (fdim (exact->inexact head-dim)))
    (let lp ((i 0))
      (when (fx< i half)
        (let* ((freq (fl/ 1.0 (flexpt theta (fl/ (exact->inexact (fx* 2 i)) fdim))))
               (ang  (fl* fpos freq))
               (c    (flcos ang))
               (s    (flsin ang))
               (x0   (f32vector-ref x (fx+ x-off i)))
               (x1   (f32vector-ref x (fx+ x-off (fx+ i half)))))
          (f32vector-set! out (fx+ out-off i) (fl- (fl* x0 c) (fl* x1 s)))
          (f32vector-set! out (fx+ out-off (fx+ i half)) (fl+ (fl* x0 s) (fl* x1 c))))
        (lp (fx+ i 1)))))
  (void))

;; Row-range FP32 matrix-vector multiply `out[lo .. hi) = W[lo .. hi, 0 .. cols) * x[0 .. cols)`.
;; Directly composable with `smp-parallel-pool-for-each-range!` for lock-free multi-core scaling!
(def (matvec-rows-f32! (w : :f32vector) (x : :f32vector) (out : :f32vector)
                       (cols : :fixnum) (row-lo : :fixnum) (row-hi : :fixnum)) => :void
  (let rlp ((r row-lo))
    (when (fx< r row-hi)
      (f32vector-set! out r (dot-f32 w (fx* r cols) x 0 cols))
      (rlp (fx+ r 1))))
  (void))

(def (matvec-f32! (w : :f32vector) (x : :f32vector) (out : :f32vector)
                  (rows : :fixnum) (cols : :fixnum)) => :void
  (matvec-rows-f32! w x out cols 0 rows))

;; ============================================================================
;; POO Prototype (Zero Slot Self-Shadowing)
;; ============================================================================

(def %to-dot dot-f32)
(def %to-axpy! axpy-f32!)
(def %to-argmax argmax-f32)
(def %to-rmsnorm! rmsnorm-f32!)
(def %to-silu silu-f64)
(def %to-swiglu! swiglu-f32!)
(def %to-softmax! softmax-f32!)
(def %to-rope-neox! rope-neox-f32!)
(def %to-matvec-rows! matvec-rows-f32!)
(def %to-matvec! matvec-f32!)

(.def (TensorOps. self [AlgorithmEngineBase.])
  feature-name: 'tensor-ops
  dot-f32: %to-dot
  axpy-f32!: %to-axpy!
  argmax-f32: %to-argmax
  rmsnorm-f32!: %to-rmsnorm!
  silu-f64: %to-silu
  swiglu-f32!: %to-swiglu!
  softmax-f32!: %to-softmax!
  rope-neox-f32!: %to-rope-neox!
  matvec-rows-f32!: %to-matvec-rows!
  matvec-f32!: %to-matvec!)
