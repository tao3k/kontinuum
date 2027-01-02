;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Reusable Zero-Hardcoding NVIDIA CUDA SIMT Micro-Primitives
;;; (`kernel/s-tile-lang/features/cuda/primitives.ss`).
;;;
;;; Single source of `Audit0ULP`-clean warp reduction, `128-bit uint4` `__ldg`
;;; SMEM staging, cooperative CTA `Q8_1` SMEM broadcast (`M <= 16`), in-register
;;; warp `Q8_1` quantization, and `__dp4a` `Q8_0` accumulation builders shared
;;; across `runtime/inference-engine/features/cuda/ast/*.ss`.
;;; Strictly ZERO raw vendor strings, ZERO C/FFI, ZERO `eval`, ZERO `Any`.

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/gpu-dsl)

(export
  emit-cuda-warp-sum-rn-stmts
  emit-cuda-warp-sum-rows-stmts
  emit-cuda-u4-smem-stage-stmts
  emit-cuda-q8sh-load-rows-stmts
  emit-cuda-q80-smem-row-acc-stmts
  emit-cuda-warp-quant-q8-1-stmts)

(declare (block) (standard-bindings) (extended-bindings))

;; Exact `Audit0ULP` warp butterfly sum using IEEE-754 round-to-nearest `fadd-rn`.
(def (emit-cuda-warp-sum-rn-stmts (sym : :symbol)) => :list
  (let ((v (c-ident sym)))
    (map (lambda (d)
           (gpu-dsl-stmt #t (set! ,v (fadd-rn ,v (warp-shfl-down ,v (u ,d))))))
         '(16 8 4 2 1))))

;; Guarded multi-row warp butterfly sum over `syms` (`m = 0..length(syms)-1`),
;; skipping inactive rows when `rows <= m` while matching `M=1` bit-for-bit.
(def (emit-cuda-warp-sum-rows-stmts (syms : :list) (rows-sym : :symbol := 'rows)) => :list
  (let ((rs (c-ident rows-sym)))
    (apply append
      (map (lambda (d)
             (let lp ((xs syms) (m 0) (acc '()))
               (if (null? xs)
                 (reverse acc)
                 (let ((v (c-ident (car xs))))
                   (lp (cdr xs) (fx+ m 1)
                       (cons (if (fx= m 0)
                               (gpu-dsl-stmt #t (set! ,v (fadd-rn ,v (warp-shfl-down ,v (u ,d)))))
                               (gpu-dsl-stmt #t (when (> ,rs (u ,m)) (set! ,v (fadd-rn ,v (warp-shfl-down ,v (u ,d)))))))
                             acc))))))
           '(16 8 4 2 1)))))

;; Coalesced `128-bit uint4` `__ldg` warp load into `sh-sym[wbase + 4*lane .. +3]`.
(def (emit-cuda-u4-smem-stage-stmts (sh-sym : :symbol) ptr-expr (n-u4 : :fixnum) wbase-expr) => :list
  (let ((sh (c-ident sh-sym)))
    (gpu-dsl-stmts #t
      (when (< lane (u ,n-u4))
        (decl uint4 v4 (call __ldg (+ (cast (device const uint4*) ,ptr-expr) lane)))
        (decl uint dst (+ ,wbase-expr (shl lane (u 2))))
        (set! (ref ,sh dst) (field v4 x))
        (set! (ref ,sh (+ dst (u 1))) (field v4 y))
        (set! (ref ,sh (+ dst (u 2))) (field v4 z))
        (set! (ref ,sh (+ dst (u 3))) (field v4 w))))))

;; Cooperative 128-thread CTA broadcast of `rows` x `rem` `Q8_1` blocks (`rem <= 8`,
;; `row-stride = 80` ints/row) from global `q8-sym` into SMEM `q8sh-sym`.
(def (emit-cuda-q8sh-load-rows-stmts (q8sh-sym : :symbol := 'q8sh)
                                     (q8-sym : :symbol := 'Q8)
                                     (row-stride : :fixnum := 80)) => :list
  (let ((sh (c-ident q8sh-sym)) (q8 (c-ident q8-sym)))
    (gpu-dsl-stmts #t
      (decl uint nq (* rem (u 10)))
      (for (decl uint rm (u 0)) (< rm rows) (+= rm (u 1))
        (when (< tid1 nq)
          (decl ulong qsrc (+ (* (+ (* (call ulong (+ p0 rm)) (call ulong nblk)) (call ulong b0)) (call ulong (u 10))) (call ulong tid1)))
          (set! (ref ,sh (+ (* rm (u ,row-stride)) tid1)) (call __ldg (+ ,q8 qsrc))))))))

;; Single-row `__dp4a` `Q8_0` x SMEM `q8sh` accumulation (`Audit0ULP` `fadd-rn`),
;; guarded by `rows-sym > m-idx` for `m-idx > 0`. Optional `base-offset-sym` shifts
;; `q8sh` by a half-batch offset (e.g., `wy_half * 640`) for 2-Row x 2-Half-Batch M16.
(def (emit-cuda-q80-smem-row-acc-stmts (acc-sym : :symbol) (m-idx : :fixnum)
                                       (w0-sym : :symbol) (w1-sym : :symbol) (dw-sym : :symbol)
                                       q8sh-sym: (q8sh-sym : :symbol := 'q8sh)
                                       row-stride: (row-stride : :fixnum := 80)
                                       base-offset-sym: (base-off-sym #f)
                                       rows-sym: (rows-sym : :symbol := 'rows)) => :list
  (let* ((acc (c-ident acc-sym)) (w0 (c-ident w0-sym)) (w1 (c-ident w1-sym))
         (dw (c-ident dw-sym)) (sh (c-ident q8sh-sym)) (rs (c-ident rows-sym))
         (qoff-expr (if base-off-sym
                      (gpu-dsl-expr #t (+ ,(c-ident base-off-sym) (+ (* (u ,m-idx) (u ,row-stride)) (* bl (u 10)))))
                      (gpu-dsl-expr #t (+ (* (u ,m-idx) (u ,row-stride)) (* bl (u 10))))))
         (body (gpu-dsl-stmts #t
                 (decl uint qoff ,qoff-expr)
                 (decl int d0 (call __dp4a ,w0 (ref ,sh (+ qoff (shl qi (u 1))))
                                    (call __dp4a ,w1 (ref ,sh (+ (+ qoff (u 1)) (shl qi (u 1)))) (int 0))))
                 (decl float dx (call __int_as_float (ref ,sh (+ qoff (u 8)))))
                 (set! ,acc (fadd-rn ,acc (* (* ,dw dx) (cast float d0)))))))
    (if (fx= m-idx 0)
      (list (gpu-dsl-stmt #t (scope ,@body)))
      (list (gpu-dsl-stmt #t (when (> ,rs (u ,m-idx)) ,@body))))))

;; In-register warp `Q8_1` quantizer (32 lanes -> 10 ints: 8 packed int8 + d + d*sum),
;; emitting directly to global or SMEM `dst-ptr` at offset `qbase-expr`.
(def (emit-cuda-warp-quant-q8-1-stmts (val-sym : :symbol) (dst-ptr : :symbol) qbase-expr) => :list
  (let ((v (c-ident val-sym)) (dst (c-ident dst-ptr)))
    (gpu-dsl-stmts #t
      (scope
        (decl float amax (call fabsf ,v))
        ,@(map (lambda (d) (gpu-dsl-stmt #t (set! amax (call fmaxf amax (warp-shfl-xor amax (u ,d)))))) '(16 8 4 2 1))
        (decl float d  (/ amax (f 127.0)))
        (decl float id (?: (> amax (f 0.0)) (/ (f 127.0) amax) (f 0.0)))
        (decl int   qi (cast int (call rintf (* ,v id))))
        (when (> qi (int 127))  (set! qi (int 127)))
        (when (< qi (int -127)) (set! qi (int -127)))
        (decl int sq qi)
        ,@(map (lambda (d) (gpu-dsl-stmt #t (set! sq (+ sq (warp-shfl-down sq (u ,d)))))) '(16 8 4 2 1))
        (decl uint bv (bit-and (cast uint qi) (u 255)))
        (decl uint b1 (warp-shfl-down bv (u 1)))
        (decl uint b2 (warp-shfl-down bv (u 2)))
        (decl uint b3 (warp-shfl-down bv (u 3)))
        (decl ulong qb ,qbase-expr)
        (when (== (bit-and lane (u 3)) (u 0))
          (set! (ref ,dst (+ qb (call ulong (shr lane (u 2)))))
                (cast int (bit-or bv (bit-or (shl b1 (u 8)) (bit-or (shl b2 (u 16)) (shl b3 (u 24))))))))
        (when (== lane (u 0))
          (set! (ref ,dst (+ qb (u 8))) (call __float_as_int d))
          (set! (ref ,dst (+ qb (u 9))) (call __float_as_int (* d (cast float sq)))))))))
