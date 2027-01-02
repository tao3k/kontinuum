;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hygienic Pure-Scheme GPU-DSL AST Synthesizer for Dense GQA Over-VRAM
;;; Async-Streaming Shannon Execution (`M >= 1` Weight-Shared Speculative
;;; Verification Waves across Streamed `Q4_0/Q4_1` Layers):
;;;   1. `kont_cuda_embed_q4_0_lookup_f32`: GPU-resident `Q4_0` embedding lookup
;;;   2. `kont_cuda_qwen2_bias_rope_kv_batch_f32`: Batched QKV bias + full NeoX
;;;      RoPE (`pos0 + m`) + Causal KV Store
;;;   3. `kont_cuda_oopp_gqa_std_batch_q8_1_f32`: Zero-Spill Register-Unrolled
;;;      Native `OOPP x EMMU-KV` Batched Causal GQA -> direct `Q8_1`
;;;   4. `kont_cuda_swiglu_batch_q8_1_f32`: Fused Batched `SwiGLU -> Q8_1`
;;;   5. `kont_cuda_q2_add_inplace_f32`: Batched Residual Vector Add
;;; (`runtime/inference-engine/features/cuda/ast/qwen2-dense-ops.ss`).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/compiler/abi/c-ast)

(export build-cuda-qwen2-dense-ops-cst
        render-cuda-qwen2-dense-ops-source)

(declare (block) (standard-bindings) (extended-bindings))

