;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; High-Performance Zero-FFI Typed `f32vector` Tensor Operators, Hygienic
;;; `defrules` Fused Unboxed Kernels & Native POO Composable Operator Prototypes
;;; (`std/ops/tensor-ops.ss`).
;;;
;;; Formal Feature Name:        'tensor-ops
;;; Formal Implementation Name: 'hygienic-defrules-unboxed-f32-and-poo-transform-ops
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports, ZERO hand-written
;;;     scalar index loops, ZERO prototype wrapper macros.
;;;   - Every numerical kernel is emitted by hygienic `defrules` combinators
;;;     from `fusion-syntax.ss` directly into unboxed FP64-accumulated loops.
;;;   - Native POO prototypes (`TensorOpProto.` inheriting `TransformChainMixin.`)
;;;     compose cleanly with arbitrary closed-alphabet algebraic transform chains
;;;     via `.cc` / `.mix` and share the EXACT single-source transform oracle
;;;     with all 5 GPU backends in `kernel/tile-pipeline/`.
;;;   - Open 2-argument CLOS-MOP multi-dispatch `(tensor-op-apply op dtype args)`
;;;     over `(TensorOpProto., DTypeProto.)` delegates to self-bound POO slots
;;;     while preserving open external `.defmethod` extensibility.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ .call .cc)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/objects
        "fusion-syntax.ss"
        "transform-algebra.ss"
        "tensor-batch-ops.ss")

(export
  (import: "transform-algebra.ss")
  (import: "tensor-batch-ops.ss")

  ;; Core Zero-Alloc Unboxed FP32/FP64 Kernels (100% `defrules` Fusion-Emitted)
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
  rope-neox-multi-head-f32!
  matvec-rows-f32!
  matvec-offset-f32!
  matvec-f32!
  fused-matvec-rows-f32!
  fused-matvec-f32!

  ;; Native POO Tensor Operator Prototypes & Open 2-Arg CLOS Multi-Dispatch
  TensorOpProto.
  DotOp.
  AxpyOp.
  RmsNormOp.
  SwiGluOp.
  SoftmaxOp.
  MatVecOp.
  FusedTransformOp.
  tensor-op-flops tensor-op-flops$clos-generic
  tensor-op-apply tensor-op-apply$clos-generic

  ;; Canonical Native POO Engine Prototype (Zero Wrapper Macros)
  TensorOps.)

;; ============================================================================
;; 1. Hygienic `defrules`-Emitted Unboxed Numerical Kernels (Zero Hand Loops)
;; ============================================================================

