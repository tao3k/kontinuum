;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hygienic Pure-Scheme GPU-DSL AST Synthesizer for NVIDIA Hardware-Ceiling
;;; Coalesced `uint32` + `Q8_1` + `__dp4a` Quantized Kernels (`Q4_0`, `Q4_1`,
;;; `Q4_K`, `Q6_K`) with Optional `VCE-1` Shannon Vocab-Cluster Pruning
;;; (`runtime/inference-engine/features/cuda/ast/dp4a-quant-kernels.ss`).
;;;
;;; Strictly ZERO raw shader strings, ZERO FP16 accumulators (`Audit0ULP` clean),
;;; ZERO hardcoded GPU SKUs: lowers declarative `gpu-dsl-unit` S-expressions
;;; through `compiler/abi/c/tree.ss` + `c-tree-validate!` + `c-tree-audit-0ulp-report`.

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/compiler/abi/c-ast)

(export build-cuda-dp4a-quant-kernels-cst
        render-cuda-dp4a-quant-kernels-source)

(declare (block) (standard-bindings) (extended-bindings))

(def (%emit-warp-reduce-4rows) => :list
  (apply append
    (map (lambda (d)
           (list
             (gpu-dsl-stmt #t (set! a0 (fadd-rn a0 (warp-shfl-down a0 (u ,d)))))
             (gpu-dsl-stmt #t (when (> rows (u 1)) (set! a1 (fadd-rn a1 (warp-shfl-down a1 (u ,d))))))
             (gpu-dsl-stmt #t (when (> rows (u 2)) (set! a2 (fadd-rn a2 (warp-shfl-down a2 (u ,d))))))
             (gpu-dsl-stmt #t (when (> rows (u 3)) (set! a3 (fadd-rn a3 (warp-shfl-down a3 (u ,d))))))))
         '(16 8 4 2 1))))

(def (%emit-write-4rows) => :list
  (gpu-dsl-stmts #t
    (when (== lane (u 0))
      (set! (ref Y (+ (* (call ulong p0) (call ulong (field p N))) (call ulong r))) a0)
      (when (> rows (u 1))
        (set! (ref Y (+ (* (call ulong (+ p0 (u 1))) (call ulong (field p N))) (call ulong r))) a1))
      (when (> rows (u 2))
        (set! (ref Y (+ (* (call ulong (+ p0 (u 2))) (call ulong (field p N))) (call ulong r))) a2))
      (when (> rows (u 3))
        (set! (ref Y (+ (* (call ulong (+ p0 (u 3))) (call ulong (field p N))) (call ulong r))) a3)))))

(def (%wrap-row-accum m-idx body) => :list
  (if (fx= m-idx 0)
    (list (gpu-dsl-stmt #t (scope ,@body)))
    (list (gpu-dsl-stmt #t (when (> rows (u ,m-idx)) ,@body)))))

(def (%emit-4rows fn) => :list
  (apply append (map (lambda (p) (fn (car p) (cdr p))) '((a0 . 0) (a1 . 1) (a2 . 2) (a3 . 3)))))

(def (%emit-q4-row-accum q4-1? acc-sym m-idx) => :list
  (let* ((acc (c-ident acc-sym))
         (body
           (gpu-dsl-stmts #t
             (decl ulong qoff (* (+ (* (call ulong (+ p0 (u ,m-idx))) (call ulong nblk))
                                    (call ulong (+ b0 bl)))
                                 (call ulong (u 10))))
             (decl int dot (call __dp4a vlo (ref Q8 (+ qoff (call ulong qi)))
                                 (call __dp4a vhi (ref Q8 (+ (+ qoff (u 4)) (call ulong qi))) (int 0))))
             (decl float dx (call __int_as_float (ref Q8 (+ qoff (u 8)))))
             (decl float sx (call __int_as_float (ref Q8 (+ qoff (u 9)))))
             ,(if q4-1?
                (gpu-dsl-stmt #t
                  (decl float term (?: (== qi (u 0))
                                       (fma mw sx (* (* dw dx) (cast float dot)))
                                       (* (* dw dx) (cast float dot)))))
                (gpu-dsl-stmt #t
                  (decl float term (?: (== qi (u 0))
                                       (* dw (- (* dx (cast float dot)) (* (f 8.0) sx)))
                                       (* (* dw dx) (cast float dot))))))
             (set! ,acc (fadd-rn ,acc term)))))
    (%wrap-row-accum m-idx body)))

(def (%emit-q4-k-row-accum acc-sym m-idx) => :list
  (let* ((acc (c-ident acc-sym))
         (body
           (gpu-dsl-stmts #t
             (decl ulong qbase (* (+ (* (call ulong (+ p0 (u ,m-idx))) (call ulong nq8))
                                     (call ulong (+ (shl (+ b0 sb) (u 3)) (shl g (u 1)))))
                                  (call ulong (u 10))))
             (decl ulong qlo (+ qbase (call ulong (shl qi (u 1)))))
             (decl ulong qhi (+ (+ qbase (u 10)) (call ulong (shl qi (u 1)))))
             (decl int dlo (call __dp4a vlo0 (ref Q8 qlo)
                                 (call __dp4a vlo1 (ref Q8 (+ qlo (u 1))) (int 0))))
             (decl int dhi (call __dp4a vhi0 (ref Q8 qhi)
                                 (call __dp4a vhi1 (ref Q8 (+ qhi (u 1))) (int 0))))
             (decl float dx0 (call __int_as_float (ref Q8 (+ qbase (u 8)))))
             (decl float sx0 (call __int_as_float (ref Q8 (+ qbase (u 9)))))
             (decl float dx1 (call __int_as_float (ref Q8 (+ qbase (u 18)))))
             (decl float sx1 (call __int_as_float (ref Q8 (+ qbase (u 19)))))
             (decl float t0 (?: (== qi (u 0))
                                (- (* (* scl dx0) (cast float dlo)) (* mnl sx0))
                                (* (* scl dx0) (cast float dlo))))
             (decl float t1 (?: (== qi (u 0))
                                (- (* (* sch dx1) (cast float dhi)) (* mnh sx1))
                                (* (* sch dx1) (cast float dhi))))
             (set! ,acc (fadd-rn ,acc (fadd-rn t0 t1))))))
    (%wrap-row-accum m-idx body)))

(def (%emit-q6-k-row-accum acc-sym m-idx) => :list
  (let* ((acc (c-ident acc-sym))
         (body
           (gpu-dsl-stmts #t
             (decl ulong qb0 (* (+ (* (call ulong (+ p0 (u ,m-idx))) (call ulong nq8))
                                   (call ulong (+ (shl (+ b0 sb) (u 3)) (shl h (u 2)))))
                                (call ulong (u 10))))
             (decl int x0 (ref Q8 (+ qb0 (call ulong qi))))
             (decl int x1 (ref Q8 (+ (+ qb0 (u 10)) (call ulong qi))))
             (decl int x2 (ref Q8 (+ (+ qb0 (u 20)) (call ulong qi))))
             (decl int x3 (ref Q8 (+ (+ qb0 (u 30)) (call ulong qi))))
             (decl int ones (int 16843009))
             (decl int d0 (- (call __dp4a q1 x0 (int 0)) (shl (call __dp4a ones x0 (int 0)) (u 5))))
             (decl int d1 (- (call __dp4a q2 x1 (int 0)) (shl (call __dp4a ones x1 (int 0)) (u 5))))
             (decl int d2 (- (call __dp4a q3 x2 (int 0)) (shl (call __dp4a ones x2 (int 0)) (u 5))))
             (decl int d3 (- (call __dp4a q4 x3 (int 0)) (shl (call __dp4a ones x3 (int 0)) (u 5))))
             (decl float p_sum
               (fadd-rn (fadd-rn (* (* s0 (call __int_as_float (ref Q8 (+ qb0 (u 8))))) (cast float d0))
                                 (* (* s2 (call __int_as_float (ref Q8 (+ qb0 (u 18))))) (cast float d1)))
                        (fadd-rn (* (* s4 (call __int_as_float (ref Q8 (+ qb0 (u 28))))) (cast float d2))
                                 (* (* s6 (call __int_as_float (ref Q8 (+ qb0 (u 38))))) (cast float d3)))))
             (set! ,acc (fadd-rn ,acc p_sum)))))
    (%wrap-row-accum m-idx body)))

(def (build-cuda-dp4a-quant-kernels-cst)
  (let ((cst
          (gpu-dsl-unit portable #t
            (struct Q8QuantP  (uint M) (uint K))
            (struct Dp4aGemmP (uint N) (uint K) (uint M) (uint vce_stride))

            (inline-fn uint kont_wsh_u8 (((const uint*) w) (uint bo))
              (return (bit-and (shr (ref w (shr bo (u 2))) (shl (bit-and bo (u 3)) (u 3))) (u 255))))

            (inline-fn uint kont_wsh_u32_even (((const uint*) w) (uint bo))
              (decl uint wi (shr bo (u 2)))
              (when (== (bit-and bo (u 2)) (u 0)) (return (ref w wi)))
              (return (bit-or (shr (ref w wi) (u 16)) (shl (ref w (+ wi (u 1))) (u 16)))))

            (inline-fn float kont_s8_from_wsh (((const uint*) w) (uint bo))
              (decl uint u (call kont_wsh_u8 w bo))
              (return (cast float (?: (>= u (u 128)) (- (cast int u) (int 256)) (cast int u)))))

            (inline-fn uint kont_q4k_sc (((const uint*) w) (uint sb_bo) (uint j))
              (decl uint off (+ sb_bo (u 4)))
              (when (< j (u 4)) (return (bit-and (call kont_wsh_u8 w (+ off j)) (u 63))))
              (return (bit-or (bit-and (call kont_wsh_u8 w (+ off (+ j (u 4)))) (u 15))
                              (shl (shr (call kont_wsh_u8 w (+ off (- j (u 4)))) (u 6)) (u 4)))))

            (inline-fn uint kont_q4k_mn (((const uint*) w) (uint sb_bo) (uint j))
              (decl uint off (+ sb_bo (u 4)))
              (when (< j (u 4)) (return (bit-and (call kont_wsh_u8 w (+ off (+ j (u 4)))) (u 63))))
              (return (bit-or (shr (call kont_wsh_u8 w (+ off (+ j (u 4)))) (u 4))
                              (shl (shr (call kont_wsh_u8 w (+ off j)) (u 6)) (u 4)))))

            ;; 1. Fast 1-warp/32-elem `F32 -> Q8_1` (40B = 10 ints: qs[0..7], d, s)
            (kernel kont_cuda_quantize_q8_1_f32
              (((device const float*) X  (buffer 0)) ((device int*) Q8 (buffer 1))
               ((constant Q8QuantP&)  p  (buffer 2))
               (uint2 tid thread_position_in_threadgroup) (uint2 gid threadgroup_position_in_grid))
              (decl uint b (field gid x)) (decl uint row (field gid y)) (decl uint lane (field tid x))
              (decl uint nblk (shr (field p K) (u 5)))
              (when (or (>= b nblk) (>= row (field p M))) (return))
              (decl float v (ref X (+ (* (call ulong row) (call ulong (field p K)))
                                      (call ulong (+ (shl b (u 5)) lane)))))
              (decl float amax (call fabsf v))
              ,@(map (lambda (d) (gpu-dsl-stmt #t (set! amax (call fmaxf amax (warp-shfl-xor amax (u ,d)))))) '(16 8 4 2 1))
              (decl float d  (/ amax (f 127.0)))
              (decl float id (?: (> amax (f 0.0)) (/ (f 127.0) amax) (f 0.0)))
              (decl int   qi (cast int (call rintf (* v id))))
              (when (> qi (int 127))  (set! qi (int 127)))
              (when (< qi (int -127)) (set! qi (int -127)))
              (decl int sq qi)
              ,@(map (lambda (d) (gpu-dsl-stmt #t (set! sq (+ sq (warp-shfl-down sq (u ,d)))))) '(16 8 4 2 1))
              (decl uint bv (bit-and (cast uint qi) (u 255)))
              (decl uint b1 (warp-shfl-down bv (u 1)))
              (decl uint b2 (warp-shfl-down bv (u 2)))
              (decl uint b3 (warp-shfl-down bv (u 3)))
              (decl ulong qbase (* (+ (* (call ulong row) (call ulong nblk)) (call ulong b)) (call ulong (u 10))))
              (when (== (bit-and lane (u 3)) (u 0))
                (set! (ref Q8 (+ qbase (call ulong (shr lane (u 2)))))
                      (cast int (bit-or bv (bit-or (shl b1 (u 8)) (bit-or (shl b2 (u 16)) (shl b3 (u 24))))))))
              (when (== lane (u 0))
                (set! (ref Q8 (+ qbase (u 8))) (call __float_as_int d))
                (set! (ref Q8 (+ qbase (u 9))) (call __float_as_int (* d (cast float sq))))))

            ;; 2. Coalesced `Q4_0` (`18B/32`, `144B = 36 u32` per warp iter) + `__dp4a`
            (kernel kont_cuda_dp4a_gemm_q4_0_f32
              (((device const uchar*) Wq (buffer 0)) ((device const int*) Q8 (buffer 1))
               ((device float*)       Y  (buffer 2)) ((constant Dp4aGemmP&) p (buffer 3))
               (uint2 tid thread_position_in_threadgroup) (uint2 gid threadgroup_position_in_grid))
              (tg-array uint wsh 144)
              (decl uint r (+ (* (field gid x) (u 4)) (field tid y))) (decl uint p0 (* (field gid y) (u 4)))
              (when (or (>= r (field p N)) (>= p0 (field p M))) (return))
              (decl uint lane (field tid x)) (decl uint rows (min2 (u 4) (- (field p M) p0)))
              (decl uint nblk (shr (field p K) (u 5))) (decl uint wbase (* (field tid y) (u 36)))
              (decl uint bl (shr lane (u 2))) (decl uint qi (bit-and lane (u 3)))
              (decl ulong rbo (* (* (call ulong r) (call ulong nblk)) (call ulong (u 18))))
              (decl float a0 (f 0.0)) (decl float a1 (f 0.0)) (decl float a2 (f 0.0)) (decl float a3 (f 0.0))
              (for (decl uint b0 (u 0)) (< b0 nblk) (+= b0 (u 8))
                (decl uint rem (min2 (u 8) (- nblk b0))) (decl uint nwords (shr (* rem (u 18)) (u 2)))
                (decl (device const uint*) w32 (cast (device const uint*) (+ Wq (+ rbo (* (call ulong b0) (call ulong (u 18)))))))
                (when (< lane nwords) (set! (ref wsh (+ wbase lane)) (call __ldg (+ w32 lane))))
                (when (< (+ lane (u 32)) nwords) (set! (ref wsh (+ wbase (+ lane (u 32)))) (call __ldg (+ w32 (+ lane (u 32))))))
                (sg-barrier)
                (when (< bl rem)
                  (decl uint bo (* bl (u 18))) (decl uint dw_w (ref wsh (+ wbase (shr bo (u 2)))))
                  (decl float dw (f16-bits-to-f32 (cast ushort (?: (== (bit-and bo (u 2)) (u 0)) (bit-and dw_w (u 65535)) (shr dw_w (u 16))))))
                  (decl uint v (call kont_wsh_u32_even (+ wsh wbase) (+ (+ bo (u 2)) (shl qi (u 2)))))
                  (decl int vlo (cast int (bit-and v (u 252645135))))
                  (decl int vhi (cast int (bit-and (shr v (u 4)) (u 252645135))))
                  ,@(%emit-4rows (lambda (a m) (%emit-q4-row-accum #f a m))))
                (sg-barrier))
              ,@(%emit-warp-reduce-4rows)
              ,@(%emit-write-4rows))

            ;; 3. Coalesced `Q4_1` (`20B/32`, `160B = 40 u32` per warp iter) + `__dp4a`
            (kernel kont_cuda_dp4a_gemm_q4_1_f32
              (((device const uchar*) Wq (buffer 0)) ((device const int*) Q8 (buffer 1))
               ((device float*)       Y  (buffer 2)) ((constant Dp4aGemmP&) p (buffer 3))
               (uint2 tid thread_position_in_threadgroup) (uint2 gid threadgroup_position_in_grid))
              (tg-array uint wsh 160)
              (decl uint r (+ (* (field gid x) (u 4)) (field tid y))) (decl uint p0 (* (field gid y) (u 4)))
              (when (or (>= r (field p N)) (>= p0 (field p M))) (return))
              (decl uint lane (field tid x)) (decl uint rows (min2 (u 4) (- (field p M) p0)))
              (decl uint nblk (shr (field p K) (u 5))) (decl uint wbase (* (field tid y) (u 40)))
              (decl uint bl (shr lane (u 2))) (decl uint qi (bit-and lane (u 3)))
              (decl ulong rbo (* (* (call ulong r) (call ulong nblk)) (call ulong (u 20))))
              (decl float a0 (f 0.0)) (decl float a1 (f 0.0)) (decl float a2 (f 0.0)) (decl float a3 (f 0.0))
              (for (decl uint b0 (u 0)) (< b0 nblk) (+= b0 (u 8))
                (decl uint rem (min2 (u 8) (- nblk b0))) (decl uint nwords (* rem (u 5)))
                (decl (device const uint*) w32 (cast (device const uint*) (+ Wq (+ rbo (* (call ulong b0) (call ulong (u 20)))))))
                (when (< lane nwords) (set! (ref wsh (+ wbase lane)) (call __ldg (+ w32 lane))))
                (when (< (+ lane (u 32)) nwords) (set! (ref wsh (+ wbase (+ lane (u 32)))) (call __ldg (+ w32 (+ lane (u 32))))))
                (sg-barrier)
                (when (< bl rem)
                  (decl uint wi (* bl (u 5))) (decl uint dm (ref wsh (+ wbase wi)))
                  (decl float dw (f16-bits-to-f32 (cast ushort (bit-and dm (u 65535)))))
                  (decl float mw (f16-bits-to-f32 (cast ushort (shr dm (u 16)))))
                  (decl uint v (ref wsh (+ wbase (+ (+ wi (u 1)) qi))))
                  (decl int vlo (cast int (bit-and v (u 252645135))))
                  (decl int vhi (cast int (bit-and (shr v (u 4)) (u 252645135))))
                  ,@(%emit-4rows (lambda (a m) (%emit-q4-row-accum #t a m))))
                (sg-barrier))
              ,@(%emit-warp-reduce-4rows)
              ,@(%emit-write-4rows))

            ;; 4. Coalesced `Q4_K` (`144B/256`, `288B = 72 u32` per warp iter) + `__dp4a`
            (kernel kont_cuda_dp4a_gemm_q4_k_f32
              (((device const uchar*) Wq (buffer 0)) ((device const int*) Q8 (buffer 1))
               ((device float*)       Y  (buffer 2)) ((constant Dp4aGemmP&) p (buffer 3))
               (uint2 tid thread_position_in_threadgroup) (uint2 gid threadgroup_position_in_grid))
              (tg-array uint wsh 288)
              (decl uint r (+ (* (field gid x) (u 4)) (field tid y))) (decl uint p0 (* (field gid y) (u 4)))
              (when (or (>= r (field p N)) (>= p0 (field p M))) (return))
              (decl uint lane (field tid x)) (decl uint rows (min2 (u 4) (- (field p M) p0)))
              (decl uint nblk (shr (field p K) (u 8))) (decl uint nq8 (shr (field p K) (u 5)))
              (decl uint wbase (* (field tid y) (u 72))) (decl uint sb (shr lane (u 4)))
              (decl uint ti (bit-and lane (u 15))) (decl uint g (shr ti (u 2))) (decl uint qi (bit-and ti (u 3)))
              (decl ulong rbo (* (* (call ulong r) (call ulong nblk)) (call ulong (u 144))))
              (decl float a0 (f 0.0)) (decl float a1 (f 0.0)) (decl float a2 (f 0.0)) (decl float a3 (f 0.0))
              (for (decl uint b0 (u 0)) (< b0 nblk) (+= b0 (u 2))
                (decl uint rem (min2 (u 2) (- nblk b0))) (decl uint nwords (* rem (u 36)))
                (decl (device const uint*) w32 (cast (device const uint*) (+ Wq (+ rbo (* (call ulong b0) (call ulong (u 144)))))))
                (when (< lane nwords) (set! (ref wsh (+ wbase lane)) (call __ldg (+ w32 lane))))
                (when (< (+ lane (u 32)) nwords) (set! (ref wsh (+ wbase (+ lane (u 32)))) (call __ldg (+ w32 (+ lane (u 32))))))
                (when (< (+ lane (u 64)) nwords) (set! (ref wsh (+ wbase (+ lane (u 64)))) (call __ldg (+ w32 (+ lane (u 64))))))
                (sg-barrier)
                (when (< sb rem)
                  (decl uint sb_w (* sb (u 36))) (decl uint sb_bo (* sb (u 144)))
                  (decl uint dm (ref wsh (+ wbase sb_w)))
                  (decl float d    (f16-bits-to-f32 (cast ushort (bit-and dm (u 65535)))))
                  (decl float dmin (f16-bits-to-f32 (cast ushort (shr dm (u 16)))))
                  (decl float scl (* d    (cast float (call kont_q4k_sc (+ wsh wbase) sb_bo (shl g (u 1))))))
                  (decl float mnl (* dmin (cast float (call kont_q4k_mn (+ wsh wbase) sb_bo (shl g (u 1))))))
                  (decl float sch (* d    (cast float (call kont_q4k_sc (+ wsh wbase) sb_bo (+ (shl g (u 1)) (u 1))))))
                  (decl float mnh (* dmin (cast float (call kont_q4k_mn (+ wsh wbase) sb_bo (+ (shl g (u 1)) (u 1))))))
                  (decl uint qw (+ (+ sb_w (u 4)) (+ (shl g (u 3)) (shl qi (u 1)))))
                  (decl uint v0 (ref wsh (+ wbase qw))) (decl uint v1 (ref wsh (+ wbase (+ qw (u 1)))))
                  (decl int vlo0 (cast int (bit-and v0 (u 252645135)))) (decl int vlo1 (cast int (bit-and v1 (u 252645135))))
                  (decl int vhi0 (cast int (bit-and (shr v0 (u 4)) (u 252645135)))) (decl int vhi1 (cast int (bit-and (shr v1 (u 4)) (u 252645135))))
                  ,@(%emit-4rows %emit-q4-k-row-accum))
                (sg-barrier))
              ,@(%emit-warp-reduce-4rows)
              ,@(%emit-write-4rows))

            ;; 5. Coalesced `Q6_K` (`210B/256`, `420B = 105 u32` per warp iter) + `__dp4a` + `VCE-1` Pruning
            (kernel kont_cuda_dp4a_gemm_q6_k_f32
              (((device const uchar*) Wq   (buffer 0)) ((device const int*) Q8   (buffer 1))
               ((device float*)       Y    (buffer 2)) ((device const uint*) Mask (buffer 3))
               ((constant Dp4aGemmP&) p    (buffer 4))
               (uint2 tid thread_position_in_threadgroup) (uint2 gid threadgroup_position_in_grid))
              (tg-array uint wsh 424)
              (decl uint r (+ (* (field gid x) (u 4)) (field tid y))) (decl uint p0 (* (field gid y) (u 4)))
              (when (or (>= r (field p N)) (>= p0 (field p M))) (return))
              (decl uint lane (field tid x)) (decl uint rows (min2 (u 4) (- (field p M) p0)))
              (when (> (field p vce_stride) (u 0))
                (when (== (ref Mask (/ r (field p vce_stride))) (u 0))
                  (when (== lane (u 0))
                    (set! (ref Y (+ (* (call ulong p0) (call ulong (field p N))) (call ulong r))) (f -1.0e30))
                    (when (> rows (u 1)) (set! (ref Y (+ (* (call ulong (+ p0 (u 1))) (call ulong (field p N))) (call ulong r))) (f -1.0e30)))
                    (when (> rows (u 2)) (set! (ref Y (+ (* (call ulong (+ p0 (u 2))) (call ulong (field p N))) (call ulong r))) (f -1.0e30)))
                    (when (> rows (u 3)) (set! (ref Y (+ (* (call ulong (+ p0 (u 3))) (call ulong (field p N))) (call ulong r))) (f -1.0e30))))
                  (return)))
              (decl uint nblk (shr (field p K) (u 8))) (decl uint nq8 (shr (field p K) (u 5)))
              (decl uint wbase (* (field tid y) (u 106))) (decl uint sb (shr lane (u 4)))
              (decl uint ti (bit-and lane (u 15))) (decl uint h (shr ti (u 3)))
              (decl uint qi (bit-and ti (u 7))) (decl uint is (shr qi (u 2)))
              (decl ulong rbo (* (* (call ulong r) (call ulong nblk)) (call ulong (u 210))))
              (decl float a0 (f 0.0)) (decl float a1 (f 0.0)) (decl float a2 (f 0.0)) (decl float a3 (f 0.0))
              (for (decl uint b0 (u 0)) (< b0 nblk) (+= b0 (u 2))
                (decl uint rem (min2 (u 2) (- nblk b0))) (decl uint nwords (shr (* rem (u 210)) (u 2)))
                (decl (device const uint*) w32 (cast (device const uint*) (+ Wq (+ rbo (* (call ulong b0) (call ulong (u 210)))))))
                (when (< lane nwords) (set! (ref wsh (+ wbase lane)) (call __ldg (+ w32 lane))))
                (when (< (+ lane (u 32)) nwords) (set! (ref wsh (+ wbase (+ lane (u 32)))) (call __ldg (+ w32 (+ lane (u 32))))))
                (when (< (+ lane (u 64)) nwords) (set! (ref wsh (+ wbase (+ lane (u 64)))) (call __ldg (+ w32 (+ lane (u 64))))))
                (when (< (+ lane (u 96)) nwords) (set! (ref wsh (+ wbase (+ lane (u 96)))) (call __ldg (+ w32 (+ lane (u 96))))))
                (sg-barrier)
                (when (< sb rem)
                  (decl uint sb_bo (* sb (u 210)))
                  (decl float d (f16-bits-to-f32 (cast ushort (bit-or (call kont_wsh_u8 (+ wsh wbase) (+ sb_bo (u 208)))
                                                                      (shl (call kont_wsh_u8 (+ wsh wbase) (+ sb_bo (u 209))) (u 8))))))
                  (decl uint ql_bo (+ sb_bo (+ (shl h (u 6)) (shl qi (u 2)))))
                  (decl uint qh_bo (+ sb_bo (+ (u 128) (+ (shl h (u 5)) (shl qi (u 2))))))
                  (decl uint sc_bo (+ sb_bo (+ (u 192) (+ (shl h (u 3)) is))))
                  (decl uint ql0_w (call kont_wsh_u32_even (+ wsh wbase) ql_bo))
                  (decl uint ql1_w (call kont_wsh_u32_even (+ wsh wbase) (+ ql_bo (u 32))))
                  (decl uint qhv_w (call kont_wsh_u32_even (+ wsh wbase) qh_bo))
                  (decl int q1 (cast int (bit-or (bit-and ql0_w (u 252645135)) (shl (bit-and qhv_w (u 50529027)) (u 4)))))
                  (decl int q2 (cast int (bit-or (bit-and ql1_w (u 252645135)) (shl (bit-and (shr qhv_w (u 2)) (u 50529027)) (u 4)))))
                  (decl int q3 (cast int (bit-or (bit-and (shr ql0_w (u 4)) (u 252645135)) (shl (bit-and (shr qhv_w (u 4)) (u 50529027)) (u 4)))))
                  (decl int q4 (cast int (bit-or (bit-and (shr ql1_w (u 4)) (u 252645135)) (shl (bit-and (shr qhv_w (u 6)) (u 50529027)) (u 4)))))
                  (decl float s0 (* d (call kont_s8_from_wsh (+ wsh wbase) sc_bo)))
                  (decl float s2 (* d (call kont_s8_from_wsh (+ wsh wbase) (+ sc_bo (u 2)))))
                  (decl float s4 (* d (call kont_s8_from_wsh (+ wsh wbase) (+ sc_bo (u 4)))))
                  (decl float s6 (* d (call kont_s8_from_wsh (+ wsh wbase) (+ sc_bo (u 6)))))
                  ,@(%emit-4rows %emit-q6-k-row-accum))
                (sg-barrier))
              ,@(%emit-warp-reduce-4rows)
              ,@(%emit-write-4rows)))))
    (c-tree-validate! cst)
    (let ((viols (c-tree-audit-0ulp-report cst)))
      (unless (null? viols)
        (error "CUDA dp4a Quant GPU-DSL CST failed Audit0ULP check" viols)))
    cst))

(def (render-cuda-dp4a-quant-kernels-source) => :string
  (c-tree->string (build-cuda-dp4a-quant-kernels-cst)))
