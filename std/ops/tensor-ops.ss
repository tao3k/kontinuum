;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; High-Performance Zero-FFI Typed `f32vector` Tensor Operators, Compile-Time
;;; Fused Unboxed Kernels & Open CLOS-MOP Multi-Dispatch Operator Prototypes
;;; (`std/ops/tensor-ops.ss`).
;;;
;;; Formal Feature Name:        'tensor-ops
;;; Formal Implementation Name: 'macro-fused-unboxed-f32-and-clos-multidispatch-tensor-ops
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports.
;;;   - Uses `define-f32-fold-kernel` and `define-f32-zip-map-kernel!` from
;;;     `fusion-syntax.ss` to emit zero-closure unboxed FP64-accumulated loops.
;;;   - Open 2-argument CLOS-MOP multi-dispatch `(tensor-op-apply op dtype args)`
;;;     over `(TensorOpProto., DTypeProto.)` so new quantization / numeric dtypes
;;;     extend operators cleanly via `.defmethod` without touching `Std.Ops`.

(import (only-in :clan/poo/object .def .@)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        "../types/objects.ss"
        "../contracts/objects.ss"
        "fusion-syntax.ss")

(export
  ;; Core Zero-Alloc Unboxed FP32/FP64 Kernels
  dot-f32
  l2-norm-sq-f32
  axpy-f32!
  scaled-add-f32!
  argmax-f32
  rmsnorm-f32!
  rmsnorm-rows-f32!
  rmsnorm-rows-f32
  rmsnorm-unit-f32!
  rmsnorm-unit-rows-f32!
  silu-f64
  swiglu-f32!
  softmax-f32!
  rope-neox-f32!
  matvec-rows-f32!
  matvec-f32!

  ;; Open POO Tensor Operator Prototypes & Multi-Dispatch CLOS Generics
  TensorOpProto.
  DotOp.
  AxpyOp.
  RmsNormOp.
  SwiGluOp.
  SoftmaxOp.
  MatVecOp.
  tensor-op-flops tensor-op-flops$clos-generic
  tensor-op-apply tensor-op-apply$clos-generic

  ;; Canonical Engine Prototype
  TensorOps.)

;; ============================================================================
;; 1. Compile-Time Macro-Fused Unboxed Numerical Kernels
;; ============================================================================