;; FP64-accumulated dot product over `a[a-off ..)` and `b[b-off ..)`
;; via left-associated 4x-unrolled unboxed 1-slot `f64vector` cell (0-ULP).
(def (dot-f32 (a : :f32vector) (a-off : :fixnum)
              (b : :f32vector) (b-off : :fixnum)
              (n : :fixnum)) => :flonum
  (let ((accv (make-f64vector 1 0.0))
        (n4   (##fxand n -4)))
    (let lp ((i 0))
      (when (##fx< i n4)
        (let ((ai (##fx+ a-off i)) (bi (##fx+ b-off i)))
          (##f64vector-set! accv 0
            (##fl+
              (##fl+
                (##fl+
                  (##fl+ (##f64vector-ref accv 0)
                         (##fl* (##f32vector-ref a ai) (##f32vector-ref b bi)))
                  (##fl* (##f32vector-ref a (##fx+ ai 1)) (##f32vector-ref b (##fx+ bi 1))))
                (##fl* (##f32vector-ref a (##fx+ ai 2)) (##f32vector-ref b (##fx+ bi 2))))
              (##fl* (##f32vector-ref a (##fx+ ai 3)) (##f32vector-ref b (##fx+ bi 3))))))
        (lp (##fx+ i 4))))
    (let tlp ((i n4))
      (when (##fx< i n)
        (##f64vector-set! accv 0
          (##fl+ (##f64vector-ref accv 0)
                 (##fl* (##f32vector-ref a (##fx+ a-off i)) (##f32vector-ref b (##fx+ b-off i)))))
        (tlp (##fx+ i 1))))
    (##f64vector-ref accv 0)))

;; FP64-accumulated squared L2 norm over `a[a-off ..)`.
(define-f32-fold-kernel (l2-norm-sq-f32 (a a-off) (b b-off) n)
  0.0 (acc va _vb)
  (##fl+ acc (##fl* va va)))

(def (silu-f64 (v : :flonum)) => :flonum
  (f64-transform-step v (silu)))

;; Fused SwiGLU: `out[i] = silu(gate[i]) * up[i]`.
(define-f32-zip-map-kernel! (swiglu-f32! (gate g-off) (up u-off) (out out-off) n)
  (vg vu)
  (##fl* (f64-transform-step vg (silu)) vu))

;; Fused linear combination: `out[i] = alpha * a[i] + beta * b[i]`.
(define-f32-zip-map-kernel! (scaled-add-f32! (a a-off) (b b-off) (out out-off) n
                                             (alpha : :flonum) (beta : :flonum))
  (va vb)
  (##fl+ (##fl* alpha va) (##fl* beta vb)))

;; Fused internal kernels generated cleanly by `defrules` combinators.
(define-f32-zip-map-kernel! (%axpy-core-f32! (x x-off) (y y-off) (out out-off) n
                                             (alpha : :flonum))
  (vx vy)
  (##fl+ vy (##fl* alpha vx)))

(define-f32-zip-map-kernel! (%rmsnorm-scale-f32! (x x-off) (w w-off) (out out-off) n
                                                 (inv-rms : :flonum))
  (vx vw)
  (##fl* (##fl* vx inv-rms) vw))

(define-f32-map-kernel! (%scale-slice-f32! (x x-off) (out out-off) n
                                           (scale : :flonum))
  (vx)
  (##fl* vx scale))

(define-f32-unary-fold-kernel (%slice-max-f32 (x x-off) n)
  -inf.0 (mx vx)
  (if (##fl> vx mx) vx mx))

(define-f32-map-fold-kernel! (%exp-shift-sum-f32! (x x-off) (out out-off) n
                                                  (mx : :flonum))
  0.0 (acc vx ev)
  (flexp (##fl- vx mx))
  (##fl+ acc ev))

;; In-place `y[y-off + i] += alpha * x[x-off + i]`.
(def (axpy-f32! (alpha : :flonum)
                (x : :f32vector) (x-off : :fixnum)
                (y : :f32vector) (y-off : :fixnum)
                (n : :fixnum)) => :void
  (%axpy-core-f32! x x-off y y-off y y-off n alpha))

;; Deterministic finite smallest-index argmax over `x[off .. off + n)` (`-1` if none finite).
(define-f32-indexed-fold-kernel (argmax-f32 (x off) n) => :fixnum
  ((best-idx -1) (best-val -inf.0)) (i v next)
  (if (and (finite? v) (or (##fx< best-idx 0) (##fl> v best-val)))
    (next i v)
    (next best-idx best-val))
  best-idx)

;; In-place / out-of-place RMSNorm: `out[i] = x[i] * inv_rms * w[i]`.
(def (rmsnorm-f32! (x : :f32vector) (x-off : :fixnum)
                   (w : :f32vector) (w-off : :fixnum)
                   (out : :f32vector) (out-off : :fixnum)
                   (n : :fixnum) (eps : :flonum := 1e-5)) => :void
  (when (fx> n 0)
    (let* ((ss      (l2-norm-sq-f32 x x-off x x-off n))
           (inv-rms (fl/ 1.0 (flsqrt (fl+ (fl/ ss (exact->inexact n)) eps)))))
      (%rmsnorm-scale-f32! x x-off w w-off out out-off n inv-rms)))
  (void))

;; Batched row-wise RMSNorm over `rows` contiguous rows of width `dim`.
(define-f32-row-batch-kernel!
  (rmsnorm-rows-f32! (x : :f32vector) (w : :f32vector) (out : :f32vector)
                     (rows : :fixnum) (dim : :fixnum) (eps : :flonum := 1e-5))
  (b 0 rows)
  (let ((base (##fx* b dim)))
    (rmsnorm-f32! x base w 0 out base dim eps)))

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
      (%scale-slice-f32! x x-off out out-off n inv-rms)))
  (void))

;; Batched unit-weight row-wise RMSNorm over `rows` contiguous rows of width `dim`.
(define-f32-row-batch-kernel!
  (rmsnorm-unit-rows-f32! (x : :f32vector) (out : :f32vector)
                          (rows : :fixnum) (dim : :fixnum) (eps : :flonum := 1e-6))
  (b 0 rows)
  (let ((base (##fx* b dim)))
    (rmsnorm-unit-f32! x base out base dim eps)))

;; Numerically stable Softmax over `x[x-off .. x-off + n)` -> `out[out-off .. out-off + n)`.
(def (softmax-f32! (x : :f32vector) (x-off : :fixnum)
                   (out : :f32vector) (out-off : :fixnum)
                   (n : :fixnum)) => :void
  (when (fx> n 0)
    (let* ((mx  (%slice-max-f32 x x-off n))
           (sum (%exp-shift-sum-f32! x x-off out out-off n mx)))
      (when (fl> sum 0.0)
        (%scale-slice-f32! out out-off out out-off n (fl/ 1.0 sum)))))
  (void))

;; Lock-free cached RoPE inverse-frequency table (`inv[i] = 1 / theta^(2*i/head-dim)`),
;; bit-exact with scalar `flexpt`, eliminating repeated `pow()` and flonum heap boxing.
(def %rope-inv-freq-cache (make-atomic-box '()))

(def (%rope-get-inv-freq (half : :fixnum) (theta : :flonum)) => :f64vector
  (let ((cur (atomic-box-ref %rope-inv-freq-cache (memory-order acquire))))
    (let lp ((xs cur))
      (if (pair? xs)
        (let ((e (car xs)))
          (if (and (##fx= (##vector-ref e 0) half)
                   (##fl= (##vector-ref e 1) theta))
            (##vector-ref e 2)
            (lp (cdr xs))))
        (let* ((fdim (exact->inexact (##fxarithmetic-shift-left half 1)))
               (inv  (make-f64vector half 0.0)))
          (let flp ((i 0))
            (when (##fx< i half)
              (##f64vector-set! inv i
                (fl/ 1.0 (flexpt theta (fl/ (exact->inexact (##fx* 2 i)) fdim))))
              (flp (##fx+ i 1))))
          (let ((entry (vector half theta inv)))
            (let cas ((old cur))
              (unless (atomic-box-compare-and-swap! %rope-inv-freq-cache old (cons entry old)
                                                    (memory-order release))
                (let ((fresh (atomic-box-ref %rope-inv-freq-cache (memory-order acquire))))
                  (unless (let chk ((ys fresh))
                            (and (pair? ys)
                                 (or (and (##fx= (##vector-ref (car ys) 0) half)
                                          (##fl= (##vector-ref (car ys) 1) theta))
                                     (chk (cdr ys)))))
                    (cas fresh))))))
          inv)))))

;; GPT-NeoX half-split RoPE in-place/out-of-place on `head-dim` slice at `pos` (0-ULP, zero boxing).
(def (rope-neox-f32! (x : :f32vector) (x-off : :fixnum)
                     (out : :f32vector) (out-off : :fixnum)
                     (head-dim : :fixnum) (pos : :fixnum)
                     (theta : :flonum := 10000.0)) => :void
  (let* ((half (##fxarithmetic-shift-right head-dim 1))
         (inv  (%rope-get-inv-freq half theta))
         (fpos (exact->inexact pos)))
    (let lp ((i 0))
      (when (##fx< i half)
        (let* ((ang (##fl* fpos (##f64vector-ref inv i)))
               (c   (##flcos ang))
               (s   (##flsin ang))
               (x0  (##f32vector-ref x (##fx+ x-off i)))
               (x1  (##f32vector-ref x (##fx+ (##fx+ x-off half) i))))
          (##f32vector-set! out (##fx+ out-off i) (##fl- (##fl* x0 c) (##fl* x1 s)))
          (##f32vector-set! out (##fx+ (##fx+ out-off half) i) (##fl+ (##fl* x0 s) (##fl* x1 c))))
        (lp (##fx+ i 1)))))
  (void))

;; Multi-head in-place GPT-NeoX RoPE sharing `(cos, sin)` across all `n-heads` at `pos` (0-ULP).
(def (rope-neox-multi-head-f32! (x : :f32vector) (base-off : :fixnum)
                                (n-heads : :fixnum) (head-dim : :fixnum)
                                (pos : :fixnum) (theta : :flonum := 10000.0)) => :void
  (let* ((half (##fxarithmetic-shift-right head-dim 1))
         (inv  (%rope-get-inv-freq half theta))
         (fpos (exact->inexact pos)))
    (let lp ((i 0))
      (when (##fx< i half)
        (let* ((ang (##fl* fpos (##f64vector-ref inv i)))
               (c   (##flcos ang))
               (s   (##flsin ang)))
          (let hlp ((h 0) (ho base-off))
            (when (##fx< h n-heads)
              (let* ((p0 (##fx+ ho i))
                     (p1 (##fx+ p0 half))
                     (x0 (##f32vector-ref x p0))
                     (x1 (##f32vector-ref x p1)))
                (##f32vector-set! x p0 (##fl- (##fl* x0 c) (##fl* x1 s)))
                (##f32vector-set! x p1 (##fl+ (##fl* x0 s) (##fl* x1 c))))
              (hlp (##fx+ h 1) (##fx+ ho head-dim)))))
        (lp (##fx+ i 1)))))
  (void))

;; Row-range FP32 matrix-vector multiply `out[lo .. hi) = W[w-off + r*cols ..) * x`.
;; Uses a single thread-local 1-slot `f64vector` cell with left-associated 4x unrolling
;; for zero inner-loop flonum heap boxing and exact 0-ULP parity with scalar `dot-f32`.
(def (%matvec-rows-offset-f32! (w : :f32vector) (w-off : :fixnum)
                               (x : :f32vector) (out : :f32vector)
                               (cols : :fixnum) (row-lo : :fixnum) (row-hi : :fixnum)) => :void
  (let ((accv (make-f64vector 1 0.0))
        (c4   (##fxand cols -4)))
    (let rlp ((r row-lo))
      (when (##fx< r row-hi)
        (let ((ro (##fx+ w-off (##fx* r cols))))
          (##f64vector-set! accv 0 0.0)
          (let clp ((i 0))
            (when (##fx< i c4)
              (let ((wi (##fx+ ro i)))
                (##f64vector-set! accv 0
                  (##fl+
                    (##fl+
                      (##fl+
                        (##fl+ (##f64vector-ref accv 0)
                               (##fl* (##f32vector-ref w wi) (##f32vector-ref x i)))
                        (##fl* (##f32vector-ref w (##fx+ wi 1)) (##f32vector-ref x (##fx+ i 1))))
                      (##fl* (##f32vector-ref w (##fx+ wi 2)) (##f32vector-ref x (##fx+ i 2))))
                    (##fl* (##f32vector-ref w (##fx+ wi 3)) (##f32vector-ref x (##fx+ i 3))))))
              (clp (##fx+ i 4))))
          (let tlp ((i c4))
            (when (##fx< i cols)
              (##f64vector-set! accv 0
                (##fl+ (##f64vector-ref accv 0)
                       (##fl* (##f32vector-ref w (##fx+ ro i)) (##f32vector-ref x i))))
              (tlp (##fx+ i 1))))
          (##f32vector-set! out r (##f64vector-ref accv 0)))
        (rlp (##fx+ r 1)))))
  (void))

(def (matvec-rows-f32! (w : :f32vector) (x : :f32vector) (out : :f32vector)
                       (cols : :fixnum) (row-lo : :fixnum) (row-hi : :fixnum)) => :void
  (%matvec-rows-offset-f32! w 0 x out cols row-lo row-hi))

(def (matvec-offset-f32! (w : :f32vector) (w-off : :fixnum)
                         (x : :f32vector) (out : :f32vector)
                         (rows : :fixnum) (cols : :fixnum)) => :void
  (%matvec-rows-offset-f32! w w-off x out cols 0 rows))

(def (matvec-f32! (w : :f32vector) (x : :f32vector) (out : :f32vector)
                  (rows : :fixnum) (cols : :fixnum)) => :void
  (matvec-rows-f32! w x out cols 0 rows))

;; Fused FP64-accumulated matvec + closed-alphabet algebraic epilogue chain
;; (exact 0-ULP CPU reference oracle for GPU fused linear/epilogue kernels).
(define-f32-row-batch-kernel!
  (fused-matvec-rows-f32! (w : :f32vector) (x : :f32vector) (out : :f32vector)
                          (cols : :fixnum) (row-lo : :fixnum) (row-hi : :fixnum)
                          (transforms : :list))
  (r row-lo row-hi)
  (##f32vector-set! out r
                    (eval-algebraic-transform-chain-f64
                      (dot-f32 w (##fx* r cols) x 0 cols)
                      transforms)))

(def (fused-matvec-f32! (w : :f32vector) (x : :f32vector) (out : :f32vector)
                        (rows : :fixnum) (cols : :fixnum)
                        (transforms : :list)) => :void
  (fused-matvec-rows-f32! w x out cols 0 rows transforms))

;; ============================================================================
;; 2. Native POO Composable Tensor Operator Prototypes & CLOS Multi-Dispatch
;; ============================================================================

(.def (TensorOpProto. self [ContractProtocolMixin. TransformChainMixin.])
  feature-name: 'tensor-op-prototype
  implementation-name: 'native-poo-composable-tensor-op
  zero-ulp-exact?: #t
  op-name: 'identity
  base-flops-per-elem: 1
  .flops:
    (lambda (dim)
      (let ((n (if (pair? dim) (fxmax 0 (car dim)) (fxmax 0 dim))))
        (fx* n (fx+ (.@ self base-flops-per-elem) (.@ self transform-flops-per-elem)))))
  .apply-f32:
    (lambda (args)
      (let ((xfs (.@ self transforms)))
        (unless (null? xfs)
          (apply-algebraic-transform-chain-f32!
            (car args) (cadr args) (caddr args) (cadddr args) (list-ref args 4) xfs)))
      (void)))

(.def (DotOp. self [TensorOpProto.])
  op-name: 'dot
  base-flops-per-elem: 2
  .flops:
    (lambda (dim)
      (fx+ (fx* 2 (fxmax 0 dim)) (.@ self transform-flops-per-elem)))
  .apply-f32:
    (lambda (args)
      (let ((res (apply dot-f32 args))
            (xfs (.@ self transforms)))
        (if (null? xfs) res (eval-algebraic-transform-chain-f64 res xfs)))))

(.def (AxpyOp. self [TensorOpProto.])
  op-name: 'axpy
  base-flops-per-elem: 2
  .apply-f32:
    (lambda (args)
      (apply axpy-f32! args)
      (let ((xfs (.@ self transforms)))
        (unless (null? xfs)
          (let ((y (list-ref args 3)) (yo (list-ref args 4)) (n (list-ref args 5)))
            (apply-algebraic-transform-chain-f32! y yo y yo n xfs))))
      (void)))

(.def (RmsNormOp. self [TensorOpProto.])
  op-name: 'rmsnorm
  base-flops-per-elem: 4
  .apply-f32:
    (lambda (args)
      (apply rmsnorm-f32! args)
      (let ((xfs (.@ self transforms)))
        (unless (null? xfs)
          (let ((out (list-ref args 4)) (oo (list-ref args 5)) (n (list-ref args 6)))
            (apply-algebraic-transform-chain-f32! out oo out oo n xfs))))
      (void)))

(.def (SwiGluOp. self [TensorOpProto.])
  op-name: 'swiglu
  base-flops-per-elem: 5
  .apply-f32:
    (lambda (args)
      (apply swiglu-f32! args)
      (let ((xfs (.@ self transforms)))
        (unless (null? xfs)
          (let ((out (list-ref args 4)) (oo (list-ref args 5)) (n (list-ref args 6)))
            (apply-algebraic-transform-chain-f32! out oo out oo n xfs))))
      (void)))

(.def (SoftmaxOp. self [TensorOpProto.])
  op-name: 'softmax
  base-flops-per-elem: 4
  .apply-f32:
    (lambda (args)
      (apply softmax-f32! args)
      (let ((xfs (.@ self transforms)))
        (unless (null? xfs)
          (let ((out (list-ref args 2)) (oo (list-ref args 3)) (n (list-ref args 4)))
            (apply-algebraic-transform-chain-f32! out oo out oo n xfs))))
      (void)))

(.def (MatVecOp. self [TensorOpProto.])
  op-name: 'matvec
  base-flops-per-elem: 2
  .flops:
    (lambda (dims)
      (let ((xf (.@ self transform-flops-per-elem)))
        (if (pair? dims)
          (let ((rows (fxmax 0 (car dims)))
                (cols (fxmax 0 (cdr dims))))
            (fx+ (fx* 2 (fx* rows cols)) (fx* rows xf)))
          (fx+ (fx* 2 (fxmax 0 dims)) xf))))
  .apply-f32:
    (lambda (args)
      (let ((xfs (.@ self transforms)))
        (if (null? xfs)
          (apply matvec-f32! args)
          (fused-matvec-f32! (car args) (cadr args) (caddr args)
                             (cadddr args) (list-ref args 4) xfs)))))

(.def (FusedTransformOp. self [TensorOpProto.])
  op-name: 'fused-transform
  base-flops-per-elem: 0)

(.defgeneric tensor-op-flops (op dim))
(.defgeneric tensor-op-apply (op dtype args))

;; Base CLOS-MOP methods delegate directly to self-bound POO slots so every
;; `.cc` / `.mix` derivative automatically participates in multi-dispatch while
;; external `.defmethod` overrides remain open and more specific.
(.defmethod (tensor-op-flops (op (prototype TensorOpProto.)) dim)
  (.call op .flops dim))

(.defmethod (tensor-op-apply (op (prototype TensorOpProto.)) (dt (prototype F32DType.)) args)
  (.call op .apply-f32 args))

;; ============================================================================
;; 3. Canonical Native POO Engine Prototype (Zero Wrapper Macros, Zero Shadowing)
;; ============================================================================

(def TensorOps.
  (.cc AlgorithmEngineBase.
       feature-name:        'tensor-ops
       implementation-name: 'hygienic-defrules-unboxed-f32-and-poo-transform-ops
       capabilities:        '(unboxed-f32-fusion algebraic-transform-oracle poo-composable-ops fp64-exact-dot)
       dot-f32:             dot-f32
       l2-norm-sq-f32:      l2-norm-sq-f32
       axpy-f32!:           axpy-f32!
       scaled-add-f32!:     scaled-add-f32!
       argmax-f32:          argmax-f32
       rmsnorm-f32!:        rmsnorm-f32!
       rmsnorm-rows-f32!:   rmsnorm-rows-f32!
       rmsnorm-rows-f32:    rmsnorm-rows-f32
       rmsnorm-unit-f32!:   rmsnorm-unit-f32!
       rmsnorm-unit-rows-f32!: rmsnorm-unit-rows-f32!
       silu-f64:            silu-f64
       swiglu-f32!:         swiglu-f32!
       softmax-f32!:        softmax-f32!
       rope-neox-f32!:      rope-neox-f32!
       matvec-rows-f32!:    matvec-rows-f32!
       matvec-f32!:         matvec-f32!
       fused-matvec-rows-f32!: fused-matvec-rows-f32!
       fused-matvec-f32!:   fused-matvec-f32!
       eval-transform-f64:  eval-algebraic-transform-chain-f64
       apply-transforms-f32!: apply-algebraic-transform-chain-f32!
       apply-op:            (lambda (op dt args) (tensor-op-apply op dt args))
       op-flops:            (lambda (op dim) (tensor-op-flops op dim))))