(def (%wsum sym) => :list
  (let ((v (c-ident sym)))
    (map (lambda (d) (gpu-dsl-stmt #t (set! ,v (fadd-rn ,v (warp-shfl-down ,v (u ,d))))))
         '(16 8 4 2 1))))

(def (%emit-warp-quant-q8-1 val-sym dst-ptr qbase-expr) => :list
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

(def (%rsyms pfx) (map (lambda (i) (string->symbol (string-append pfx (number->string i)))) '(0 1 2 3 4 5 6 7)))

(def (build-cuda-qwen2-dense-ops-cst)
  (let ((qsyms (%rsyms "qr")) (osyms (%rsyms "orv")))
    (let ((cst
            (gpu-dsl-unit portable #t
              (struct EmbQ40P  (uint H) (uint M))
              (struct Q2RopeP  (uint nh) (uint nkv) (uint hd) (uint M) (uint has_bias) (float rope_base))
              (struct Q2OoppP  (uint nh) (uint nkv) (uint hd) (uint M) (uint block_size) (float scale))
              (struct Q2SwiP   (uint F) (uint M))
              (struct Q2AddP   (uint N) (uint _pad))

              ;; 1. GPU-Resident `Q4_0` Embedding Lookup (`18B / 32`, low nibble [0..15], high nibble [16..31])
              ;;    `grid = (H/32, M)`, `block = (32, 1)`
              (kernel kont_cuda_embed_q4_0_lookup_f32
                (((device const uchar*) Wemb (buffer 0)) ((device const uint*) TokIds (buffer 1))
                 ((device float*) Xout (buffer 2)) ((constant EmbQ40P&) p (buffer 3))
                 (uint2 tid thread_position_in_threadgroup) (uint2 gid threadgroup_position_in_grid))
                (decl uint b (field gid x)) (decl uint m (field gid y)) (decl uint lane (field tid x))
                (decl uint nblk (shr (field p H) (u 5)))
                (when (or (>= b nblk) (>= m (field p M))) (return))
                (decl uint tok (ref TokIds m))
                (decl ulong bo (+ (* (* (call ulong tok) (call ulong nblk)) (call ulong (u 18)))
                                  (* (call ulong b) (call ulong (u 18)))))
                (decl float d (f16-bits-to-f32 (cast ushort (bit-or (cast uint (ref Wemb bo))
                                                                    (shl (cast uint (ref Wemb (+ bo (u 1)))) (u 8))))))
                (decl uint bidx (bit-and lane (u 15)))
                (decl uint bv (cast uint (ref Wemb (+ bo (+ (u 2) bidx)))))
                (decl uint nib (?: (< lane (u 16)) (bit-and bv (u 15)) (shr bv (u 4))))
                (set! (ref Xout (+ (* (call ulong m) (call ulong (field p H))) (call ulong (+ (shl b (u 5)) lane))))
                      (* d (cast float (- (cast int nib) (int 8))))))

              ;; 2. Batched QKV Bias + Full NeoX RoPE (`pos0 + m`) + Causal KV Store (`grid = (nh+nkv, M)`)
              (kernel kont_cuda_qwen2_bias_rope_kv_batch_f32
                (((device float*)       Qio    (buffer 0)) ((device const float*) Kin    (buffer 1))
                 ((device const float*) Vin    (buffer 2)) ((device const float*) Qbias  (buffer 3))
                 ((device const float*) Kbias  (buffer 4)) ((device const float*) Vbias  (buffer 5))
                 ((device const uint*)  PosBuf (buffer 6)) ((device float*)       Kcache (buffer 7))
                 ((device float*)       Vcache (buffer 8)) ((constant Q2RopeP&)   p      (buffer 9))
                 (uint2 tid thread_position_in_threadgroup) (uint2 gid threadgroup_position_in_grid))
                (tg-array float qsh 256)
                (decl uint h (field gid x)) (decl uint m (field gid y)) (decl uint lane (field tid x))
                (when (>= m (field p M)) (return))
                (decl uint nh (field p nh)) (decl uint nkv (field p nkv)) (decl uint hd (field p hd))
                (decl uint pos (+ (ref PosBuf (u 0)) m)) (decl uint rhalf (shr hd (u 1)))
                (decl uint qdim (* nh hd)) (decl uint kvdim (* nkv hd)) (decl uint hb (field p has_bias))
                (if (< h nh)
                  ((decl ulong base (+ (* (call ulong m) (call ulong qdim)) (* (call ulong h) (call ulong hd))))
                   (decl ulong boff (* (call ulong h) (call ulong hd)))
                   (for (decl uint i lane) (< i hd) (+= i (u 32))
                     (decl float qv (ref Qio (+ base (call ulong i))))
                     (when (!= hb (u 0)) (set! qv (fadd-rn qv (ref Qbias (+ boff (call ulong i))))))
                     (set! (ref qsh i) qv))
                   (sg-barrier)
                   (for (decl uint i lane) (< i rhalf) (+= i (u 32))
                     (decl float th (/ (cast float pos) (call powf (field p rope_base) (/ (cast float (shl i (u 1))) (cast float hd)))))
                     (decl float cs (call cosf th)) (decl float sn (call sinf th))
                     (decl float x0 (ref qsh i)) (decl float x1 (ref qsh (+ i rhalf)))
                     (set! (ref Qio (+ base (call ulong i))) (- (* x0 cs) (* x1 sn)))
                     (set! (ref Qio (+ base (call ulong (+ i rhalf)))) (fma x0 sn (* x1 cs)))))
                  ((decl uint kh (- h nh))
                   (when (>= kh nkv) (return))
                   (decl ulong ksrc (+ (* (call ulong m) (call ulong kvdim)) (* (call ulong kh) (call ulong hd))))
                   (decl ulong kdst (+ (* (call ulong pos) (call ulong kvdim)) (* (call ulong kh) (call ulong hd))))
                   (decl ulong boff (* (call ulong kh) (call ulong hd)))
                   (for (decl uint i lane) (< i hd) (+= i (u 32))
                     (decl float kv (ref Kin (+ ksrc (call ulong i))))
                     (decl float vv (ref Vin (+ ksrc (call ulong i))))
                     (when (!= hb (u 0))
                       (set! kv (fadd-rn kv (ref Kbias (+ boff (call ulong i)))))
                       (set! vv (fadd-rn vv (ref Vbias (+ boff (call ulong i))))))
                     (set! (ref qsh i) kv)
                     (set! (ref Vcache (+ kdst (call ulong i))) vv))
                   (sg-barrier)
                   (for (decl uint i lane) (< i rhalf) (+= i (u 32))
                     (decl float th (/ (cast float pos) (call powf (field p rope_base) (/ (cast float (shl i (u 1))) (cast float hd)))))
                     (decl float cs (call cosf th)) (decl float sn (call sinf th))
                     (decl float x0 (ref qsh i)) (decl float x1 (ref qsh (+ i rhalf)))
                     (set! (ref Kcache (+ kdst (call ulong i))) (- (* x0 cs) (* x1 sn)))
                     (set! (ref Kcache (+ kdst (call ulong (+ i rhalf)))) (fma x0 sn (* x1 cs)))))))

              ;; 3. Zero-Spill Register-Unrolled Native `OOPP x EMMU-KV` Standard Causal GQA -> `Q8_1`
              ;;    `grid = (nh, M)`, `block = (32, 1)` (supports any `hd <= 256`!)
              (kernel kont_cuda_oopp_gqa_std_batch_q8_1_f32
                (((device const float*) Q      (buffer 0)) ((device const float*) Kcache (buffer 1))
                 ((device const float*) Vcache (buffer 2)) ((device const uint*)  PosBuf (buffer 3))
                 ((device const uint*)  Bmask  (buffer 4)) ((device int*)         Q8     (buffer 5))
                 ((constant Q2OoppP&)   p      (buffer 6))
                 (uint2 tid thread_position_in_threadgroup) (uint2 gid threadgroup_position_in_grid))
                (decl uint h (field gid x)) (decl uint m (field gid y)) (decl uint lane (field tid x))
                (when (or (>= h (field p nh)) (>= m (field p M))) (return))
                (decl uint hd (field p hd)) (decl uint qdim (* (field p nh) hd))
                (decl uint kvh (/ h (/ (field p nh) (field p nkv))))
                (decl uint kvdim (* (field p nkv) hd))
                (decl uint total (+ (+ (ref PosBuf (u 0)) m) (u 1)))
                (decl uint bsz (field p block_size))
                (decl ulong qb (+ (* (call ulong m) (call ulong qdim)) (* (call ulong h) (call ulong hd))))
                ,@(apply append
                    (map (lambda (qs os j)
                           (let ((koff (fx* j 32)))
                             (gpu-dsl-stmts #t
                               (decl float ,qs (?: (< (+ lane (u ,koff)) hd) (ref Q (+ qb (call ulong (+ lane (u ,koff))))) (f 0.0)))
                               (decl float ,os (f 0.0)))))
                         qsyms osyms '(0 1 2 3 4 5 6 7)))
                (decl float mm (f -1.0e30)) (decl float ls (f 0.0))
                (for (decl uint t (u 0)) (< t total) (+= t (u 1))
                  (when (> bsz (u 0))
                    (decl uint blk (/ t bsz))
                    (when (== (ref Bmask blk) (u 0)) (set! t (- (* (+ blk (u 1)) bsz) (u 1))) (continue)))
                  (decl ulong ko (+ (* (call ulong t) (call ulong kvdim)) (* (call ulong kvh) (call ulong hd))))
                  (decl float dp (f 0.0))
                  ,@(map (lambda (qs j)
                           (let ((koff (fx* j 32)))
                             (gpu-dsl-stmt #t (when (< (+ lane (u ,koff)) hd) (set! dp (fma ,(c-ident qs) (ref Kcache (+ ko (call ulong (+ lane (u ,koff))))) dp))))))
                         qsyms '(0 1 2 3 4 5 6 7))
                  ,@(%wsum 'dp)
                  (decl float s (* (warp-bcast dp (u 0)) (field p scale)))
                  (decl float nm (?: (> s mm) s mm))
                  (decl float al (?: (> ls (f 0.0)) (expf (- mm nm)) (f 0.0)))
                  (decl float w (expf (- s nm)))
                  (set! ls (fma ls al w)) (set! mm nm)
                  ,@(map (lambda (os j)
                           (let ((koff (fx* j 32)))
                             (gpu-dsl-stmt #t (when (< (+ lane (u ,koff)) hd)
                                                (set! ,(c-ident os) (fma ,(c-ident os) al (* w (ref Vcache (+ ko (call ulong (+ lane (u ,koff))))))))))))
                         osyms '(0 1 2 3 4 5 6 7)))
                (decl float inv (?: (> ls (f 0.0)) (/ (f 1.0) ls) (f 0.0)))
                (decl uint nb (shr hd (u 5))) (decl uint qnb (shr qdim (u 5)))
                ,@(map (lambda (os j)
                         (let ((koff (fx* j 32)))
                           (gpu-dsl-stmt #t
                             (when (< (+ lane (u ,koff)) hd)
                               (decl float val (* ,(c-ident os) inv))
                               ,@(%emit-warp-quant-q8-1 'val 'Q8
                                   (gpu-dsl-expr #t (* (+ (* (call ulong m) (call ulong qnb)) (call ulong (+ (* h nb) (u ,j)))) (call ulong (u 10)))))))))
                       osyms '(0 1 2 3 4 5 6 7)))

              ;; 4. Fused Batched `SwiGLU -> direct Q8_1` (`grid = (F/32, M)`, `block = (32, 1)`)
              (kernel kont_cuda_swiglu_batch_q8_1_f32
                (((device const float*) G (buffer 0)) ((device const float*) U (buffer 1))
                 ((device int*) Q8 (buffer 2)) ((constant Q2SwiP&) p (buffer 3))
                 (uint2 tid thread_position_in_threadgroup) (uint2 gid threadgroup_position_in_grid))
                (decl uint b (field gid x)) (decl uint m (field gid y)) (decl uint lane (field tid x))
                (decl uint nb (shr (field p F) (u 5)))
                (when (or (>= b nb) (>= m (field p M))) (return))
                (decl ulong idx (+ (* (call ulong m) (call ulong (field p F))) (call ulong (+ (shl b (u 5)) lane))))
                (decl float gv (ref G idx))
                (decl float val (* (/ gv (fadd-rn (f 1.0) (expf (neg gv)))) (ref U idx)))
                ,@(%emit-warp-quant-q8-1 'val 'Q8
                    (gpu-dsl-expr #t (* (+ (* (call ulong m) (call ulong nb)) (call ulong b)) (call ulong (u 10))))))

              ;; 5. Batched Residual Add (`Dst[i] += Src[i]`, `grid = (ceil(N/256), 1)`, `block = (256, 1)`)
              (kernel kont_cuda_q2_add_inplace_f32
                (((device const float*) Src (buffer 0)) ((device float*) Dst (buffer 1))
                 ((constant Q2AddP&) p (buffer 2)) (uint tid thread_position_in_grid))
                (when (>= tid (field p N)) (return))
                (set! (ref Dst tid) (fadd-rn (ref Dst tid) (ref Src tid)))))))
      (c-tree-validate! cst)
      (let ((viols (c-tree-audit-0ulp-report cst)))
        (unless (null? viols)
          (error "CUDA Qwen2 Dense Ops GPU-DSL CST failed Audit0ULP check" viols)))
      cst)))

(def (render-cuda-qwen2-dense-ops-source) => :string
  (c-tree->string (build-cuda-qwen2-dense-ops-cst)))
