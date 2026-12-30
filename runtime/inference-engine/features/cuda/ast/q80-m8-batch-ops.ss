;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hygienic Pure-Scheme GPU-DSL AST Synthesizer for 8-Row (`M = 1..8`)
;;; Single-Weight-Read `128-bit uint4` `Q8_0` Projections & Router Logits
;;; with CTA Shared-Memory `q8sh[640]` Cooperative `Q8_1` Broadcast
;;; (`runtime/inference-engine/features/cuda/ast/q80-m8-batch-ops.ss`).
;;;
;;; Eliminates BOTH `gy4 = 2` duplicate GDDR6 weight fetches AND `4x` redundant
;;; per-warp `Q8_1` global loads at `B = 5..8`: every `Q8_0` / Router weight row
;;; is read ONCE for up to 8 concurrent sessions (`100%` literal `0-ULP` parity
;;; with `M = 1`, `Audit0ULP` clean, `0` C edits, `0` SKU hardcoding).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/compiler/abi/c-ast)

(export build-cuda-q80-m8-batch-ops-cst
        render-cuda-q80-m8-batch-ops-source)

(declare (block) (standard-bindings) (extended-bindings))

(def (%u4-load sh-sym ptr-expr n-u4 wbase-expr) => :list
  (let ((sh (c-ident sh-sym)))
    (gpu-dsl-stmts #t
      (when (< lane (u ,n-u4))
        (decl uint4 v4 (call __ldg (+ (cast (device const uint4*) ,ptr-expr) lane)))
        (decl uint dst (+ ,wbase-expr (shl lane (u 2))))
        (set! (ref ,sh dst) (field v4 x))
        (set! (ref ,sh (+ dst (u 1))) (field v4 y))
        (set! (ref ,sh (+ dst (u 2))) (field v4 z))
        (set! (ref ,sh (+ dst (u 3))) (field v4 w))))))

