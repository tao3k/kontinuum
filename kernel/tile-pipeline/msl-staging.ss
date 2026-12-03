;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-LLVM Homoiconic Scheme -> Apple Metal MSL Multi-Stage Compiler
;;; (`kernel/tile-pipeline/msl-staging.ss`):
;;;   Implements Leverage 2 Pillar 2 (`composable-continuation-program-and-plan-ir.org`
;;;   Route 2 Level 2): synthesizes model-dimension-specialized, 0-ULP batch-invariant
;;;   Apple Silicon Metal shaders from declarative higher-level Scheme multi-stage
;;;   combinators (`%emit-simd32-sum-reduce`, `%emit-fwht-mid-stages`,
;;;   `%emit-fwht-radix2-finish`, `%emit-fwht-radix4-1024`, `%emit-fwht-generic-tg-loop`)
;;;   lowering into pure structural S-expression ASTs (zero C syntax string literals,
;;;   zero `(raw ...)`, zero `string-append` C fragments), serialized at the single
;;;   bottom-most Metal driver boundary via `:tao3k/kontinuum/compiler/abi/c-ast`.
;;;
;;;   Synthesized specialized kernels (8 ops here + 1 AMX tile op in `tile-algebra.ss` = 9 live PSOs):
;;;     1. `rmsnorm_f32`: exact `H_SPEC` register-cached single-read pass (`H <= 2048`)
;;;        or `#pragma unroll(4)` streaming pass (`H > 2048`) + 4-barrier SIMD tree.
;;;     2. `residual_rmsnorm_f32`: fused `X += Add` + specialized `RMSNorm`.
;;;     3. `head_rmsnorm_f32`: 27B GQA QK-Norm (`32x/tok T=1`, `48x/tok T=3`, `head_dim=256/128/64`),
;;;        register-cached `float rval[K]` single-pass (50% fewer `X` device reads, 0 TG barriers).
;;;     4. `flash_gqa_s8_merge`: specialized Split-8 Flash-GQA online-softmax merge.
;;;     5. `rmsnorm_fwht_f32`: fused `RMSNorm` + unrolled shift/mask FWHT + radix-4 `Y_rot` fusion.
;;;     6. `residual_rmsnorm_fwht_f32`: 27B every-layer `X += Add` + `RMSNorm` + radix-4 FWHT (`45->28` barriers).
;;;     7. `gdn_v_perm_fwht_f32`: 27B Hybrid-SSM GDN v-head zero-div permute + radix-4 FWHT (`6->4` barriers).
;;;     8. `fwht_f32`: 27B FFN (`F=17408`) + GQA (`q_dim=6144`) + embed (`H=5120`, inv=1) radix-4 FWHT.
;;;
;;;   Strictly zero `:clan/poo/*` imports so this module compiles directly into
;;;   AOT True-SMP `kontinuum-serve` via `dev/build-smp-serve.ss`.

(import :tao3k/kontinuum/compiler/abi/c-ast)

(export (struct-out staged-msl-kernel)
        msl-string-fnv64
        emit-msl-sexpr
        finalize-staged-kernel
        stage-msl-rmsnorm-f32
        stage-msl-residual-rmsnorm-f32
        stage-msl-head-rmsnorm-f32
        stage-msl-flash-gqa-s8-merge
        stage-msl-rmsnorm-fwht-fused
        stage-msl-residual-rmsnorm-fwht-fused
        stage-msl-gdn-v-perm-fwht-fused
        stage-msl-sigmoid-gate-fwht-fused
        stage-msl-fwht-f32
        stage-msl-negative-mutant-rmsnorm
        stage-msl-suite-for-model)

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

;;; =========================================================================
;;; 1 & 2. Specialized 0-ULP `rmsnorm_f32` & `residual_rmsnorm_f32`
;;; =========================================================================

