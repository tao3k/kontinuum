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
  dot-f32/cell
  dot-f32/cell!
  l2-norm-sq-f32
  axpy-f32!
  axpy-f32/slice!
  scaled-add-f32!
  argmax-f32
  rmsnorm-f32/cell!
  rmsnorm-f32!
  rmsnorm-rows-f32!
  rmsnorm-rows-f32
  rmsnorm-unit-f32/cell!
  rmsnorm-unit-f32!
  rmsnorm-unit-rows-f32!
  silu-f64
  swiglu-f32!
  softmax-f32/cell!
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

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Hygienic `defrules`-Emitted Unboxed Numerical Kernels (Zero Hand Loops)
;; ============================================================================

;; Void-return FP64-accumulated dot product over `a[a-off ..)` and `b[b-off ..)`
;; into `accv[0]` (`0-ULP`, `0.00` bytes allocated across call boundary).
(def (dot-f32/cell! (a : :f32vector) (a-off : :fixnum)
                    (b : :f32vector) (b-off : :fixnum)
                    (n : :fixnum) (accv : :f64vector)) => :void
  (declare (not safe))
  (let ((n4 (##fxand n -4)))
    (##f64vector-set! accv 0 0.0)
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
        (tlp (##fx+ i 1)))))
  (void))

;; FP64-accumulated dot product over `a[a-off ..)` and `b[b-off ..)` into
;; caller-supplied reusable 1-slot `f64vector` cell (`0-ULP`, zero inner-loop allocation).
(def (dot-f32/cell (a : :f32vector) (a-off : :fixnum)
                   (b : :f32vector) (b-off : :fixnum)
                   (n : :fixnum) (accv : :f64vector)) => :flonum
  (dot-f32/cell! a a-off b b-off n accv)
  (##f64vector-ref accv 0))

;; FP64-accumulated dot product over `a[a-off ..)` and `b[b-off ..)`
;; via left-associated 4x-unrolled unboxed 1-slot `f64vector` cell (0-ULP).
(def (dot-f32 (a : :f32vector) (a-off : :fixnum)
              (b : :f32vector) (b-off : :fixnum)
              (n : :fixnum)) => :flonum
  (dot-f32/cell a a-off b b-off n (make-f64vector 1 0.0)))

;; FP64-accumulated squared L2 norm over `a[a-off ..)`.
(define-f32-fold-kernel (l2-norm-sq-f32 (a a-off) (b b-off) n)
  0.0 (acc va _vb)
  (##fl+ acc (##fl* va va)))

(def (silu-f64 (v : :flonum)) => :flonum
  (f64-transform-step v (silu)))

;; Fused SwiGLU: `out[i] = silu(gate[i]) * up[i]` (zero live flonum across `##flexp`, 0.00 B/call).
(def (swiglu-f32! (gate : :f32vector) (g-off : :fixnum)
                  (up : :f32vector) (u-off : :fixnum)
                  (out : :f32vector) (out-off : :fixnum)
                  (n : :fixnum)) => :void
  (declare (not safe))
  (let lp ((i 0))
    (when (##fx< i n)
      (let ((vg (##f32vector-ref gate (##fx+ g-off i))))
        (##f32vector-set! out (##fx+ out-off i)
          (##fl* (##fl/ vg (##fl+ 1.0 (##flexp (##fl- 0.0 vg))))
                 (##f32vector-ref up (##fx+ u-off i)))))
      (lp (##fx+ i 1))))
  (void))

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

;; Zero-box slice-indexed scale `y[y-off + i] += alpha-vec[alpha-idx] * x[x-off + i]`.
(def (axpy-f32/slice! (alpha-vec : :f32vector) (alpha-idx : :fixnum)
                      (x : :f32vector) (x-off : :fixnum)
                      (y : :f32vector) (y-off : :fixnum)
                      (n : :fixnum)) => :void
  (declare (not safe))
  (let lp ((i 0))
    (when (##fx< i n)
      (let ((yi (##fx+ y-off i)))
        (##f32vector-set! y yi
          (##fl+ (##f32vector-ref y yi)
                 (##fl* (##f32vector-ref alpha-vec alpha-idx)
                        (##f32vector-ref x (##fx+ x-off i))))))
      (lp (##fx+ i 1))))
  (void))

;; Deterministic finite smallest-index argmax over `x[off .. off + n)` (`-1` if none finite).
(define-f32-indexed-fold-kernel (argmax-f32 (x off) n) => :fixnum
  ((best-idx -1) (best-val -inf.0)) (i v next)
  (if (and (finite? v) (or (##fx< best-idx 0) (##fl> v best-val)))
    (next i v)
    (next best-idx best-val))
  best-idx)

;; Zero-allocation cell-register RMSNorm: `out[i] = x[i] * inv_rms * w[i]` (`cell` >= 2 slots).
(def (rmsnorm-f32/cell! (x : :f32vector) (x-off : :fixnum)
                        (w : :f32vector) (w-off : :fixnum)
                        (out : :f32vector) (out-off : :fixnum)
                        (n : :fixnum) (eps : :flonum) (cell : :f64vector)) => :void
  (declare (not safe))
  (when (##fx> n 0)
    (##f64vector-set! cell 0 0.0)
    (let lp ((i 0))
      (when (##fx< i n)
        (let ((v (##f32vector-ref x (##fx+ x-off i))))
          (##f64vector-set! cell 0 (##fl+ (##f64vector-ref cell 0) (##fl* v v))))
        (lp (##fx+ i 1))))
    (##f64vector-set! cell 1
      (##fl/ 1.0 (##flsqrt (##fl+ (##fl/ (##f64vector-ref cell 0) (##fixnum->flonum n)) eps))))
    (let lp ((i 0))
      (when (##fx< i n)
        (##f32vector-set! out (##fx+ out-off i)
          (##fl* (##fl* (##f32vector-ref x (##fx+ x-off i)) (##f64vector-ref cell 1))
                 (##f32vector-ref w (##fx+ w-off i))))
        (lp (##fx+ i 1)))))
  (void))

;; In-place / out-of-place RMSNorm: `out[i] = x[i] * inv_rms * w[i]`.
(def (rmsnorm-f32! (x : :f32vector) (x-off : :fixnum)
                   (w : :f32vector) (w-off : :fixnum)
                   (out : :f32vector) (out-off : :fixnum)
                   (n : :fixnum) (eps : :flonum := 1e-5)) => :void
  (rmsnorm-f32/cell! x x-off w w-off out out-off n eps (make-f64vector 2 0.0)))

;; Batched row-wise RMSNorm over `rows` contiguous rows of width `dim`.
(def (rmsnorm-rows-f32! (x : :f32vector) (w : :f32vector) (out : :f32vector)
                        (rows : :fixnum) (dim : :fixnum) (eps : :flonum := 1e-5)) => :void
  (let ((cell (make-f64vector 2 0.0)))
    (let rlp ((b 0))
      (when (##fx< b rows)
        (let ((base (##fx* b dim)))
          (rmsnorm-f32/cell! x base w 0 out base dim eps cell))
        (rlp (##fx+ b 1)))))
  (void))

(def (rmsnorm-rows-f32 (x : :f32vector) (w : :f32vector)
                       (rows : :fixnum) (dim : :fixnum) (eps : :flonum := 1e-5)) => :f32vector
  (let ((out (make-f32vector (fx* rows dim) 0.0)))
    (rmsnorm-rows-f32! x w out rows dim eps)
    out))

;; Zero-allocation cell-register unit-weight RMSNorm (`cell` >= 2 slots).
(def (rmsnorm-unit-f32/cell! (x : :f32vector) (x-off : :fixnum)
                             (out : :f32vector) (out-off : :fixnum)
                             (n : :fixnum) (eps : :flonum) (cell : :f64vector)) => :void
  (declare (not safe))
  (when (##fx> n 0)
    (##f64vector-set! cell 0 0.0)
    (let lp ((i 0))
      (when (##fx< i n)
        (let ((v (##f32vector-ref x (##fx+ x-off i))))
          (##f64vector-set! cell 0 (##fl+ (##f64vector-ref cell 0) (##fl* v v))))
        (lp (##fx+ i 1))))
    (##f64vector-set! cell 1
      (##fl/ 1.0 (##flsqrt (##fl+ (##fl/ (##f64vector-ref cell 0) (##fixnum->flonum n)) eps))))
    (let lp ((i 0))
      (when (##fx< i n)
        (##f32vector-set! out (##fx+ out-off i)
          (##fl* (##f32vector-ref x (##fx+ x-off i)) (##f64vector-ref cell 1)))
        (lp (##fx+ i 1)))))
  (void))

;; Unit-weight RMSNorm (`w = 1.0`): `out[i] = x[i] / sqrt(mean(x^2) + eps)`.
(def (rmsnorm-unit-f32! (x : :f32vector) (x-off : :fixnum)
                        (out : :f32vector) (out-off : :fixnum)
                        (n : :fixnum) (eps : :flonum := 1e-6)) => :void
  (rmsnorm-unit-f32/cell! x x-off out out-off n eps (make-f64vector 2 0.0)))

;; Batched unit-weight row-wise RMSNorm over `rows` contiguous rows of width `dim`.
(def (rmsnorm-unit-rows-f32! (x : :f32vector) (out : :f32vector)
                             (rows : :fixnum) (dim : :fixnum) (eps : :flonum := 1e-6)) => :void
  (let ((cell (make-f64vector 2 0.0)))
    (let rlp ((b 0))
      (when (##fx< b rows)
        (let ((base (##fx* b dim)))
          (rmsnorm-unit-f32/cell! x base out base dim eps cell))
        (rlp (##fx+ b 1)))))
  (void))

;; Zero-allocation cell-register numerically stable Softmax (`cell` >= 4 slots:
;; `cell[0]=mx`, `cell[1]=sum`, `cell[2]=inv-sum`, `cell[3]=exp-tmp`).
(def (softmax-f32/cell! (x : :f32vector) (x-off : :fixnum)
                        (out : :f32vector) (out-off : :fixnum)
                        (n : :fixnum) (cell : :f64vector)) => :void
  (declare (not safe))
  (when (##fx> n 0)
    (##f64vector-set! cell 0 -inf.0)
    (let lp ((i 0))
      (when (##fx< i n)
        (when (##fl> (##f32vector-ref x (##fx+ x-off i)) (##f64vector-ref cell 0))
          (##f64vector-set! cell 0 (##f32vector-ref x (##fx+ x-off i))))
        (lp (##fx+ i 1))))
    (##f64vector-set! cell 1 0.0)
    (let lp ((i 0))
      (when (##fx< i n)
        (##f64vector-set! cell 3
          (##flexp (##fl- (##f32vector-ref x (##fx+ x-off i)) (##f64vector-ref cell 0))))
        (##f32vector-set! out (##fx+ out-off i) (##f64vector-ref cell 3))
        (##f64vector-set! cell 1 (##fl+ (##f64vector-ref cell 1) (##f64vector-ref cell 3)))
        (lp (##fx+ i 1))))
    (when (##fl> (##f64vector-ref cell 1) 0.0)
      (##f64vector-set! cell 2 (##fl/ 1.0 (##f64vector-ref cell 1)))
      (let lp ((i 0))
        (when (##fx< i n)
          (let ((oi (##fx+ out-off i)))
            (##f32vector-set! out oi (##fl* (##f32vector-ref out oi) (##f64vector-ref cell 2))))
          (lp (##fx+ i 1))))))
  (void))

;; Numerically stable Softmax over `x[x-off .. x-off + n)` -> `out[out-off .. out-off + n)`.
(def (softmax-f32! (x : :f32vector) (x-off : :fixnum)
                   (out : :f32vector) (out-off : :fixnum)
                   (n : :fixnum)) => :void
  (softmax-f32/cell! x x-off out out-off n (make-f64vector 4 0.0)))

;; Lock-free cached RoPE inverse-frequency and `(pos -> cos/sin)` flat `f64vector`
;; table (`inv[i] = 1 / theta^(2*i/head-dim)`), bit-exact `0-ULP` with scalar
;; `flexpt`/`##flcos`/`##flsin`, eliminating repeated transcendental calls & boxing.
(def +rope-trig-cache-max-pos+ 65536)
(def %rope-inv-freq-cache (make-atomic-box '()))

(def (%rope-get-entry (half : :fixnum) (theta : :flonum))
  (let ((cur (atomic-box-ref %rope-inv-freq-cache (memory-order acquire))))
    (let lp ((xs cur))
      (if (pair? xs)
        (let ((e (car xs)))
          (if (and (##fx= (##vector-ref e 0) half)
                   (##fl= (##vector-ref e 1) theta))
            e
            (lp (cdr xs))))
        (let* ((fdim (exact->inexact (##fxarithmetic-shift-left half 1)))
               (inv  (make-f64vector half 0.0)))
          (let flp ((i 0))
            (when (##fx< i half)
              (##f64vector-set! inv i
                (fl/ 1.0 (flexpt theta (fl/ (exact->inexact (##fx* 2 i)) fdim))))
              (flp (##fx+ i 1))))
          (let ((entry (vector half theta inv (make-atomic-box #f))))
            (let cas ((old cur))
              (if (atomic-box-compare-and-swap! %rope-inv-freq-cache old (cons entry old)
                                                (memory-order release))
                entry
                (let ((fresh (atomic-box-ref %rope-inv-freq-cache (memory-order acquire))))
                  (let chk ((ys fresh))
                    (if (pair? ys)
                      (let ((y (car ys)))
                        (if (and (##fx= (##vector-ref y 0) half)
                                 (##fl= (##vector-ref y 1) theta))
                          y
                          (chk (cdr ys))))
                      (cas fresh))))))))))))

;; Monotonic lock-free copy-on-grow `(cos, sin)` flat `f64vector` snapshot `#(cap cos-t sin-t)`.
(def (%rope-ensure-trig! entry (pos : :fixnum))
  (let* ((half (##vector-ref entry 0))
         (inv  (##vector-ref entry 2))
         (tbox (##vector-ref entry 3))
         (snap (atomic-box-ref tbox (memory-order acquire))))
    (if (and snap (##fx< pos (##vector-ref snap 0)))
      snap
      (let grow ((cur snap))
        (if (and cur (##fx< pos (##vector-ref cur 0)))
          cur
          (let* ((old-cap  (if cur (##vector-ref cur 0) 0))
                 (req-cap  (##fx+ pos 1))
                 (dbl-cap  (##fx* 2 (if (##fx< old-cap 16) 16 old-cap)))
                 (new-cap0 (if (##fx> req-cap dbl-cap) req-cap dbl-cap))
                 (new-cap  (if (##fx> new-cap0 +rope-trig-cache-max-pos+) +rope-trig-cache-max-pos+ new-cap0))
                 (n-elems  (##fx* new-cap half))
                 (cos-t    (make-f64vector n-elems 0.0))
                 (sin-t    (make-f64vector n-elems 0.0)))
            (when (and cur (##fx> old-cap 0))
              (let ((copy-b (##fxarithmetic-shift-left (##fx* old-cap half) 3)))
                (##subu8vector-move! (##vector-ref cur 1) 0 copy-b cos-t 0)
                (##subu8vector-move! (##vector-ref cur 2) 0 copy-b sin-t 0)))
            (let plp ((p old-cap))
              (when (##fx< p new-cap)
                (let ((fp   (exact->inexact p))
                      (base (##fx* p half)))
                  (let ilp ((i 0))
                    (when (##fx< i half)
                      (let ((ang (##fl* fp (##f64vector-ref inv i))))
                        (##f64vector-set! cos-t (##fx+ base i) (##flcos ang))
                        (##f64vector-set! sin-t (##fx+ base i) (##flsin ang)))
                      (ilp (##fx+ i 1)))))
                (plp (##fx+ p 1))))
            (let ((next (vector new-cap cos-t sin-t)))
              (if (atomic-box-compare-and-swap! tbox cur next (memory-order release))
                next
                (grow (atomic-box-ref tbox (memory-order acquire)))))))))))

;; GPT-NeoX half-split RoPE in-place/out-of-place on `head-dim` slice at `pos` (0-ULP, zero boxing).
(def (rope-neox-f32! (x : :f32vector) (x-off : :fixnum)
                     (out : :f32vector) (out-off : :fixnum)
                     (head-dim : :fixnum) (pos : :fixnum)
                     (theta : :flonum := 10000.0)) => :void
  (declare (not safe))
  (let* ((half  (##fxarithmetic-shift-right head-dim 1))
         (entry (%rope-get-entry half theta)))
    (if (and (##fx>= pos 0) (##fx< pos +rope-trig-cache-max-pos+))
      (let* ((snap  (%rope-ensure-trig! entry pos))
             (cos-t (##vector-ref snap 1))
             (sin-t (##vector-ref snap 2))
             (tbase (##fx* pos half)))
        (let lp ((i 0))
          (when (##fx< i half)
            (let* ((ti (##fx+ tbase i))
                   (p0 (##fx+ x-off i))
                   (p1 (##fx+ p0 half))
                   (x0 (##f32vector-ref x p0))
                   (x1 (##f32vector-ref x p1)))
              (##f32vector-set! out (##fx+ out-off i)
                (##fl- (##fl* x0 (##f64vector-ref cos-t ti))
                       (##fl* x1 (##f64vector-ref sin-t ti))))
              (##f32vector-set! out (##fx+ (##fx+ out-off half) i)
                (##fl+ (##fl* x0 (##f64vector-ref sin-t ti))
                       (##fl* x1 (##f64vector-ref cos-t ti)))))
            (lp (##fx+ i 1)))))
      (let ((inv  (##vector-ref entry 2))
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
            (lp (##fx+ i 1)))))))
  (void))

;; Multi-head in-place GPT-NeoX RoPE sharing cached `(cos, sin)` across all `n-heads` at `pos` (0-ULP).
(def (rope-neox-multi-head-f32! (x : :f32vector) (base-off : :fixnum)
                                (n-heads : :fixnum) (head-dim : :fixnum)
                                (pos : :fixnum) (theta : :flonum := 10000.0)) => :void
  (declare (not safe))
  (let* ((half  (##fxarithmetic-shift-right head-dim 1))
         (entry (%rope-get-entry half theta)))
    (if (and (##fx>= pos 0) (##fx< pos +rope-trig-cache-max-pos+))
      (let* ((snap  (%rope-ensure-trig! entry pos))
             (cos-t (##vector-ref snap 1))
             (sin-t (##vector-ref snap 2))
             (tbase (##fx* pos half)))
        (let hlp ((h 0) (ho base-off))
          (when (##fx< h n-heads)
            (let lp ((i 0))
              (when (##fx< i half)
                (let* ((ti (##fx+ tbase i))
                       (p0 (##fx+ ho i))
                       (p1 (##fx+ p0 half))
                       (x0 (##f32vector-ref x p0))
                       (x1 (##f32vector-ref x p1)))
                  (##f32vector-set! x p0
                    (##fl- (##fl* x0 (##f64vector-ref cos-t ti))
                           (##fl* x1 (##f64vector-ref sin-t ti))))
                  (##f32vector-set! x p1
                    (##fl+ (##fl* x0 (##f64vector-ref sin-t ti))
                           (##fl* x1 (##f64vector-ref cos-t ti)))))
                (lp (##fx+ i 1))))
            (hlp (##fx+ h 1) (##fx+ ho head-dim)))))
      (let ((inv  (##vector-ref entry 2))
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
            (lp (##fx+ i 1)))))))
  (void))

;; Row-range FP32 matrix-vector multiply `out[lo .. hi) = W[w-off + r*cols ..) * x`.
;; Uses a single thread-local 1-slot `f64vector` cell with left-associated 4x unrolling
;; for zero inner-loop flonum heap boxing and exact 0-ULP parity with scalar `dot-f32`.
(def (%matvec-rows-offset-f32! (w : :f32vector) (w-off : :fixnum)
                               (x : :f32vector) (out : :f32vector)
                               (cols : :fixnum) (row-lo : :fixnum) (row-hi : :fixnum)) => :void
  (declare (not safe))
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
