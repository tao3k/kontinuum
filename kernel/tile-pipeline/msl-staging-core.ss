;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Core structs, FNV-1a digest helpers, and reusable 0-ULP GPU Schedule Algebra
;;; combinators shared by `kernel/tile-pipeline/msl-staging.ss` and
;;; `kernel/tile-pipeline/msl-staging-fwht.ss`.
;;; Compiled AOT True-SMP staging core (consumable from POO prototypes & server controllers).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast)

(export (struct-out staged-msl-kernel)
        staged-msl-kernel->c-unit
        msl-string-fnv64
        emit-msl-sexpr
        finalize-staged-kernel
        %emit-simd32-sum-reduce
        choose-fwht-block
        %log2-pow2
        %fwht-simd32-helper
        %emit-fwht-tg-stage-large
        %emit-fwht-mid-stages
        %emit-fwht-radix4-1024
        %emit-fwht-radix2-finish
        %emit-fwht-generic-tg-loop)

(def +msl-fnv64-offset+ 14695981039346656037)
(def +msl-fnv64-prime+  1099511628211)
(def +msl-u64-mask+     #xffffffffffffffff)

(defstruct staged-msl-kernel
  ((op          : :string)
   (fn-name     : :string)
   (dim         : :fixnum)
   (param1      : :fixnum)
   (digest-hex  : :string)
   (cache-key   : :string)
   (msl-source  : :string)
   (sexpr-ir    : :list)
   (promotable? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#staged-msl-kernel)

(def (staged-msl-kernel->c-unit (k : staged-msl-kernel)) => c-node
  (let ((ir (staged-msl-kernel-sexpr-ir k)))
    (cond
     ((and (pair? ir) (eq? (car ir) 'c-unit) (pair? (cdr ir)) (c-node? (cadr ir)))
      (cadr ir))
     ((c-node? ir) ir)
     ((and (pair? ir) (memq (car ir) '(gpu-unit msl-unit cuda-unit)))
      (sexpr->c-tree ir #f))
     (else
      (error "staged-msl-kernel missing canonical c-node TranslationUnit CST"
             (staged-msl-kernel-fn-name k) ir)))))

(def (msl-string-fnv64 (s : :string)) => :integer
  (let ((n (string-length s)))
    (let lp ((i 0) (h +msl-fnv64-offset+))
      (if (fx>= i n)
        (if (= h 0) 1 h)
        (let* ((b (char->integer (string-ref s i)))
               (h2 (bitwise-and (* (bitwise-xor h b) +msl-fnv64-prime+) +msl-u64-mask+)))
          (lp (fx+ i 1) h2))))))

(def (emit-msl-sexpr (ir : :list)) => :string
  (render-msl-ast ir))

(def (finalize-staged-kernel (op : :string) (fn-name : :string)
                             (dim : :fixnum) (param1 : :fixnum)
                             (ir : :list) (promotable? : :boolean))
  => staged-msl-kernel
  (let* ((src  (render-msl-ast ir))
         (dig  (number->string (msl-string-fnv64 src) 16))
         (ckey (string-append op "-d" (number->string dim) "-p" (number->string param1) "-" dig)))
    (make-staged-msl-kernel op fn-name dim param1 dig ckey src ir promotable?)))

;;; =========================================================================
;;; Reusable Multi-Stage Scheme Combinators (0-ULP GPU Schedule Algebra)
;;; =========================================================================

;; Deterministic 5-step SIMD32 down-shuffle sum reduction (bit-exact with `kont_simd_reduce_sum_0ulp`).
(def (%emit-simd32-sum-reduce var-sym)
  (map (lambda (d)
         `(set! ,var-sym (+ ,var-sym (call simd_shuffle_down ,var-sym ,d))))
       '(16 8 4 2 1)))

(def (choose-fwht-block (dim : :fixnum) (hint : :fixnum)) => :fixnum
  (cond
    ((and (fx> hint 0) (fx<= hint 1024)
          (fx= (bitwise-and hint (fx- hint 1)) 0)
          (fx= (fxmodulo dim hint) 0))
     hint)
    ((and (fx>= dim 1024) (fx= (fxmodulo dim 1024) 0)) 1024)
    ((and (fx>= dim 256)  (fx= (fxmodulo dim 256)  0)) 256)
    ((and (fx>= dim 128)  (fx= (fxmodulo dim 128)  0)) 128)
    ((and (fx>= dim 64)   (fx= (fxmodulo dim 64)   0)) 64)
    (else 32)))

(def (%log2-pow2 (n : :fixnum)) => :fixnum
  (let lp ((v n) (s 0))
    (if (fx<= v 1) s (lp (fxarithmetic-shift-right v 1) (fx+ s 1)))))

;; Compile-time unrolled 5-step SIMD32 butterfly helper (zero runtime branch for blk >= 32).
(def (%fwht-simd32-helper)
  `(inline-fn float kont_staged_fwht_simd32 ((float val) (uint lane))
     ,@(map (lambda (h)
              `(scope
                 (decl float pr (call simd_shuffle_xor val ,h))
                 (set! val (?: (== (bit-and lane ,h) 0) (+ val pr) (- pr val)))))
            '(1 2 4 8 16))
     (return val)))

;; Single power-of-two shift/mask shared-memory butterfly stage (`h = 2^s`, ZERO GPU `/` or `%`).
(def (%emit-fwht-tg-stage-large (s : :fixnum) (pairs-per-thread : :fixnum))
  (let ((h (fxarithmetic-shift-left 1 s))
        (mask (fx- (fxarithmetic-shift-left 1 s) 1))
        (s1 (fx+ s 1)))
    (let ((pair-body
            (lambda (pr-expr)
              `((decl uint grp (shr ,pr-expr ,s))
                (decl uint pos (bit-and ,pr-expr ,mask))
                (decl uint i0 (+ (shl grp ,s1) pos))
                (decl uint i1 (+ i0 ,h))
                (decl float u (ref fbuf i0))
                (decl float v (ref fbuf i1))
                (set! (ref fbuf i0) (+ u v))
                (set! (ref fbuf i1) (- u v))))))
      `(scope
         ,(if (fx= pairs-per-thread 1)
            `(block ,@(pair-body 'tid))
            `(unroll-for k ,pairs-per-thread
               (decl uint pr (+ tid (shl k 8)))
               ,@(pair-body 'pr)))
         (tg-barrier)))))

;; Compile-time unrolled shift/mask mid-stages (`s = 5 .. log2(blk)-2`) for `blk in {64,128,256}`.
(def (%emit-fwht-mid-stages (eff-blk : :fixnum) idx-expr sub-off-expr)
  (let* ((log-b  (%log2-pow2 eff-blk))
         (half-b (fxarithmetic-shift-right eff-blk 1))
         (mid-sh (let lp ((s 5) (acc '()))
                   (if (fx>= s (fx- log-b 1)) (reverse acc) (lp (fx+ s 1) (cons s acc))))))
    (map (lambda (s)
           (let ((h    (fxarithmetic-shift-left 1 s))
                 (mask (fx- (fxarithmetic-shift-left 1 s) 1))
                 (s1   (fx+ s 1)))
             `(scope
                (if (< ,idx-expr ,half-b)
                  ((decl uint grp (shr ,idx-expr ,s))
                   (decl uint pos (bit-and ,idx-expr ,mask))
                   (decl uint i0 ,(if sub-off-expr
                                    `(+ ,sub-off-expr (shl grp ,s1) pos)
                                    `(+ (shl grp ,s1) pos)))
                   (decl uint i1 (+ i0 ,h))
                   (decl float u (ref fbuf i0))
                   (decl float v (ref fbuf i1))
                   (set! (ref fbuf i0) (+ u v))
                   (set! (ref fbuf i1) (- u v))))
                (tg-barrier))))
         mid-sh)))

;; Fused Radix-4 register butterfly for `blk = 1024` (`h = 256` + `h = 512` straight into store!).
(def (%emit-fwht-radix4-1024 store-fn)
  `(scope
     (decl float a0 (ref fbuf tid))
     (decl float a1 (ref fbuf (+ tid 256)))
     (decl float a2 (ref fbuf (+ tid 512)))
     (decl float a3 (ref fbuf (+ tid 768)))
     (decl float b0 (+ a0 a1))
     (decl float b1 (- a0 a1))
     (decl float b2 (+ a2 a3))
     (decl float b3 (- a2 a3))
     (decl float c0 (+ b0 b2))
     (decl float c1 (+ b1 b3))
     (decl float c2 (- b0 b2))
     (decl float c3 (- b1 b3))
     ,(store-fn 'c0 'tid)
     ,(store-fn 'c1 '(+ tid 256))
     ,(store-fn 'c2 '(+ tid 512))
     ,(store-fn 'c3 '(+ tid 768))))

;; Fused Radix-2 final stage (`h = half-b`) straight from `fbuf` registers into `store-fn`.
(def (%emit-fwht-radix2-finish idx-expr half-b store-fn)
  `(scope
     (decl float u (ref fbuf ,idx-expr))
     (decl float v (ref fbuf (+ ,idx-expr ,half-b)))
     (decl float s0 (+ u v))
     (decl float d0 (- u v))
     ,(store-fn 's0 idx-expr)
     ,(store-fn 'd0 `(+ ,idx-expr ,half-b))))

;; Generic fallback TG butterfly loop shared across all FWHT kernels.
(def (%emit-fwht-generic-tg-loop h-start-expr blk-expr half-expr stride-expr)
  `(for (decl uint h ,h-start-expr) (< h ,blk-expr) (<<= h 1)
     (for (decl uint pair tid) (< pair ,half-expr) (+= pair ,stride-expr)
       (decl uint grp (/ pair h))
       (decl uint pos (% pair h))
       (decl uint i0 (+ (* grp (shl h 1)) pos))
       (decl uint i1 (+ i0 h))
       (decl float u (ref fbuf i0))
       (decl float v (ref fbuf i1))
       (set! (ref fbuf i0) (+ u v))
       (set! (ref fbuf i1) (- u v)))
     (tg-barrier)))