(def (%wsum8 syms) => :list
  (apply append
    (map (lambda (d)
           (map (lambda (s m)
                  (let ((v (c-ident s)))
                    (if (fx= m 0)
                      (gpu-dsl-stmt #t (set! ,v (fadd-rn ,v (warp-shfl-down ,v (u ,d)))))
                      (gpu-dsl-stmt #t (when (> rows (u ,m)) (set! ,v (fadd-rn ,v (warp-shfl-down ,v (u ,d)))))))))
                syms '(0 1 2 3 4 5 6 7)))
         '(16 8 4 2 1))))

(def (%q80-sh-acc acc-sym m-idx w0-sym w1-sym dw-sym) => :list
  (let* ((acc (c-ident acc-sym)) (w0 (c-ident w0-sym)) (w1 (c-ident w1-sym)) (dw (c-ident dw-sym))
         (body (gpu-dsl-stmts #t
                 (decl uint qoff (+ (* (u ,m-idx) (u 80)) (* bl (u 10))))
                 (decl int d0 (call __dp4a ,w0 (ref q8sh (+ qoff (shl qi (u 1))))
                                    (call __dp4a ,w1 (ref q8sh (+ (+ qoff (u 1)) (shl qi (u 1)))) (int 0))))
                 (decl float dx (call __int_as_float (ref q8sh (+ qoff (u 8)))))
                 (set! ,acc (fadd-rn ,acc (* (* ,dw dx) (cast float d0)))))))
    (if (fx= m-idx 0) (list (gpu-dsl-stmt #t (scope ,@body)))
      (list (gpu-dsl-stmt #t (when (> rows (u ,m-idx)) ,@body))))))

(def (%load-q8sh-8rows) => :list
  ;; All 128 CTA threads cooperatively load `rows * rem * 10` (`<= 640`) `Q8_1` ints into `q8sh[640]`!
  (gpu-dsl-stmts #t
    (decl uint nq (* rem (u 10)))
    (for (decl uint rm (u 0)) (< rm rows) (+= rm (u 1))
      (when (< tid1 nq)
        (decl ulong qsrc (+ (* (+ (* (call ulong (+ p0 rm)) (call ulong nblk)) (call ulong b0)) (call ulong (u 10))) (call ulong tid1)))
        (set! (ref q8sh (+ (* rm (u 80)) tid1)) (call __ldg (+ Q8 qsrc)))))))

(def (build-cuda-q80-m8-batch-ops-cst)
  (let ((cst
          (gpu-dsl-unit portable #t
            (struct Fused4M8P (uint N0) (uint N1) (uint N2) (uint N3) (uint K) (uint M))
            (struct Q80M8P    (uint N) (uint K) (uint M) (uint add_flag))
            (struct RtrM8P    (uint H) (uint n_exp) (uint top_k) (uint M))

            (inline-fn uint kont_m8_u32_even (((const uint*) w) (uint bo))
              (decl uint wi (shr bo (u 2)))
              (when (== (bit-and bo (u 2)) (u 0)) (return (ref w wi)))
              (return (bit-or (shr (ref w wi) (u 16)) (shl (ref w (+ wi (u 1))) (u 16)))))

            ;; 1. 8-Row Single-Weight-Read 4-Projection `uint4` `Q8_0` + CTA SMEM `q8sh[640]`
            (kernel kont_cuda_q8_0_fused4_m8_f32
              (((device const uchar*) W0 (buffer 0)) ((device const uchar*) W1 (buffer 1))
               ((device const uchar*) W2 (buffer 2)) ((device const uchar*) W3 (buffer 3))
               ((device const int*)   Q8 (buffer 4))
               ((device float*)       Y0 (buffer 5)) ((device float*)       Y1 (buffer 6))
               ((device float*)       Y2 (buffer 7)) ((device float*)       Y3 (buffer 8))
               ((constant Fused4M8P&) p  (buffer 9))
               (uint2 tid thread_position_in_threadgroup) (uint2 gid threadgroup_position_in_grid))
              (tg-array uint wsh 272) (tg-array int q8sh 640)
              (decl uint p0 (* (field gid y) (u 8))) (when (>= p0 (field p M)) (return))
              (decl uint r0 (* (field gid x) (u 4)))
              (decl uint N0 (field p N0)) (decl uint N01 (+ N0 (field p N1)))
              (decl uint N012 (+ N01 (field p N2))) (decl uint Ntot (+ N012 (field p N3)))
              (when (>= r0 Ntot) (return))
              (decl uint lane (field tid x)) (decl uint wy (field tid y))
              (decl uint tid1 (+ (shl wy (u 5)) lane))
              (decl uint rows (min2 (u 8) (- (field p M) p0)))
              (decl uint nblk (shr (field p K) (u 5))) (decl uint wbase (* wy (u 68)))
              (decl uint bl (shr lane (u 2))) (decl uint qi (bit-and lane (u 3)))
              (decl (device const uchar*) Wsel (?: (< r0 N0) W0 (?: (< r0 N01) W1 (?: (< r0 N012) W2 W3))))
              (decl (device float*)       Ysel (?: (< r0 N0) Y0 (?: (< r0 N01) Y1 (?: (< r0 N012) Y2 Y3))))
              (decl uint Nloc (?: (< r0 N0) (field p N0) (?: (< r0 N01) (field p N1) (?: (< r0 N012) (field p N2) (field p N3)))))
              (decl uint rloc (+ (- r0 (?: (< r0 N0) (u 0) (?: (< r0 N01) N0 (?: (< r0 N012) N01 N012)))) wy))
              (decl ulong rbo (* (* (call ulong rloc) (call ulong nblk)) (call ulong (u 34))))
              (decl float a0 (f 0.0)) (decl float a1 (f 0.0)) (decl float a2 (f 0.0)) (decl float a3 (f 0.0))
              (decl float a4 (f 0.0)) (decl float a5 (f 0.0)) (decl float a6 (f 0.0)) (decl float a7 (f 0.0))
              (for (decl uint b0 (u 0)) (< b0 nblk) (+= b0 (u 8))
                (decl uint rem (min2 (u 8) (- nblk b0)))
                ,@(%load-q8sh-8rows)
                (when (< rloc Nloc)
                  (decl ulong boff (+ rbo (* (call ulong b0) (call ulong (u 34)))))
                  (if (and (== rem (u 8)) (== (bit-and boff (call ulong (u 15))) (call ulong (u 0))))
                    (,@(%u4-load 'wsh (gpu-dsl-expr #t (+ Wsel boff)) 17 (gpu-dsl-expr #t wbase)))
                    ((decl uint nw (shr (+ (* rem (u 34)) (u 3)) (u 2)))
                     (decl (device const uint*) w32 (cast (device const uint*) (+ Wsel boff)))
                     (when (< lane nw) (set! (ref wsh (+ wbase lane)) (call __ldg (+ w32 lane))))
                     (when (< (+ lane (u 32)) nw) (set! (ref wsh (+ wbase (+ lane (u 32)))) (call __ldg (+ w32 (+ lane (u 32))))))
                     (when (< (+ lane (u 64)) nw) (set! (ref wsh (+ wbase (+ lane (u 64)))) (call __ldg (+ w32 (+ lane (u 64)))))))))
                (tg-barrier)
                (when (and (< rloc Nloc) (< bl rem))
                  (decl uint bo (* bl (u 34))) (decl uint dw_w (ref wsh (+ wbase (shr bo (u 2)))))
                  (decl float dw (f16-bits-to-f32 (cast ushort (?: (== (bit-and bo (u 2)) (u 0)) (bit-and dw_w (u 65535)) (shr dw_w (u 16))))))
                  (decl int w0 (cast int (call kont_m8_u32_even (+ wsh wbase) (+ (+ bo (u 2)) (shl qi (u 3))))))
                  (decl int w1 (cast int (call kont_m8_u32_even (+ wsh wbase) (+ (+ bo (u 6)) (shl qi (u 3))))))
                  ,@(apply append (map (lambda (a m) (%q80-sh-acc a m 'w0 'w1 'dw)) '(a0 a1 a2 a3 a4 a5 a6 a7) '(0 1 2 3 4 5 6 7))))
                (tg-barrier))
              (when (< rloc Nloc)
                ,@(%wsum8 '(a0 a1 a2 a3 a4 a5 a6 a7))
                (when (== lane (u 0))
                  (decl ulong i0 (+ (* (call ulong p0) (call ulong Nloc)) (call ulong rloc)))
                  ,@(map (lambda (a m)
                           (let ((v (c-ident a)))
                             (if (fx= m 0) (gpu-dsl-stmt #t (set! (ref Ysel i0) ,v))
                               (gpu-dsl-stmt #t (when (> rows (u ,m)) (set! (ref Ysel (+ i0 (* (u ,m) (call ulong Nloc)))) ,v))))))
                         '(a0 a1 a2 a3 a4 a5 a6 a7) '(0 1 2 3 4 5 6 7)))))

            ;; 2. 8-Row Single-Weight-Read `uint4` `Q8_0` GEMM + CTA SMEM `q8sh[640]` + Optional Residual Add
            (kernel kont_cuda_dp4a_gemm_q8_0_m8_f32
              (((device const uchar*) Wq (buffer 0)) ((device const int*) Q8 (buffer 1))
               ((device float*)       Y  (buffer 2)) ((constant Q80M8P&)  p  (buffer 3))
               (uint2 tid thread_position_in_threadgroup) (uint2 gid threadgroup_position_in_grid))
              (tg-array uint wsh 272) (tg-array int q8sh 640)
              (decl uint p0 (* (field gid y) (u 8))) (decl uint r (+ (* (field gid x) (u 4)) (field tid y)))
              (when (>= p0 (field p M)) (return))
              (decl uint lane (field tid x)) (decl uint wy (field tid y))
              (decl uint tid1 (+ (shl wy (u 5)) lane))
              (decl uint rows (min2 (u 8) (- (field p M) p0)))
              (decl uint nblk (shr (field p K) (u 5))) (decl uint wbase (* wy (u 68)))
              (decl uint bl (shr lane (u 2))) (decl uint qi (bit-and lane (u 3)))
              (decl ulong rbo (* (* (call ulong r) (call ulong nblk)) (call ulong (u 34))))
              (decl float a0 (f 0.0)) (decl float a1 (f 0.0)) (decl float a2 (f 0.0)) (decl float a3 (f 0.0))
              (decl float a4 (f 0.0)) (decl float a5 (f 0.0)) (decl float a6 (f 0.0)) (decl float a7 (f 0.0))
              (for (decl uint b0 (u 0)) (< b0 nblk) (+= b0 (u 8))
                (decl uint rem (min2 (u 8) (- nblk b0)))
                ,@(%load-q8sh-8rows)
                (when (< r (field p N))
                  (decl ulong boff (+ rbo (* (call ulong b0) (call ulong (u 34)))))
                  (if (and (== rem (u 8)) (== (bit-and boff (call ulong (u 15))) (call ulong (u 0))))
                    (,@(%u4-load 'wsh (gpu-dsl-expr #t (+ Wq boff)) 17 (gpu-dsl-expr #t wbase)))
                    ((decl uint nw (shr (+ (* rem (u 34)) (u 3)) (u 2)))
                     (decl (device const uint*) w32 (cast (device const uint*) (+ Wq boff)))
                     (when (< lane nw) (set! (ref wsh (+ wbase lane)) (call __ldg (+ w32 lane))))
                     (when (< (+ lane (u 32)) nw) (set! (ref wsh (+ wbase (+ lane (u 32)))) (call __ldg (+ w32 (+ lane (u 32))))))
                     (when (< (+ lane (u 64)) nw) (set! (ref wsh (+ wbase (+ lane (u 64)))) (call __ldg (+ w32 (+ lane (u 64)))))))))
                (tg-barrier)
                (when (and (< r (field p N)) (< bl rem))
                  (decl uint bo (* bl (u 34))) (decl uint dw_w (ref wsh (+ wbase (shr bo (u 2)))))
                  (decl float dw (f16-bits-to-f32 (cast ushort (?: (== (bit-and bo (u 2)) (u 0)) (bit-and dw_w (u 65535)) (shr dw_w (u 16))))))
                  (decl int w0 (cast int (call kont_m8_u32_even (+ wsh wbase) (+ (+ bo (u 2)) (shl qi (u 3))))))
                  (decl int w1 (cast int (call kont_m8_u32_even (+ wsh wbase) (+ (+ bo (u 6)) (shl qi (u 3))))))
                  ,@(apply append (map (lambda (a m) (%q80-sh-acc a m 'w0 'w1 'dw)) '(a0 a1 a2 a3 a4 a5 a6 a7) '(0 1 2 3 4 5 6 7))))
                (tg-barrier))
              (when (< r (field p N))
                ,@(%wsum8 '(a0 a1 a2 a3 a4 a5 a6 a7))
                (when (== lane (u 0))
                  (decl uint N (field p N)) (decl uint af (field p add_flag))
                  (decl ulong i0 (+ (* (call ulong p0) (call ulong N)) (call ulong r)))
                  ,@(map (lambda (a m)
                           (let ((v (c-ident a))
                                 (ix (if (fx= m 0) (gpu-dsl-expr #t i0) (gpu-dsl-expr #t (+ i0 (* (u ,m) (call ulong N)))))))
                             (if (fx= m 0)
                               (gpu-dsl-stmt #t (set! (ref Y ,ix) (?: (!= af (u 0)) (fadd-rn (ref Y ,ix) ,v) ,v)))
                               (gpu-dsl-stmt #t (when (> rows (u ,m)) (set! (ref Y ,ix) (?: (!= af (u 0)) (fadd-rn (ref Y ,ix) ,v) ,v)))))))
                         '(a0 a1 a2 a3 a4 a5 a6 a7) '(0 1 2 3 4 5 6 7)))))

            ;; 3. 8-Row Single-Weight-Read `float4` Router Logits + ShGate (`grid=(ceil(nexp/4)+1, ceil(M/8))`)
            (kernel kont_cuda_router_logits_m8_f32
              (((device const float*) X (buffer 0)) ((device const float*) Wgate (buffer 1))
               ((device const float*) Wshexp (buffer 2)) ((device float*) Logits (buffer 3))
               ((device float*)       ShGate (buffer 4)) ((constant RtrM8P&) p (buffer 5))
               (uint2 tid thread_position_in_threadgroup) (uint2 gid threadgroup_position_in_grid))
              (decl uint e (+ (* (field gid x) (u 4)) (field tid y))) (decl uint p0 (* (field gid y) (u 8)))
              (decl uint ne (field p n_exp))
              (when (or (> e ne) (>= p0 (field p M))) (return))
              (decl uint lane (field tid x)) (decl uint rows (min2 (u 8) (- (field p M) p0)))
              (decl uint H (field p H)) (decl uint H4 (shr H (u 2)))
              (decl (device const float4*) w4
                (cast (device const float4*) (?: (== e ne) Wshexp (+ Wgate (* (call ulong e) (call ulong H))))))
              (decl float a0 (f 0.0)) (decl float a1 (f 0.0)) (decl float a2 (f 0.0)) (decl float a3 (f 0.0))
              (decl float a4 (f 0.0)) (decl float a5 (f 0.0)) (decl float a6 (f 0.0)) (decl float a7 (f 0.0))
              (for (decl uint k4 lane) (< k4 H4) (+= k4 (u 32))
                (decl float4 wv (call __ldg (+ w4 k4)))
                ,@(apply append
                    (map (lambda (asym m)
                           (let* ((a (c-ident asym))
                                  (body (gpu-dsl-stmts #t
                                          (decl (device const float4*) x4 (cast (device const float4*) (+ X (* (call ulong (+ p0 (u ,m))) (call ulong H)))))
                                          (decl float4 xv (call __ldg (+ x4 k4)))
                                          (set! ,a (fma (field xv w) (field wv w) (fma (field xv z) (field wv z) (fma (field xv y) (field wv y) (fma (field xv x) (field wv x) ,a))))))))
                             (if (fx= m 0) (list (gpu-dsl-stmt #t (scope ,@body)))
                               (list (gpu-dsl-stmt #t (when (> rows (u ,m)) ,@body))))))
                         '(a0 a1 a2 a3 a4 a5 a6 a7) '(0 1 2 3 4 5 6 7))))
              ,@(%wsum8 '(a0 a1 a2 a3 a4 a5 a6 a7))
              (when (== lane (u 0))
                (if (== e ne)
                  (,@(map (lambda (a m)
                            (let ((v (c-ident a))
                                  (ix (if (fx= m 0) (gpu-dsl-expr #t p0) (gpu-dsl-expr #t (+ p0 (u ,m))))))
                              (if (fx= m 0)
                                (gpu-dsl-stmt #t (set! (ref ShGate ,ix) (/ (f 1.0) (fadd-rn (f 1.0) (expf (neg ,v))))))
                                (gpu-dsl-stmt #t (when (> rows (u ,m)) (set! (ref ShGate ,ix) (/ (f 1.0) (fadd-rn (f 1.0) (expf (neg ,v))))))))))
                          '(a0 a1 a2 a3 a4 a5 a6 a7) '(0 1 2 3 4 5 6 7)))
                  (,@(map (lambda (a m)
                            (let ((v (c-ident a))
                                  (ix (gpu-dsl-expr #t (+ (* (call ulong (+ p0 (u ,m))) (call ulong ne)) (call ulong e)))))
                              (if (fx= m 0)
                                (gpu-dsl-stmt #t (set! (ref Logits ,ix) ,v))
                                (gpu-dsl-stmt #t (when (> rows (u ,m)) (set! (ref Logits ,ix) ,v))))))
                          '(a0 a1 a2 a3 a4 a5 a6 a7) '(0 1 2 3 4 5 6 7)))))))))
      (c-tree-validate! cst)
      (let ((viols (c-tree-audit-0ulp-report cst)))
        (unless (null? viols)
          (error "CUDA Q8_0 M8 Batch Ops GPU-DSL CST failed Audit0ULP check" viols)))
      cst))

(def (render-cuda-q80-m8-batch-ops-source) => :string
  (c-tree->string (build-cuda-q80-m8-batch-ops-cst)))