;; FP64-accumulated dot product over `a[a-off ..)` and `b[b-off ..)`.
(define-f32-fold-kernel (dot-f32 (a a-off) (b b-off) n)
  0.0 (acc va vb)
  (##fl+ acc (##fl* va vb)))

;; FP64-accumulated squared L2 norm over `a[a-off ..)`.
(define-f32-fold-kernel (l2-norm-sq-f32 (a a-off) (b b-off) n)
  0.0 (acc va _vb)
  (##fl+ acc (##fl* va va)))

(def (silu-f64 (v : :flonum)) => :flonum
  (fl/ v (fl+ 1.0 (flexp (fl- 0.0 v)))))

;; Fused SwiGLU: `out[i] = silu(gate[i]) * up[i]`.
(define-f32-zip-map-kernel! (swiglu-f32! (gate g-off) (up u-off) (out out-off) n)
  (vg vu)
  (##fl* (silu-f64 vg) vu))

;; Fused linear combination: `out[i] = alpha * a[i] + beta * b[i]`.
(define-f32-zip-map-kernel! (scaled-add-f32! (a a-off) (b b-off) (out out-off) n
                                             (alpha : :flonum) (beta : :flonum))
  (va vb)
  (##fl+ (##fl* alpha va) (##fl* beta vb)))

;; In-place `y[y-off + i] += alpha * x[x-off + i]`.
(def (axpy-f32! (alpha : :flonum)
                (x : :f32vector) (x-off : :fixnum)
                (y : :f32vector) (y-off : :fixnum)
                (n : :fixnum)) => :void
  (let lp ((i 0))
    (when (##fx< i n)
      (let ((yi (##fx+ y-off i)))
        (##f32vector-set! y yi
                          (##fl+ (##f32vector-ref y yi)
                                 (##fl* alpha (##f32vector-ref x (##fx+ x-off i))))))
      (lp (##fx+ i 1))))
  (void))

;; Deterministic finite smallest-index argmax over `x[off .. off + n)` (`-1` if none finite).
(def (argmax-f32 (x : :f32vector) (off : :fixnum) (n : :fixnum)) => :fixnum
  (let lp ((i 0) (best-idx -1) (best-val -inf.0))
    (if (##fx>= i n)
      best-idx
      (let ((v (##f32vector-ref x (##fx+ off i))))
        (if (and (finite? v) (or (##fx< best-idx 0) (##fl> v best-val)))
          (lp (##fx+ i 1) i v)
          (lp (##fx+ i 1) best-idx best-val))))))

;; In-place / out-of-place RMSNorm: `out[i] = x[i] * inv_rms * w[i]`.
(def (rmsnorm-f32! (x : :f32vector) (x-off : :fixnum)
                   (w : :f32vector) (w-off : :fixnum)
                   (out : :f32vector) (out-off : :fixnum)
                   (n : :fixnum) (eps : :flonum := 1e-5)) => :void
  (when (fx> n 0)
    (let* ((ss      (l2-norm-sq-f32 x x-off x x-off n))
           (inv-rms (fl/ 1.0 (flsqrt (fl+ (fl/ ss (exact->inexact n)) eps)))))
      (let lp ((i 0))
        (when (##fx< i n)
          (##f32vector-set! out (##fx+ out-off i)
                            (##fl* (##fl* (##f32vector-ref x (##fx+ x-off i)) inv-rms)
                                   (##f32vector-ref w (##fx+ w-off i))))
          (lp (##fx+ i 1))))))
  (void))

;; Batched row-wise RMSNorm over `rows` contiguous rows of width `dim` via `rmsnorm-f32!`.
(def (rmsnorm-rows-f32! (x : :f32vector) (w : :f32vector) (out : :f32vector)
                        (rows : :fixnum) (dim : :fixnum) (eps : :flonum := 1e-5)) => :void
  (let blp ((b 0))
    (when (##fx< b rows)
      (let ((base (##fx* b dim)))
        (rmsnorm-f32! x base w 0 out base dim eps))
      (blp (##fx+ b 1))))
  (void))

(def (rmsnorm-rows-f32 (x : :f32vector) (w : :f32vector)
                       (rows : :fixnum) (dim : :fixnum) (eps : :flonum := 1e-5)) => :f32vector
  (let ((out (make-f32vector (fx* rows dim) 0.0)))
    (rmsnorm-rows-f32! x w out rows dim eps)
    out))

;; Unit-weight RMSNorm (`w = 1.0`): `out[i] = x[i] / sqrt(mean(x^2) + eps)`.
(def (rmsnorm-unit-f32! (x : :f32vector) (x-off : :fixnum)
                        (out : :f32vector) (out-off : :fixnum)
                        (n : :fixnum) (eps : :flonum := 1e-6)) => :void
  (when (fx> n 0)
    (let* ((ss      (l2-norm-sq-f32 x x-off x x-off n))
           (inv-rms (fl/ 1.0 (flsqrt (fl+ (fl/ ss (exact->inexact n)) eps)))))
      (let lp ((i 0))
        (when (##fx< i n)
          (##f32vector-set! out (##fx+ out-off i)
                            (##fl* (##f32vector-ref x (##fx+ x-off i)) inv-rms))
          (lp (##fx+ i 1))))))
  (void))

;; Batched unit-weight row-wise RMSNorm over `rows` contiguous rows of width `dim`.
(def (rmsnorm-unit-rows-f32! (x : :f32vector) (out : :f32vector)
                             (rows : :fixnum) (dim : :fixnum) (eps : :flonum := 1e-6)) => :void
  (let blp ((b 0))
    (when (##fx< b rows)
      (let ((base (##fx* b dim)))
        (rmsnorm-unit-f32! x base out base dim eps))
      (blp (##fx+ b 1))))
  (void))

;; Numerically stable Softmax over `x[x-off .. x-off + n)` -> `out[out-off .. out-off + n)`.
(def (softmax-f32! (x : :f32vector) (x-off : :fixnum)
                   (out : :f32vector) (out-off : :fixnum)
                   (n : :fixnum)) => :void
  (when (fx> n 0)
    (let ((mx (let lp ((i 1) (m (##f32vector-ref x x-off)))
                (if (##fx>= i n) m
                  (let ((v (##f32vector-ref x (##fx+ x-off i))))
                    (lp (##fx+ i 1) (if (##fl> v m) v m)))))))
      (let ((sum (let lp ((i 0) (s 0.0))
                   (if (##fx>= i n) s
                     (let ((e (flexp (##fl- (##f32vector-ref x (##fx+ x-off i)) mx))))
                       (##f32vector-set! out (##fx+ out-off i) e)
                       (lp (##fx+ i 1) (##fl+ s e)))))))
        (when (fl> sum 0.0)
          (let ((inv (fl/ 1.0 sum)))
            (let lp ((i 0))
              (when (##fx< i n)
                (let ((oi (##fx+ out-off i)))
                  (##f32vector-set! out oi (##fl* (##f32vector-ref out oi) inv)))
                (lp (##fx+ i 1)))))))))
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
      (when (##fx< i half)
        (let* ((freq (fl/ 1.0 (flexpt theta (fl/ (exact->inexact (##fx* 2 i)) fdim))))
               (ang  (fl* fpos freq))
               (c    (flcos ang))
               (s    (flsin ang))
               (x0   (##f32vector-ref x (##fx+ x-off i)))
               (x1   (##f32vector-ref x (##fx+ x-off (##fx+ i half)))))
          (##f32vector-set! out (##fx+ out-off i) (##fl- (##fl* x0 c) (##fl* x1 s)))
          (##f32vector-set! out (##fx+ out-off (##fx+ i half)) (##fl+ (##fl* x0 s) (##fl* x1 c))))
        (lp (##fx+ i 1)))))
  (void))

;; Row-range FP32 matrix-vector multiply `out[lo .. hi) = W[lo .. hi, 0 .. cols) * x[0 .. cols)`.
(def (matvec-rows-f32! (w : :f32vector) (x : :f32vector) (out : :f32vector)
                       (cols : :fixnum) (row-lo : :fixnum) (row-hi : :fixnum)) => :void
  (let rlp ((r row-lo))
    (when (##fx< r row-hi)
      (##f32vector-set! out r (dot-f32 w (##fx* r cols) x 0 cols))
      (rlp (##fx+ r 1))))
  (void))

(def (matvec-f32! (w : :f32vector) (x : :f32vector) (out : :f32vector)
                  (rows : :fixnum) (cols : :fixnum)) => :void
  (matvec-rows-f32! w x out cols 0 rows))

;; ============================================================================
;; 2. Open POO Tensor Operator Prototypes & 2-Arg CLOS Multi-Dispatch Generics
;; ============================================================================

(.def (TensorOpProto. self [ContractProtocolMixin.])
  feature-name: 'tensor-op-prototype
  implementation-name: 'open-clos-multidispatch-tensor-op
  zero-ulp-exact?: #t
  op-name: 'identity)

(.def (DotOp.     self [TensorOpProto.]) op-name: 'dot)
(.def (AxpyOp.    self [TensorOpProto.]) op-name: 'axpy)
(.def (RmsNormOp. self [TensorOpProto.]) op-name: 'rmsnorm)
(.def (SwiGluOp.  self [TensorOpProto.]) op-name: 'swiglu)
(.def (SoftmaxOp. self [TensorOpProto.]) op-name: 'softmax)
(.def (MatVecOp.  self [TensorOpProto.]) op-name: 'matvec)

(.defgeneric tensor-op-flops (op dim))
(.defgeneric tensor-op-apply (op dtype args))

(.defmethod (tensor-op-flops (op (prototype TensorOpProto.)) dim) (fxmax 0 dim))
(.defmethod (tensor-op-flops (op (prototype DotOp.)) dim)         (fx* 2 (fxmax 0 dim)))
(.defmethod (tensor-op-flops (op (prototype AxpyOp.)) dim)        (fx* 2 (fxmax 0 dim)))
(.defmethod (tensor-op-flops (op (prototype RmsNormOp.)) dim)     (fx* 4 (fxmax 0 dim)))
(.defmethod (tensor-op-flops (op (prototype SwiGluOp.)) dim)      (fx* 5 (fxmax 0 dim)))
(.defmethod (tensor-op-flops (op (prototype SoftmaxOp.)) dim)     (fx* 4 (fxmax 0 dim)))
(.defmethod (tensor-op-flops (op (prototype MatVecOp.)) dims)
  (if (pair? dims) (fx* 2 (fx* (car dims) (cdr dims))) (fx* 2 (fxmax 0 dims))))

;; 2-arg CLOS multi-dispatch `(TensorOpProto., F32DType.)`:
(.defmethod (tensor-op-apply (op (prototype DotOp.)) (dt (prototype F32DType.)) args)
  (apply dot-f32 args))

(.defmethod (tensor-op-apply (op (prototype AxpyOp.)) (dt (prototype F32DType.)) args)
  (apply axpy-f32! args))

(.defmethod (tensor-op-apply (op (prototype RmsNormOp.)) (dt (prototype F32DType.)) args)
  (apply rmsnorm-f32! args))

(.defmethod (tensor-op-apply (op (prototype SwiGluOp.)) (dt (prototype F32DType.)) args)
  (apply swiglu-f32! args))

(.defmethod (tensor-op-apply (op (prototype SoftmaxOp.)) (dt (prototype F32DType.)) args)
  (apply softmax-f32! args))

(.defmethod (tensor-op-apply (op (prototype MatVecOp.)) (dt (prototype F32DType.)) args)
  (apply matvec-f32! args))

;; ============================================================================
;; 3. Declarative POO Engine Prototype (`define-poo-engine`, Zero Self-Shadowing)
;; ============================================================================

(define-poo-engine TensorOps. (AlgorithmEngineBase.)
  (feature: 'tensor-ops)
  (implementation: 'macro-fused-unboxed-f32-and-clos-multidispatch-tensor-ops)
  (capabilities: '(unboxed-f32-fusion clos-multidispatch-ops fp64-exact-dot))
  (bindings:
    dot-f32
    l2-norm-sq-f32
    axpy-f32!
    scaled-add-f32!
    argmax-f32
    rmsnorm-f32!
    rmsnorm-rows-f32!
    rmsnorm-rows-f32
    rmsnorm-unit-f32!
    rmsnorm-unit-rows-f32!
    silu-f64
    swiglu-f32!
    softmax-f32!
    rope-neox-f32!
    matvec-rows-f32!
    matvec-f32!)
  (slots:
    apply-op: (lambda (op dt args) (tensor-op-apply op dt args))
    op-flops: (lambda (op dim) (tensor-op-flops op dim))))