(def (%rms-load-stmts idx-expr is-res? save-reg?)
  (let ((val-expr (if is-res?
                    `(+ (ref X (+ base ,idx-expr)) (ref Add (+ base ,idx-expr)))
                    `(ref X (+ base ,idx-expr)))))
    (append
      (list `(decl float v ,val-expr))
      (if is-res? `((set! (ref X (+ base ,idx-expr)) v)) '())
      (if save-reg? `((set! (ref rval k) v)) '())
      (list `(set! partial (+ partial (* v v)))))))

(def (%stage-msl-rms-common (dim : :fixnum) (is-res? : :boolean)) => staged-msl-kernel
  (let* ((eff-dim     (if (fx> dim 0) dim 512))
         (k-iters     (quotient (fx+ eff-dim 255) 256))
         (use-reg?    (and (fx>= k-iters 1) (fx<= k-iters 8)))
         (exact-mult? (fx= (fxmodulo eff-dim 256) 0))
         (op-name     (if is-res? "residual_rmsnorm_f32" "rmsnorm_f32"))
         (fn-name     (string-append (if is-res? "kont_staged_res_rmsnorm_h" "kont_staged_rmsnorm_h")
                                     (number->string eff-dim)))
         (params      (if is-res?
                        '(((device float*) X (buffer 0))
                          ((device const float*) Add (buffer 1))
                          ((device const float*) weight (buffer 2))
                          ((device float*) Y (buffer 3))
                          ((constant RmsParams&) p (buffer 4))
                          (uint b threadgroup_position_in_grid)
                          (uint tid thread_index_in_threadgroup))
                        '(((device const float*) X (buffer 0))
                          ((device const float*) weight (buffer 1))
                          ((device float*) Y (buffer 2))
                          ((constant RmsParams&) p (buffer 3))
                          (uint b threadgroup_position_in_grid)
                          (uint tid thread_index_in_threadgroup))))
         (fast-body
           (if use-reg?
             `((array-decl float rval ,k-iters)
               (decl float partial 0.0)
               (unroll-for k ,k-iters
                 (decl uint idx (+ tid (shl k 8)))
                 ,(if exact-mult?
                    `(block ,@(%rms-load-stmts 'idx is-res? #t))
                    `(if (< idx ,eff-dim) ,(%rms-load-stmts 'idx is-res? #t))))
               (set! (ref sdata tid) partial)
               (simd-tree-reduce-256 sdata tid)
               (decl float inv_rms (/ 1.0 (call sqrt (+ (/ (ref sdata 0) (call float ,eff-dim)) (field p eps)))))
               (unroll-for k ,k-iters
                 (decl uint idx (+ tid (shl k 8)))
                 ,(if exact-mult?
                    '(set! (ref Y (+ base idx)) (* (ref rval k) inv_rms (ref weight idx)))
                    `(if (< idx ,eff-dim)
                       ((set! (ref Y (+ base idx)) (* (ref rval k) inv_rms (ref weight idx)))))))
               (return))
             `((decl float partial 0.0)
               (pragma-unroll 4)
               (for (decl uint i tid) (< i ,eff-dim) (+= i 256)
                 ,@(%rms-load-stmts 'i is-res? #f))
               (set! (ref sdata tid) partial)
               (simd-tree-reduce-256 sdata tid)
               (decl float inv_rms (/ 1.0 (call sqrt (+ (/ (ref sdata 0) (call float ,eff-dim)) (field p eps)))))
               (pragma-unroll 4)
               (for (decl uint i tid) (< i ,eff-dim) (+= i 256)
                 (set! (ref Y (+ base i)) (* (ref X (+ base i)) inv_rms (ref weight i))))
               (return))))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (using metal)
              (struct RmsParams (uint B) (uint H) (float eps))
              (kernel ,fn-name ,params
                (if (>= b (field p B)) ((return)))
                (tg-array float sdata 256)
                (decl ulong base (* (call ulong b) (call ulong (field p H))))
                (if (== (field p H) ,eff-dim) ,fast-body)
                (decl float partial 0.0)
                (for (decl uint i tid) (< i (field p H)) (+= i 256)
                  ,@(%rms-load-stmts 'i is-res? #f))
                (set! (ref sdata tid) partial)
                (simd-tree-reduce-256 sdata tid)
                (decl float inv_rms (/ 1.0 (call sqrt (+ (/ (ref sdata 0) (call float (field p H))) (field p eps)))))
                (for (decl uint i tid) (< i (field p H)) (+= i 256)
                  (set! (ref Y (+ base i)) (* (ref X (+ base i)) inv_rms (ref weight i))))))))
    (finalize-staged-kernel op-name fn-name eff-dim k-iters ir #t)))

(def (stage-msl-rmsnorm-f32 (dim : :fixnum)) => staged-msl-kernel
  (%stage-msl-rms-common dim #f))

(def (stage-msl-residual-rmsnorm-f32 (dim : :fixnum)) => staged-msl-kernel
  (%stage-msl-rms-common dim #t))

;;; =========================================================================
;;; 3. Specialized 0-ULP Per-Head QK-RMSNorm (`head_rmsnorm_f32`)
;;;    27B GQA QK-Norm (`head_dim=256`, 32x/tok T=1, 48x/tok T=3) & Qwen3 (`128`).
;;;    Register-caches `float rval[K]` -> 50% fewer `X` device reads, 0 barriers!
;;; =========================================================================

(def (stage-msl-head-rmsnorm-f32 (head-dim : :fixnum := 256)) => staged-msl-kernel
  (let* ((eff-hd  (if (and (fx>= head-dim 32) (fx<= head-dim 256) (fx= (fxmodulo head-dim 32) 0))
                    head-dim
                    128))
         (k-iters (quotient eff-hd 32))
         (fn-name (string-append "kont_staged_head_rmsnorm_d" (number->string eff-hd)))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (using metal)
              (struct HeadRmsParams (uint B) (uint n_heads) (uint head_dim) (float eps))
              (kernel ,fn-name
                (((device float*) X (buffer 0))
                 ((device const float*) weight (buffer 1))
                 ((constant HeadRmsParams&) p (buffer 2))
                 (uint2 tgid threadgroup_position_in_grid)
                 (uint lane thread_index_in_simdgroup))
                (decl uint h (field tgid x))
                (decl uint b (field tgid y))
                (if (or (>= b (field p B)) (>= h (field p n_heads))) ((return)))
                (decl uint base (* (+ (* b (field p n_heads)) h) (field p head_dim)))
                (if (== (field p head_dim) ,eff-hd)
                  ((array-decl float rval ,k-iters)
                   (decl float ssq 0.0)
                   (unroll-for k ,k-iters
                     (decl uint d (+ lane (shl k 5)))
                     (decl float v (ref X (+ base d)))
                     (set! (ref rval k) v)
                     (set! ssq (+ ssq (* v v))))
                   ,@(%emit-simd32-sum-reduce 'ssq)
                   (decl float total (call simd_broadcast ssq 0))
                   (decl float inv_rms (/ 1.0 (call sqrt (+ (/ total (call float ,eff-hd)) (field p eps)))))
                   (unroll-for k ,k-iters
                     (decl uint d (+ lane (shl k 5)))
                     (set! (ref X (+ base d)) (* (* (ref rval k) inv_rms) (ref weight d))))
                   (return)))
                (decl float ssq 0.0)
                (for (decl uint d lane) (< d (field p head_dim)) (+= d 32)
                  (decl float v (ref X (+ base d)))
                  (set! ssq (+ ssq (* v v))))
                ,@(%emit-simd32-sum-reduce 'ssq)
                (decl float total (call simd_broadcast ssq 0))
                (decl float inv_rms (/ 1.0 (call sqrt (+ (/ total (call float (field p head_dim))) (field p eps)))))
                (for (decl uint d lane) (< d (field p head_dim)) (+= d 32)
                  (set! (ref X (+ base d)) (* (* (ref X (+ base d)) inv_rms) (ref weight d))))))))
    (finalize-staged-kernel "head_rmsnorm_f32" fn-name eff-hd k-iters ir #t)))

;;; =========================================================================
;;; 4. Specialized 0-ULP `flash_gqa_s8_merge` (Split-8 Online Softmax Merge)
;;; =========================================================================

(def (stage-msl-flash-gqa-s8-merge (n-heads : :fixnum) (head-dim : :fixnum := 64)) => staged-msl-kernel
  (let* ((eff-nh (if (and (fx> n-heads 0) (fx= (fxmodulo n-heads 2) 0)) n-heads 8))
         (eff-hd (if (fx> head-dim 0) head-dim 64))
         (fn-name (string-append "kont_staged_flash_gqa_merge_d" (number->string eff-hd)))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (using metal)
              (struct RopeScatterParams
                (uint B) (uint H) (uint KV) (uint n_heads)
                (uint n_kv_heads) (uint head_dim) (uint layer)
                (uint tokens_per_block) (uint block_stride_elems)
                (uint max_blocks_per_seq) (uint has_bias)
                (uint rope_neox) (float rope_theta) (uint rope_dim))
              (kernel ,fn-name
                (((device const float*) split_O (buffer 0))
                 ((device const float2*) split_MS (buffer 1))
                 ((device float*) OUT (buffer 2))
                 ((constant RopeScatterParams&) p (buffer 3))
                 (uint2 tgid threadgroup_position_in_grid)
                 (uint lane thread_index_in_simdgroup))
                (decl uint h (field tgid x))
                (decl uint b (field tgid y))
                (if (or (>= b (field p B)) (>= h (field p n_heads))) ((return)))
                (decl uint d0 (shl lane 2))
                (if (>= d0 (field p head_dim)) ((return)))
                (decl float g_max (neg FLT_MAX))
                (array-decl float2 ms 8)
                (unroll-for s 8
                  (set! (ref ms s)
                        (ref split_MS (+ (* (+ (* (call ulong b) (ul 8)) (call ulong s))
                                            (call ulong (field p n_heads)))
                                         (call ulong h))))
                  (if (and (> (field (ref ms s) y) 0.0)
                           (> (field (ref ms s) x) g_max))
                    ((set! g_max (field (ref ms s) x)))))
                (decl float g_sum 0.0)
                (decl float4 g_out (call float4 0.0))
                (unroll-for s 8
                  (if (> (field (ref ms s) y) 0.0)
                    ((decl float sc (call exp2 (- (field (ref ms s) x) g_max)))
                     (set! g_sum (+ g_sum (* (field (ref ms s) y) sc)))
                     (decl ulong off
                       (+ (* (+ (* (call ulong b) (ul 8)) (call ulong s)) (call ulong (field p H)))
                          (* (call ulong h) (call ulong (field p head_dim)))
                          (call ulong d0)))
                     (set! g_out (+ g_out (* (deref-cast (device const float4*) (+ split_O off)) sc))))))
                (set! (deref-cast (device float4*)
                        (+ OUT
                           (* (call ulong b) (call ulong (field p H)))
                           (* (call ulong h) (call ulong (field p head_dim)))
                           (call ulong d0)))
                      (/ g_out g_sum))))))
    (finalize-staged-kernel "flash_gqa_s8_merge" fn-name eff-nh eff-hd ir #t)))

;;; =========================================================================
;;; 5 & 6. Specialized 0-ULP Fused `rmsnorm_fwht_f32` & `residual_rmsnorm_fwht_f32`
;;; =========================================================================

(def (%fwht-specialized-finish (eff-dim : :fixnum) (eff-blk : :fixnum))
  (let ((store-yrot (lambda (v off) `(set! (ref Y_rot (+ base blk0 ,off)) (* ,v inv_sqrt)))))
    (cond
      ((fx= eff-blk 1024)
       `((for (decl uint blk0 0) (< blk0 ,eff-dim) (+= blk0 1024)
           (if (> blk0 0) ((tg-barrier)))
           (unroll-for k 4
             (decl uint i (+ tid (shl k 8)))
             (decl uint col (+ blk0 i))
             (decl float y (* (ref X (+ base col)) inv_rms (ref weight col)))
             (set! (ref Y (+ base col)) y)
             (set! (ref fbuf i) (call kont_staged_fwht_simd32 (* y (ref signs col)) lane)))
           (tg-barrier)
           ,@(map (lambda (s) (%emit-fwht-tg-stage-large s 2)) '(5 6 7))
           ,(%emit-fwht-radix4-1024 store-yrot))
         (return)))
      ((fx= eff-blk 512)
       `((for (decl uint blk0 0) (< blk0 ,eff-dim) (+= blk0 512)
           (if (> blk0 0) ((tg-barrier)))
           (unroll-for k 2
             (decl uint i (+ tid (shl k 8)))
             (decl uint col (+ blk0 i))
             (decl float y (* (ref X (+ base col)) inv_rms (ref weight col)))
             (set! (ref Y (+ base col)) y)
             (set! (ref fbuf i) (call kont_staged_fwht_simd32 (* y (ref signs col)) lane)))
           (tg-barrier)
           ,@(map (lambda (s) (%emit-fwht-tg-stage-large s 1)) '(5 6 7))
           ,(%emit-fwht-radix2-finish 'tid 256 store-yrot))
         (return)))
      ((fx= eff-blk 32)
       `((for (decl uint blk0 0) (< blk0 ,eff-dim) (+= blk0 256)
           (decl uint col (+ blk0 tid))
           (decl float y (* (ref X (+ base col)) inv_rms (ref weight col)))
           (set! (ref Y (+ base col)) y)
           (decl float v (call kont_staged_fwht_simd32 (* y (ref signs col)) lane))
           (set! (ref Y_rot (+ base col)) (* v inv_sqrt)))
         (return)))
      (else
       (let* ((log-b   (%log2-pow2 eff-blk))
              (half-b  (fxarithmetic-shift-right eff-blk 1))
              (lt-mask (fx- eff-blk 1)))
         `((decl uint sub (shr tid ,log-b))
           (decl uint lt  (bit-and tid ,lt-mask))
           (decl uint sub_off (shl sub ,log-b))
           (for (decl uint blk0 0) (< blk0 ,eff-dim) (+= blk0 256)
             (if (> blk0 0) ((tg-barrier)))
             (decl uint col (+ blk0 tid))
             (decl float y (* (ref X (+ base col)) inv_rms (ref weight col)))
             (set! (ref Y (+ base col)) y)
             (set! (ref fbuf tid) (call kont_staged_fwht_simd32 (* y (ref signs col)) lane))
             (tg-barrier)
             ,@(%emit-fwht-mid-stages eff-blk 'lt 'sub_off)
             (if (< lt ,half-b)
               ((decl uint i0 (+ sub_off lt))
                ,(%emit-fwht-radix2-finish 'i0 half-b store-yrot))))
           (return)))))))

(def (%fwht-generic-finish)
  (let ((sub-stage-loop
          (lambda (h-start)
            `((if valid ((set! (ref fbuf (+ (* sub blk) lt)) val)))
              (tg-barrier)
              (for (decl uint h ,h-start) (< h blk) (<<= h 1)
                (if (and valid (< lt half_blk))
                  ((decl uint grp (/ lt h))
                   (decl uint pos (% lt h))
                   (decl uint i0 (+ (* sub blk) (* grp (shl h 1)) pos))
                   (decl uint i1 (+ i0 h))
                   (decl float u (ref fbuf i0))
                   (decl float v (ref fbuf i1))
                   (set! (ref fbuf i0) (+ u v))
                   (set! (ref fbuf i1) (- u v))))
                (tg-barrier))
              (if valid ((set! (ref Y_rot (+ base col0 lt)) (* (ref fbuf (+ (* sub blk) lt)) inv_sqrt))))
              (tg-barrier)))))
    `((if (<= blk 256)
        ((decl uint n_par (/ 256 blk))
         (decl uint sub (/ tid blk))
         (decl uint lt (% tid blk))
         (for (decl uint b0 0) (< b0 (field p H)) (+= b0 (* n_par blk))
           (decl uint col0 (+ b0 (* sub blk)))
           (decl bool valid (< col0 (field p H)))
           (decl float val 0.0)
           (if valid
             ((decl uint col (+ col0 lt))
              (decl float y (* (ref X (+ base col)) inv_rms (ref weight col)))
              (set! (ref Y (+ base col)) y)
              (set! val (* y (ref signs col)))))
           (if (>= blk 32)
             ((set! val (call kont_staged_fwht_simd32 val lane))
              (if (== blk 32)
                ((if valid ((set! (ref Y_rot (+ base col0 lt)) (* val inv_sqrt))))
                 (continue)))
              ,@(sub-stage-loop 32))
             ,(sub-stage-loop 1)))
         (return)))
      (for (decl uint b0 0) (< b0 (field p H)) (+= b0 blk)
        (for (decl uint i tid) (< i blk) (+= i 256)
          (decl uint col (+ b0 i))
          (decl float y (* (ref X (+ base col)) inv_rms (ref weight col)))
          (set! (ref Y (+ base col)) y)
          (set! (ref fbuf i) (call kont_staged_fwht_simd32 (* y (ref signs col)) lane)))
        (tg-barrier)
        ,(%emit-fwht-generic-tg-loop 32 'blk 'half_blk 256)
        (for (decl uint i tid) (< i blk) (+= i 256)
          (set! (ref Y_rot (+ base b0 i)) (* (ref fbuf i) inv_sqrt)))
        (tg-barrier)))))

(def (%stage-msl-fwht-common (dim : :fixnum) (hadamard-block : :fixnum) (is-res? : :boolean))
  => staged-msl-kernel
  (let* ((eff-dim  (if (and (fx>= dim 32) (fx= (fxmodulo dim 32) 0)) dim 5120))
         (eff-blk  (choose-fwht-block eff-dim hadamard-block))
         (can-spec? (and (fx= (fxmodulo eff-dim 256) 0)
                         (memv eff-blk '(32 64 128 256 512 1024))))
         (op-name  (if is-res? "residual_rmsnorm_fwht_f32" "rmsnorm_fwht_f32"))
         (fn-name  (string-append (if is-res? "kont_staged_res_rmsnorm_fwht_h" "kont_staged_rmsnorm_fwht_h")
                                  (number->string eff-dim) "_b" (number->string eff-blk)))
         (params   (if is-res?
                     '(((device float*) X (buffer 0))
                       ((device const float*) Add (buffer 1))
                       ((device const float*) weight (buffer 2))
                       ((device const float*) signs (buffer 3))
                       ((device float*) Y (buffer 4))
                       ((device float*) Y_rot (buffer 5))
                       ((constant Qwen35RmsFwhtParams&) p (buffer 6))
                       (uint b threadgroup_position_in_grid)
                       (uint tid thread_index_in_threadgroup))
                     '(((device const float*) X (buffer 0))
                       ((device const float*) weight (buffer 1))
                       ((device const float*) signs (buffer 2))
                       ((device float*) Y (buffer 3))
                       ((device float*) Y_rot (buffer 4))
                       ((constant Qwen35RmsFwhtParams&) p (buffer 5))
                       (uint b threadgroup_position_in_grid)
                       (uint tid thread_index_in_threadgroup))))
         (spec-block
           (if can-spec?
             `((if (and (== (field p H) ,eff-dim) (== (field p block) ,eff-blk))
                 ((decl float partial 0.0)
                  (pragma-unroll 4)
                  (for (decl uint i tid) (< i ,eff-dim) (+= i 256)
                    ,@(%rms-load-stmts 'i is-res? #f))
                  (set! (ref sdata tid) partial)
                  (simd-tree-reduce-256 sdata tid)
                  (decl float inv_rms (/ 1.0 (call sqrt (+ (/ (ref sdata 0) (call float ,eff-dim)) (field p eps)))))
                  (decl float inv_sqrt (/ 1.0 (call sqrt (call float ,eff-blk))))
                  (decl uint lane (bit-and tid 31))
                  ,@(%fwht-specialized-finish eff-dim eff-blk))))
             '()))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (using metal)
              (struct Qwen35RmsFwhtParams (uint B) (uint H) (float eps) (uint block))
              ,(%fwht-simd32-helper)
              (kernel ,fn-name ,params
                (if (>= b (field p B)) ((return)))
                (tg-array float sdata 256)
                (tg-array float fbuf 1024)
                (decl ulong base (* (call ulong b) (call ulong (field p H))))
                ,@spec-block
                (decl float partial 0.0)
                (pragma-unroll 4)
                (for (decl uint i tid) (< i (field p H)) (+= i 256)
                  ,@(%rms-load-stmts 'i is-res? #f))
                (set! (ref sdata tid) partial)
                ,@(if is-res? '((dev-barrier)) '())
                (simd-tree-reduce-256 sdata tid)
                (decl float inv_rms (/ 1.0 (call sqrt (+ (/ (ref sdata 0) (call float (field p H))) (field p eps)))))
                (decl uint blk (field p block))
                (decl float inv_sqrt (/ 1.0 (call sqrt (call float blk))))
                (decl uint half_blk (shr blk 1))
                (decl uint lane (bit-and tid 31))
                ,@(%fwht-generic-finish)))))
    (finalize-staged-kernel op-name fn-name eff-dim eff-blk ir #t)))

(def (stage-msl-rmsnorm-fwht-fused (dim : :fixnum) (hadamard-block : :fixnum := 0)) => staged-msl-kernel
  (%stage-msl-fwht-common dim hadamard-block #f))

(def (stage-msl-residual-rmsnorm-fwht-fused (dim : :fixnum) (hadamard-block : :fixnum := 0)) => staged-msl-kernel
  (%stage-msl-fwht-common dim hadamard-block #t))

;;; =========================================================================
;;; 7. Specialized 0-ULP Fused `gdn_v_perm_fwht_f32`
;;; =========================================================================

(def (%gdn-load-fast-d128-r2-stmts i-expr write-grouped?)
  `((decl uint col (+ base_col ,i-expr))
    (decl uint dst_h (shr col 7))
    (decl uint d (bit-and col 127))
    (decl uint src_h (+ (* (bit-and dst_h 1) (field p n_k)) (shr dst_h 1)))
    (decl float v (ref src_tiled (+ row_base (* (call ulong src_h) (ul 128)) (call ulong d))))
    ,@(if write-grouped?
        `((set! (ref dst_grouped (+ row_off ,i-expr)) v))
        '())
    (decl float sv (* v (ref signs col)))))

(def (%gdn-load-signed-stmts i-expr)
  `((decl uint col (+ base_col ,i-expr))
    (decl float v)
    (if fast_d128_r2
      ((decl uint dst_h (shr col 7))
       (decl uint d (bit-and col 127))
       (decl uint src_h (+ (* (bit-and dst_h 1) (field p n_k)) (shr dst_h 1)))
       (set! v (ref src_tiled (+ row_base (* (call ulong src_h) (ul 128)) (call ulong d)))))
      ((decl uint dst_h (/ col (field p d_v)))
       (decl uint d (% col (field p d_v)))
       (decl uint src_h (?: do_perm (+ (* (% dst_h rep) (field p n_k)) (/ dst_h rep)) dst_h))
       (set! v (ref src_tiled (+ row_base (* (call ulong src_h) (call ulong (field p d_v))) (call ulong d))))))
    (if (!= (field p write_grouped) 0)
      ((set! (ref dst_grouped (+ row_off ,i-expr)) v)))
    (decl float sv (* v (ref signs col)))))

(def (%gdn-specialized-body (eff-blk : :fixnum))
  (let ((store-rot (lambda (v off) `(set! (ref dst_rot (+ row_off ,off)) (* ,v inv_sqrt)))))
    (cond
      ((fx= eff-blk 1024)
       `((if (and (== (field p block) 1024) (== tg_size 256))
           ((decl float inv_sqrt (/ 1.0 (call sqrt (call float 1024))))
            (if fast_d128_r2
              ((if (!= (field p write_grouped) 0)
                 ((unroll-for k 4
                    (decl uint i (+ tid (shl k 8)))
                    ,@(%gdn-load-fast-d128-r2-stmts 'i #t)
                    (set! (ref fbuf i) (call kont_staged_fwht_simd32 sv lane))))
                 ((unroll-for k 4
                    (decl uint i (+ tid (shl k 8)))
                    ,@(%gdn-load-fast-d128-r2-stmts 'i #f)
                    (set! (ref fbuf i) (call kont_staged_fwht_simd32 sv lane))))))
              ((unroll-for k 4
                 (decl uint i (+ tid (shl k 8)))
                 ,@(%gdn-load-signed-stmts 'i)
                 (set! (ref fbuf i) (call kont_staged_fwht_simd32 sv lane)))))
            (tg-barrier)
            ,@(map (lambda (s) (%emit-fwht-tg-stage-large s 2)) '(5 6 7))
            ,(%emit-fwht-radix4-1024 store-rot)
            (return)))))
      ((fx= eff-blk 512)
       `((if (and (== (field p block) 512) (== tg_size 256))
           ((decl float inv_sqrt (/ 1.0 (call sqrt (call float 512))))
            (unroll-for k 2
              (decl uint i (+ tid (shl k 8)))
              ,@(%gdn-load-signed-stmts 'i)
              (set! (ref fbuf i) (call kont_staged_fwht_simd32 sv lane)))
            (tg-barrier)
            ,@(map (lambda (s) (%emit-fwht-tg-stage-large s 1)) '(5 6 7))
            ,(%emit-fwht-radix2-finish 'tid 256 store-rot)
            (return)))))
      ((fx= eff-blk 32)
       `((if (and (== (field p block) 32) (== tg_size 32))
           ((decl float inv_sqrt (/ 1.0 (call sqrt (call float 32))))
            ,@(%gdn-load-signed-stmts 'tid)
            (decl float w (call kont_staged_fwht_simd32 sv lane))
            (set! (ref dst_rot (+ row_off tid)) (* w inv_sqrt))
            (return)))))
      ((memv eff-blk '(64 128 256))
       (let ((half-b (fxarithmetic-shift-right eff-blk 1)))
         `((if (and (== (field p block) ,eff-blk) (== tg_size ,eff-blk))
             ((decl float inv_sqrt (/ 1.0 (call sqrt (call float ,eff-blk))))
              ,@(%gdn-load-signed-stmts 'tid)
              (set! (ref fbuf tid) (call kont_staged_fwht_simd32 sv lane))
              (tg-barrier)
              ,@(%emit-fwht-mid-stages eff-blk 'tid #f)
              (if (< tid ,half-b) (,(%emit-fwht-radix2-finish 'tid half-b store-rot)))
              (return))))))
      (else '()))))

(def (stage-msl-gdn-v-perm-fwht-fused (width : :fixnum) (hadamard-block : :fixnum := 0))
  => staged-msl-kernel
  (let* ((eff-w   (if (and (fx>= width 32) (fx= (fxmodulo width 32) 0)) width 4096))
         (eff-blk (choose-fwht-block eff-w hadamard-block))
         (fn-name (string-append "kont_staged_gdn_v_perm_fwht_w"
                                 (number->string eff-w) "_b" (number->string eff-blk)))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (using metal)
              (struct Qwen35GdnPermFwhtParams
                (uint B) (uint n_k) (uint n_v) (uint d_v) (uint block) (uint write_grouped))
              ,(%fwht-simd32-helper)
              (kernel ,fn-name
                (((device const float*) src_tiled (buffer 0))
                 ((device const float*) signs (buffer 1))
                 ((device float*) dst_grouped (buffer 2))
                 ((device float*) dst_rot (buffer 3))
                 ((constant Qwen35GdnPermFwhtParams&) p (buffer 4))
                 (uint2 tgp threadgroup_position_in_grid)
                 (uint2 tid2 thread_position_in_threadgroup)
                 (uint2 tgd2 threads_per_threadgroup))
                (decl uint blk_idx (field tgp x))
                (decl uint b (field tgp y))
                (decl uint tid (field tid2 x))
                (decl uint tg_size (field tgd2 x))
                (decl uint width (* (field p n_v) (field p d_v)))
                (decl uint n_blks (/ width (field p block)))
                (if (or (>= blk_idx n_blks) (>= b (field p B))) ((return)))
                (tg-array float fbuf 1024)
                (decl uint base_col (* blk_idx (field p block)))
                (decl ulong row_base (* (call ulong b) (call ulong width)))
                (decl ulong row_off (+ row_base (call ulong base_col)))
                (decl bool do_perm (and (> (field p n_k) 0) (< (field p n_k) (field p n_v))
                                        (== (% (field p n_v) (field p n_k)) 0)))
                (decl uint rep (?: do_perm (/ (field p n_v) (field p n_k)) 1))
                (decl bool fast_d128_r2 (and (== (field p d_v) 128) do_perm (== rep 2)))
                (decl uint lane (bit-and tid 31))
                ,@(%gdn-specialized-body eff-blk)
                (for (decl uint i tid) (< i (field p block)) (+= i tg_size)
                  ,@(%gdn-load-signed-stmts 'i)
                  (set! (ref fbuf i) (?: (>= (field p block) 32) (call kont_staged_fwht_simd32 sv lane) sv)))
                (tg-barrier)
                (decl uint half_blk (shr (field p block) 1))
                (decl uint h_start (?: (>= (field p block) 32) 32 1))
                ,(%emit-fwht-generic-tg-loop 'h_start '(field p block) 'half_blk 'tg_size)
                (decl float inv_sqrt (/ 1.0 (call sqrt (call float (field p block)))))
                (for (decl uint i tid) (< i (field p block)) (+= i tg_size)
                  (set! (ref dst_rot (+ row_off i)) (* (ref fbuf i) inv_sqrt)))))))
    (finalize-staged-kernel "gdn_v_perm_fwht_f32" fn-name eff-w eff-blk ir #t)))

;;; =========================================================================
;;; 8. Specialized 0-ULP Standalone `fwht_f32` (27B F=17408 / q_dim=6144 / H=5120)
;;; =========================================================================

(def (%fwht-store-val val-expr idx-expr inv?)
  (if inv?
    `(* (* ,val-expr inv_sqrt) (ref signs (+ base_col ,idx-expr)))
    `(* ,val-expr inv_sqrt)))

(def (%fwht-load-val idx-expr inv?)
  (if inv?
    `(ref src (+ row_off ,idx-expr))
    `(* (ref src (+ row_off ,idx-expr)) (ref signs (+ base_col ,idx-expr)))))

(def (%fwht-standalone-branch (eff-blk : :fixnum) (inv? : :boolean))
  (let ((store-dst (lambda (v off) `(set! (ref dst (+ row_off ,off)) ,(%fwht-store-val v off inv?)))))
    (cond
      ((fx= eff-blk 1024)
       `((unroll-for k 4
           (decl uint i (+ tid (shl k 8)))
           (set! (ref fbuf i) (call kont_staged_fwht_simd32 ,(%fwht-load-val 'i inv?) lane)))
         (tg-barrier)
         ,@(map (lambda (s) (%emit-fwht-tg-stage-large s 2)) '(5 6 7))
         ,(%emit-fwht-radix4-1024 store-dst)))
      ((fx= eff-blk 512)
       `((unroll-for k 2
           (decl uint i (+ tid (shl k 8)))
           (set! (ref fbuf i) (call kont_staged_fwht_simd32 ,(%fwht-load-val 'i inv?) lane)))
         (tg-barrier)
         ,@(map (lambda (s) (%emit-fwht-tg-stage-large s 1)) '(5 6 7))
         ,(%emit-fwht-radix2-finish 'tid 256 store-dst)))
      ((fx= eff-blk 32)
       `((decl float w (call kont_staged_fwht_simd32 ,(%fwht-load-val 'tid inv?) lane))
         ,(store-dst 'w 'tid)))
      (else
       (let ((half-b (fxarithmetic-shift-right eff-blk 1)))
         `((set! (ref fbuf tid) (call kont_staged_fwht_simd32 ,(%fwht-load-val 'tid inv?) lane))
           (tg-barrier)
           ,@(%emit-fwht-mid-stages eff-blk 'tid #f)
           (if (< tid ,half-b) (,(%emit-fwht-radix2-finish 'tid half-b store-dst)))))))))

(def (stage-msl-fwht-f32 (width : :fixnum) (hadamard-block : :fixnum := 0))
  => staged-msl-kernel
  (let* ((eff-w   (if (and (fx>= width 32) (fx= (fxmodulo width 32) 0)) width 17408))
         (eff-blk (choose-fwht-block eff-w hadamard-block))
         (eff-tg  (if (fx> eff-blk 256) 256 eff-blk))
         (can-spec? (memv eff-blk '(32 64 128 256 512 1024)))
         (fn-name (string-append "kont_staged_fwht_w" (number->string eff-w) "_b" (number->string eff-blk)))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (using metal)
              (struct LoopFwhtParams (uint B) (uint width) (uint block) (uint inverse))
              ,(%fwht-simd32-helper)
              (kernel ,fn-name
                (((device const float*) src (buffer 0))
                 ((device const float*) signs (buffer 1))
                 ((device float*) dst (buffer 2))
                 ((constant LoopFwhtParams&) p (buffer 3))
                 (uint2 tgp threadgroup_position_in_grid)
                 (uint2 tid2 thread_position_in_threadgroup)
                 (uint2 tgd2 threads_per_threadgroup)
                 (uint lane thread_index_in_simdgroup))
                (decl uint blk_idx (field tgp x))
                (decl uint b (field tgp y))
                (decl uint tid (field tid2 x))
                (decl uint tg_size (field tgd2 x))
                (decl uint n_blks (/ (field p width) (field p block)))
                (if (or (>= blk_idx n_blks) (>= b (field p B))) ((return)))
                (tg-array float fbuf 1024)
                (decl uint base_col (* blk_idx (field p block)))
                (decl ulong row_off (+ (* (call ulong b) (call ulong (field p width))) (call ulong base_col)))
                ,@(if can-spec?
                    `((if (and (== (field p block) ,eff-blk) (== tg_size ,eff-tg))
                        ((decl float inv_sqrt (/ 1.0 (call sqrt (call float ,eff-blk))))
                         (if (== (field p inverse) 0)
                           ,(%fwht-standalone-branch eff-blk #f)
                           ,(%fwht-standalone-branch eff-blk #t))
                         (return))))
                    '())
                (decl uint h_start 1)
                (if (and (>= (field p block) 32) (== (bit-and tg_size 31) 0))
                  ((for (decl uint i tid) (< i (field p block)) (+= i tg_size)
                     (decl float v (ref src (+ row_off i)))
                     (if (== (field p inverse) 0) ((set! v (* v (ref signs (+ base_col i))))))
                     (set! (ref fbuf i) (call kont_staged_fwht_simd32 v lane)))
                   (tg-barrier)
                   (set! h_start 32))
                  ((for (decl uint i tid) (< i (field p block)) (+= i tg_size)
                     (decl float v (ref src (+ row_off i)))
                     (if (== (field p inverse) 0) ((set! v (* v (ref signs (+ base_col i))))))
                     (set! (ref fbuf i) v))
                   (tg-barrier)))
                (decl uint half_blk (shr (field p block) 1))
                ,(%emit-fwht-generic-tg-loop 'h_start '(field p block) 'half_blk 'tg_size)
                (decl float inv_sqrt (/ 1.0 (call sqrt (call float (field p block)))))
                (for (decl uint i tid) (< i (field p block)) (+= i tg_size)
                  (decl float v (* (ref fbuf i) inv_sqrt))
                  (if (!= (field p inverse) 0) ((set! v (* v (ref signs (+ base_col i))))))
                  (set! (ref dst (+ row_off i)) v))))))
    (finalize-staged-kernel "fwht_f32" fn-name eff-w eff-blk ir #t)))

;;; 27B GQA Fused Sigmoid Gate + Blockwise Signed FWHT (16x/tok T=1, 24x/tok T=3):
;;; fuses `sigmoid_gate` + `fwht` into a single Radix-4 `blk=1024` dispatch, skipping
;;; intermediate `buf_XB` writes completely when `write_unrot == 0` (Base 27B T=1).
(def (%sig-gate-load-stmts idx-expr)
  `((decl float y (* (ref x_inout (+ row_off ,idx-expr))
                     (/ 1.0 (+ 1.0 (call exp (neg (ref gate (+ row_off ,idx-expr))))))))
    (if (!= (field p write_unrot) 0) ((set! (ref x_inout (+ row_off ,idx-expr)) y)))
    (set! (ref fbuf ,idx-expr)
          (call kont_staged_fwht_simd32 (* y (ref signs (+ base_col ,idx-expr))) lane))))

(def (%sig-gate-fwht-spec-branch eff-blk)
  (let ((store-dst (lambda (v off) `(set! (ref dst_rot (+ row_off ,off)) (* ,v inv_sqrt)))))
    (cond
      ((fx= eff-blk 1024)
       `((unroll-for k 4
           (decl uint i (+ tid (shl k 8)))
           ,@(%sig-gate-load-stmts 'i))
         (tg-barrier)
         ,@(map (lambda (s) (%emit-fwht-tg-stage-large s 2)) '(5 6 7))
         ,(%emit-fwht-radix4-1024 store-dst)))
      ((fx= eff-blk 512)
       `((unroll-for k 2
           (decl uint i (+ tid (shl k 8)))
           ,@(%sig-gate-load-stmts 'i))
         (tg-barrier)
         ,@(map (lambda (s) (%emit-fwht-tg-stage-large s 1)) '(5 6 7))
         ,(%emit-fwht-radix2-finish 'tid 256 store-dst)))
      ((fx= eff-blk 32)
       `((decl float y (* (ref x_inout (+ row_off tid))
                          (/ 1.0 (+ 1.0 (call exp (neg (ref gate (+ row_off tid))))))))
         (if (!= (field p write_unrot) 0) ((set! (ref x_inout (+ row_off tid)) y)))
         (decl float w (call kont_staged_fwht_simd32 (* y (ref signs (+ base_col tid))) lane))
         ,(store-dst 'w 'tid)))
      (else
       (let ((half-b (fxarithmetic-shift-right eff-blk 1)))
         `(,@(%sig-gate-load-stmts 'tid)
           (tg-barrier)
           ,@(%emit-fwht-mid-stages eff-blk 'tid #f)
           (if (< tid ,half-b) (,(%emit-fwht-radix2-finish 'tid half-b store-dst)))))))))

(def (stage-msl-sigmoid-gate-fwht-fused (width : :fixnum) (hadamard-block : :fixnum := 0))
  => staged-msl-kernel
  (let* ((eff-w   (if (and (fx>= width 32) (fx= (fxmodulo width 32) 0)) width 6144))
         (eff-blk (choose-fwht-block eff-w hadamard-block))
         (eff-tg  (if (fx> eff-blk 256) 256 eff-blk))
         (can-spec? (memv eff-blk '(32 64 128 256 512 1024)))
         (fn-name (string-append "kont_staged_sigmoid_gate_fwht_w" (number->string eff-w) "_b" (number->string eff-blk)))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (using metal)
              (struct Qwen35SigGateFwhtParams (uint B) (uint width) (uint block) (uint write_unrot))
              ,(%fwht-simd32-helper)
              (kernel ,fn-name
                (((device float*) x_inout (buffer 0))
                 ((device const float*) gate (buffer 1))
                 ((device const float*) signs (buffer 2))
                 ((device float*) dst_rot (buffer 3))
                 ((constant Qwen35SigGateFwhtParams&) p (buffer 4))
                 (uint2 tgp threadgroup_position_in_grid)
                 (uint2 tid2 thread_position_in_threadgroup)
                 (uint2 tgd2 threads_per_threadgroup)
                 (uint lane thread_index_in_simdgroup))
                (decl uint blk_idx (field tgp x))
                (decl uint b (field tgp y))
                (decl uint tid (field tid2 x))
                (decl uint tg_size (field tgd2 x))
                (decl uint n_blks (/ (field p width) (field p block)))
                (if (or (>= blk_idx n_blks) (>= b (field p B))) ((return)))
                (tg-array float fbuf 1024)
                (decl uint base_col (* blk_idx (field p block)))
                (decl ulong row_off (+ (* (call ulong b) (call ulong (field p width))) (call ulong base_col)))
                ,@(if can-spec?
                    `((if (and (== (field p block) ,eff-blk) (== tg_size ,eff-tg))
                        ((decl float inv_sqrt (/ 1.0 (call sqrt (call float ,eff-blk))))
                         ,@(%sig-gate-fwht-spec-branch eff-blk)
                         (return))))
                    '())
                (decl uint h_start 1)
                (for (decl uint i tid) (< i (field p block)) (+= i tg_size)
                  (decl float y (* (ref x_inout (+ row_off i))
                                   (/ 1.0 (+ 1.0 (call exp (neg (ref gate (+ row_off i))))))))
                  (if (!= (field p write_unrot) 0) ((set! (ref x_inout (+ row_off i)) y)))
                  (decl float s (* y (ref signs (+ base_col i))))
                  (if (and (>= (field p block) 32) (== (bit-and tg_size 31) 0))
                    ((set! (ref fbuf i) (call kont_staged_fwht_simd32 s lane)))
                    ((set! (ref fbuf i) s))))
                (tg-barrier)
                (if (and (>= (field p block) 32) (== (bit-and tg_size 31) 0))
                  ((set! h_start 32)))
                (decl uint half_blk (shr (field p block) 1))
                ,(%emit-fwht-generic-tg-loop 'h_start '(field p block) 'half_blk 'tg_size)
                (decl float inv_sqrt (/ 1.0 (call sqrt (call float (field p block)))))
                (for (decl uint i tid) (< i (field p block)) (+= i tg_size)
                  (set! (ref dst_rot (+ row_off i)) (* (ref fbuf i) inv_sqrt)))))))
    (finalize-staged-kernel "sigmoid_gate_fwht_f32" fn-name eff-w eff-blk ir #t)))

;;; Deliberate non-0-ULP negative-control mutant to prove fail-closed
;;; rejection in isolated OS subprocess evaluation.
(def (stage-msl-negative-mutant-rmsnorm (dim : :fixnum)) => staged-msl-kernel
  (let* ((eff-dim (if (fx> dim 0) dim 512))
         (fn-name (string-append "kont_staged_mutant_rmsnorm_h" (number->string eff-dim)))
         (ir
           `(msl-unit
              (include <metal_stdlib>)
              (using metal)
              (struct RmsParams (uint B) (uint H) (float eps))
              (kernel ,fn-name
                (((device const float*) X (buffer 0))
                 ((device const float*) weight (buffer 1))
                 ((device float*) Y (buffer 2))
                 ((constant RmsParams&) p (buffer 3))
                 (uint b threadgroup_position_in_grid)
                 (uint tid thread_index_in_threadgroup))
                (if (>= b (field p B)) ((return)))
                (decl ulong base (* (call ulong b) (call ulong (field p H))))
                (for (decl uint i tid) (< i (field p H)) (+= i 256)
                  (set! (ref Y (+ base i)) (* (ref X (+ base i)) 0.5 (ref weight i))))))))
    (finalize-staged-kernel "rmsnorm_f32" fn-name eff-dim 0 ir #t)))

;;; Synthesize the complete model-specialized MSL staging suite for `(hidden-dim n-heads state-kind [head-dim])`.
(def (stage-msl-suite-for-model (hidden-dim : :fixnum)
                                (n-heads : :fixnum)
                                (state-kind : :fixnum)
                                (head-dim : :fixnum := 128))
  => :list
  (let* ((eff-hd (if (fx> head-dim 0) head-dim (if (fx= state-kind 2) 256 128)))
         (core (list (stage-msl-rmsnorm-f32 hidden-dim)
                     (stage-msl-residual-rmsnorm-f32 hidden-dim)
                     (stage-msl-head-rmsnorm-f32 eff-hd)
                     (stage-msl-rmsnorm-fwht-fused hidden-dim 0)
                     (stage-msl-residual-rmsnorm-fwht-fused hidden-dim 0)
                     (stage-msl-gdn-v-perm-fwht-fused hidden-dim 0)
                     (stage-msl-sigmoid-gate-fwht-fused hidden-dim 0)
                     (stage-msl-fwht-f32 hidden-dim 0))))
    (if (and (fx= state-kind 0) (fx> n-heads 0) (fx= (fxmodulo n-heads 2) 0))
      (append core (list (stage-msl-flash-gqa-s8-merge n-heads 64)))
      core)))
