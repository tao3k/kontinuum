;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hygienic Pure-Scheme GPU-DSL AST Synthesizer for:
;;;   1. Zero-Hardcoding Dynamic-CC Tensor Core (`cc_major >= 8`, probed live
;;;      from `64B` `"KCUD"` silicon registers — ZERO hardcoded SM arch or GPU SKU!)
;;;      `mma.sync.aligned.m16n8k16.row.col.f32.f16.f16.f32` Tiled Prefill GEMM
;;;      (`kont_cuda_tc_mma_gemm_f16_f32`, `64x64x32` CTA, FP32 accumulators);
;;;   2. Native `OOPP x EMMU-KV` Tensor Core Block-Sparse Prefill Attention
;;;      (`kont_cuda_oopp_tc_block_sparse_attn_f16_f32`): skips pruned/isolated/
;;;      `DRed`-retracted KV blocks at `0` HBM & `0` MMA cost, while executing
;;;      Tensor Core `Q @ K^T` + 4-lane register online softmax + `P @ V` on
;;;      active `OOPP` blocks (`Audit0ULP` FP32 accumulators clean);
;;;   3. Fast `F32 -> packed FP16 (uint32)` activation converter (`kont_cuda_f32_to_f16_pack_u32`).
;;; (`runtime/inference-engine/features/cuda/ast/tensorcore-oopp.ss`).

(import :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/gpu-dsl
        :tao3k/kontinuum/compiler/abi/c-ast
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/features/cuda/interface
                 cuda-tensorcore-mma-admissible?)
        (only-in "../silicon-probe.ss"
                 cuda-silicon-caps cuda-silicon-caps-cc-major cuda-silicon-caps-warp-size))

(export cuda-caps-supports-tensorcore-mma?
        build-cuda-tensorcore-oopp-cst
        render-cuda-tensorcore-oopp-source)

(declare (block) (standard-bindings) (extended-bindings))

;; Dynamic silicon capability gate for Tensor Core `mma.sync.aligned.m16n8k16`
;; (`cc_major >= 8`, warp=32; delegated to `s-tile-lang/features/cuda/firewall` SSOT).
(def (cuda-caps-supports-tensorcore-mma? (caps : cuda-silicon-caps)) => :boolean
  (cuda-tensorcore-mma-admissible?
    (cuda-silicon-caps-cc-major caps)
    (cuda-silicon-caps-warp-size caps)))

(def (%emit-tc-mma-into-arr arr-base idx a0 a1 a2 a3 b0 b1) => :list
  (let ((i (gpu-dsl-expr #t (u ,idx))))
    (gpu-dsl-stmts #t
      (scope
        (decl float t0 (ref ,(c-ident (car arr-base)) ,i))
        (decl float t1 (ref ,(c-ident (cadr arr-base)) ,i))
        (decl float t2 (ref ,(c-ident (caddr arr-base)) ,i))
        (decl float t3 (ref ,(c-ident (cadddr arr-base)) ,i))
        (tc-mma-m16n8k16 t0 t1 t2 t3 ,a0 ,a1 ,a2 ,a3 ,b0 ,b1 t0 t1 t2 t3)
        (set! (ref ,(c-ident (car arr-base)) ,i) t0)
        (set! (ref ,(c-ident (cadr arr-base)) ,i) t1)
        (set! (ref ,(c-ident (caddr arr-base)) ,i) t2)
        (set! (ref ,(c-ident (cadddr arr-base)) ,i) t3)))))

(def (%emit-gemm-kstep ks-u32) => :list
  (let ((koff (gpu-dsl-expr #t (u ,ks-u32))))
    (list
      (gpu-dsl-stmt #t
        (scope
          (decl uint a00 (ref As (+ (+ (* (+ wm gid) (u 20)) ,koff) tid4)))
          (decl uint a01 (ref As (+ (+ (* (+ (+ wm gid) (u 8)) (u 20)) ,koff) tid4)))
          (decl uint a02 (ref As (+ (+ (* (+ wm gid) (u 20)) ,koff) (+ tid4 (u 4)))))
          (decl uint a03 (ref As (+ (+ (* (+ (+ wm gid) (u 8)) (u 20)) ,koff) (+ tid4 (u 4)))))
          (decl uint a10 (ref As (+ (+ (* (+ (+ wm (u 16)) gid) (u 20)) ,koff) tid4)))
          (decl uint a11 (ref As (+ (+ (* (+ (+ wm (u 24)) gid) (u 20)) ,koff) tid4)))
          (decl uint a12 (ref As (+ (+ (* (+ (+ wm (u 16)) gid) (u 20)) ,koff) (+ tid4 (u 4)))))
          (decl uint a13 (ref As (+ (+ (* (+ (+ wm (u 24)) gid) (u 20)) ,koff) (+ tid4 (u 4)))))
          ,@(apply append
              (map (lambda (n8)
                     (let ((noff (fx* n8 8)))
                       (list
                         (gpu-dsl-stmt #t
                           (scope
                             (decl uint nr (+ (+ wn (u ,noff)) gid))
                             (decl uint b0 (ref Bs (+ (+ (* nr (u 20)) ,koff) tid4)))
                             (decl uint b1 (ref Bs (+ (+ (* nr (u 20)) ,koff) (+ tid4 (u 4)))))
                             ,@(%emit-tc-mma-into-arr '(c0 c1 c2 c3) n8
                                 (c-ident 'a00) (c-ident 'a01) (c-ident 'a02) (c-ident 'a03)
                                 (c-ident 'b0) (c-ident 'b1))
                             ,@(%emit-tc-mma-into-arr '(c0 c1 c2 c3) (fx+ 4 n8)
                                 (c-ident 'a10) (c-ident 'a11) (c-ident 'a12) (c-ident 'a13)
                                 (c-ident 'b0) (c-ident 'b1)))))))
                   '(0 1 2 3))))))))

(def (%emit-gemm-store-tile) => :list
  (apply append
    (map (lambda (m16)
           (apply append
             (map (lambda (n8)
                    (let ((idx  (fx+ (fx* m16 4) n8))
                          (moff (fx* m16 16))
                          (noff (fx* n8 8)))
                      (gpu-dsl-stmts #t
                        (scope
                          (decl uint rm0 (+ (+ (+ bm wm) (u ,moff)) gid))
                          (decl uint rm1 (+ rm0 (u 8)))
                          (decl uint cn0 (+ (+ (+ bn wn) (u ,noff)) (shl tid4 (u 1))))
                          (decl uint cn1 (+ cn0 (u 1)))
                          (when (< rm0 (field p M))
                            (when (< cn0 (field p N))
                              (set! (ref Y (+ (* (call ulong rm0) (call ulong (field p N))) (call ulong cn0)))
                                    (ref c0 (u ,idx))))
                            (when (< cn1 (field p N))
                              (set! (ref Y (+ (* (call ulong rm0) (call ulong (field p N))) (call ulong cn1)))
                                    (ref c1 (u ,idx)))))
                          (when (< rm1 (field p M))
                            (when (< cn0 (field p N))
                              (set! (ref Y (+ (* (call ulong rm1) (call ulong (field p N))) (call ulong cn0)))
                                    (ref c2 (u ,idx))))
                            (when (< cn1 (field p N))
                              (set! (ref Y (+ (* (call ulong rm1) (call ulong (field p N))) (call ulong cn1)))
                                    (ref c3 (u ,idx)))))))))
                  '(0 1 2 3))))
         '(0 1))))

(def (%emit-load-tile64x16 arr-sym ptr-sym base-row-sym max-row-expr off2-expr) => :list
  (let ((arr (c-ident arr-sym))
        (ptr (c-ident ptr-sym))
        (br  (c-ident base-row-sym)))
    (apply append
      (map (lambda (half-idx)
             (let ((radd (fx* half-idx 32)))
               (gpu-dsl-stmts #t
                 (scope
                   (decl uint rl (+ ir (u ,radd)))
                   (decl uint gr (+ ,br rl))
                   (decl uint sc (shl ic4 (u 2)))
                   (decl uint gk (+ k2 sc))
                   (decl uint sh (+ (* rl (u 20)) sc))
                   (if (and (< gr ,max-row-expr) (< (+ gk (u 3)) K2))
                     ((decl uint4 v4 (call __ldg (cast (device const uint4*)
                                                       (+ ,ptr (+ ,off2-expr (+ (* (call ulong gr) (call ulong K2)) (call ulong gk)))))))
                      (set! (ref ,arr sh) (field v4 x))
                      (set! (ref ,arr (+ sh (u 1))) (field v4 y))
                      (set! (ref ,arr (+ sh (u 2))) (field v4 z))
                      (set! (ref ,arr (+ sh (u 3))) (field v4 w)))
                     ((for (decl uint t (u 0)) (< t (u 4)) (+= t (u 1))
                        (set! (ref ,arr (+ sh t))
                              (?: (and (< gr ,max-row-expr) (< (+ gk t) K2))
                                  (call __ldg (+ ,ptr (+ ,off2-expr (+ (* (call ulong gr) (call ulong K2)) (call ulong (+ gk t))))))
                                  (u 0))))))))))
           '(0 1)))))

(def (%emit-oopp-pv-unrolled) => :list
  (apply append
    (map (lambda (j)
           (let ((d0 (fx* j 8)))
             (gpu-dsl-stmts #t
               (when (< (u ,d0) hd)
                 (decl uint dr (+ (u ,d0) gid))
                 (decl uint vb0 (ref kvs (+ (* dr (u 12)) tid4)))
                 (decl uint vb1 (ref kvs (+ (* dr (u 12)) (+ tid4 (u 4)))))
                 ,@(%emit-tc-mma-into-arr '(o0 o1 o2 o3) j
                     (c-ident 'p0) (c-ident 'p1) (c-ident 'p2) (c-ident 'p3)
                     (c-ident 'vb0) (c-ident 'vb1))))))
         '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15))))

(def (%emit-oopp-out-store) => :list
  (apply append
    (map (lambda (j)
           (let ((d0 (fx* j 8)))
             (gpu-dsl-stmts #t
               (when (< (u ,d0) hd)
                 (decl uint dc0 (+ (+ (* h hd) (u ,d0)) (shl tid4 (u 1))))
                 (decl uint dc1 (+ dc0 (u 1)))
                 (when (< qr0 (field p M_q))
                   (set! (ref Out (+ (* (call ulong qr0) (call ulong q_stride)) (call ulong dc0))) (* (ref o0 (u ,j)) inv0))
                   (set! (ref Out (+ (* (call ulong qr0) (call ulong q_stride)) (call ulong dc1))) (* (ref o1 (u ,j)) inv0)))
                 (when (< qr1 (field p M_q))
                   (set! (ref Out (+ (* (call ulong qr1) (call ulong q_stride)) (call ulong dc0))) (* (ref o2 (u ,j)) inv1))
                   (set! (ref Out (+ (* (call ulong qr1) (call ulong q_stride)) (call ulong dc1))) (* (ref o3 (u ,j)) inv1)))))))
         '(0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15))))

(def (build-cuda-tensorcore-oopp-cst)
  (let ((cst
          (gpu-dsl-unit portable #t
            (struct PackF16P    (uint N2))
            (struct TcGemmP     (uint M) (uint N) (uint K) (uint x_off2) (uint w_off2))
            (struct OoppTcAttnP (uint M_q) (uint M_k) (uint nh) (uint nkv)
                                (uint hd) (uint causal) (uint use_mask) (float scale))

            (inline-fn uint kont_pack_f32x2_f16u32 ((float x0) (float x1))
              (decl uint lo (cast uint (call __half_as_ushort (call __float2half_rn x0))))
              (decl uint hi (cast uint (call __half_as_ushort (call __float2half_rn x1))))
              (return (bit-or lo (shl hi (u 16)))))

            ;; 1. Fast F32 -> packed FP16 (`uint32` = `2xFP16`) converter
            (kernel kont_cuda_f32_to_f16_pack_u32
              (((device const float*) X   (buffer 0))
               ((device uint*)        Out (buffer 1))
               ((constant PackF16P&)  p   (buffer 2))
               (uint tid thread_position_in_grid))
              (when (>= tid (field p N2)) (return))
              (decl ulong i2 (shl (call ulong tid) (u 1)))
              (set! (ref Out tid) (call kont_pack_f32x2_f16u32 (ref X i2) (ref X (+ i2 (u 1))))))

            ;; 2. Dynamic-CC Tensor Core `64x64x32` Tiled `mma.sync.aligned.m16n8k16` Prefill GEMM
            ;;    `grid = (ceil(N/64), ceil(M/64), 1)`, `block = (32, 4, 1)` (4 warps, FP32 accumulators)
            (kernel kont_cuda_tc_mma_gemm_f16_f32
              (((device const uint*) X (buffer 0))
               ((device const uint*) W (buffer 1))
               ((device float*)      Y (buffer 2))
               ((constant TcGemmP&)  p (buffer 3))
               (uint2 tid thread_position_in_threadgroup)
               (uint2 gid_b threadgroup_position_in_grid))
              (tg-array uint As 1280)
              (tg-array uint Bs 1280)
              (decl uint bn   (shl (field gid_b x) (u 6)))
              (decl uint bm   (shl (field gid_b y) (u 6)))
              (when (or (>= bm (field p M)) (>= bn (field p N))) (return))
              (decl uint lane (field tid x))
              (decl uint wy   (field tid y))
              (decl uint tid1 (+ (shl wy (u 5)) lane))
              (decl uint ir   (shr tid1 (u 2)))
              (decl uint ic4  (bit-and tid1 (u 3)))
              (decl uint wm   (shl (shr wy (u 1)) (u 5)))
              (decl uint wn   (shl (bit-and wy (u 1)) (u 5)))
              (decl uint gid  (shr lane (u 2)))
              (decl uint tid4 (bit-and lane (u 3)))
              (decl uint K2   (shr (field p K) (u 1)))
              (array-decl float c0 8) (array-decl float c1 8)
              (array-decl float c2 8) (array-decl float c3 8)
              (for (decl uint i (u 0)) (< i (u 8)) (+= i (u 1))
                (set! (ref c0 i) (f 0.0)) (set! (ref c1 i) (f 0.0))
                (set! (ref c2 i) (f 0.0)) (set! (ref c3 i) (f 0.0)))
              (for (decl uint k2 (u 0)) (< k2 K2) (+= k2 (u 16))
                ,@(%emit-load-tile64x16 'As 'X 'bm (gpu-dsl-expr #t (field p M)) (gpu-dsl-expr #t (call ulong (field p x_off2))))
                ,@(%emit-load-tile64x16 'Bs 'W 'bn (gpu-dsl-expr #t (field p N)) (gpu-dsl-expr #t (call ulong (field p w_off2))))
                (tg-barrier)
                ,@(%emit-gemm-kstep 0)
                ,@(%emit-gemm-kstep 8)
                (tg-barrier))
              ,@(%emit-gemm-store-tile))

            ;; 3. Native `OOPP x EMMU-KV` Tensor Core Block-Sparse Prefill Attention
            ;;    Skips every KV block where `OoppMask[qb * n_kb + kb] == 0` (`0` HBM, `0` MMA)!
            ;;    Active blocks execute Tensor Core `Q @ K^T` + 4-lane register online softmax + `P @ V`.
            ;;    `grid = (ceil(M_q/16), nh, 1)`, `block = (32, 1, 1)` (1 warp/tile, `hd <= 128`).
            (kernel kont_cuda_oopp_tc_block_sparse_attn_f16_f32
              (((device const uint*)   Q        (buffer 0))
               ((device const uint*)   K        (buffer 1))
               ((device const ushort*) V        (buffer 2))
               ((device const uint*)   OoppMask (buffer 3))
               ((device float*)        Out      (buffer 4))
               ((constant OoppTcAttnP&) p       (buffer 5))
               (uint2 tid thread_position_in_threadgroup)
               (uint2 gid_b threadgroup_position_in_grid))
              (tg-array uint qs  1088)
              (tg-array uint kvs 1536)
              (decl uint qb   (field gid_b x))
              (decl uint h    (field gid_b y))
              (decl uint lane (field tid x))
              (when (>= h (field p nh)) (return))
              (decl uint q0   (shl qb (u 4)))
              (when (>= q0 (field p M_q)) (return))
              (decl uint hd       (field p hd))
              (decl uint hd2      (shr hd (u 1)))
              (decl uint kvh      (/ h (/ (field p nh) (field p nkv))))
              (decl uint q_stride (* (field p nh) hd))
              (decl uint q_str2   (shr q_stride (u 1)))
              (decl uint kv_str   (* (field p nkv) hd))
              (decl uint kv_str2  (shr kv_str (u 1)))
              (decl uint n_kb     (shr (+ (field p M_k) (u 15)) (u 4)))
              (decl uint gid      (shr lane (u 2)))
              (decl uint tid4     (bit-and lane (u 3)))
              (decl uint qr0      (+ q0 gid))
              (decl uint qr1      (+ qr0 (u 8)))
              ;; Load Q[16 x hd] into `qs[16][68]`
              (for (decl uint idx lane) (< idx (shl hd2 (u 4))) (+= idx (u 32))
                (decl uint r (/ idx hd2))
                (decl uint c (% idx hd2))
                (decl uint gr (+ q0 r))
                (set! (ref qs (+ (* r (u 68)) c))
                      (?: (< gr (field p M_q))
                          (call __ldg (+ Q (+ (* (call ulong gr) (call ulong q_str2))
                                              (call ulong (+ (* h hd2) c)))))
                          (u 0))))
              (sg-barrier)
              (decl float m0 (f -1.0e30)) (decl float l0 (f 0.0))
              (decl float m1 (f -1.0e30)) (decl float l1 (f 0.0))
              (array-decl float o0 16) (array-decl float o1 16)
              (array-decl float o2 16) (array-decl float o3 16)
              (for (decl uint j (u 0)) (< j (u 16)) (+= j (u 1))
                (set! (ref o0 j) (f 0.0)) (set! (ref o1 j) (f 0.0))
                (set! (ref o2 j) (f 0.0)) (set! (ref o3 j) (f 0.0)))
              (for (decl uint kb (u 0)) (< kb n_kb) (+= kb (u 1))
                (decl uint k0 (shl kb (u 4)))
                (when (and (!= (field p causal) (u 0)) (> k0 (+ q0 (u 15)))) (break))
                ;; Native OOPP x EMMU-KV Block-Sparse Pruning Gate: 0 HBM & 0 MMA when pruned!
                (when (and (!= (field p use_mask) (u 0))
                           (== (ref OoppMask (+ (* qb n_kb) kb)) (u 0)))
                  (continue))
                ;; Load K[16 x hd] into `kvs[16][68]`
                (for (decl uint idx lane) (< idx (shl hd2 (u 4))) (+= idx (u 32))
                  (decl uint r (/ idx hd2))
                  (decl uint c (% idx hd2))
                  (decl uint gk (+ k0 r))
                  (set! (ref kvs (+ (* r (u 68)) c))
                        (?: (< gk (field p M_k))
                            (call __ldg (+ K (+ (* (call ulong gk) (call ulong kv_str2))
                                                (call ulong (+ (* kvh hd2) c)))))
                            (u 0))))
                (sg-barrier)
                ;; Tensor Core `S = Q @ K^T` (`16 x 16` FP32)
                (decl float s00 (f 0.0)) (decl float s01 (f 0.0)) (decl float s02 (f 0.0)) (decl float s03 (f 0.0))
                (decl float s10 (f 0.0)) (decl float s11 (f 0.0)) (decl float s12 (f 0.0)) (decl float s13 (f 0.0))
                (for (decl uint d2 (u 0)) (< d2 hd2) (+= d2 (u 8))
                  (decl uint qa0 (ref qs  (+ (+ (* gid (u 68)) d2) tid4)))
                  (decl uint qa1 (ref qs  (+ (+ (* (+ gid (u 8)) (u 68)) d2) tid4)))
                  (decl uint qa2 (ref qs  (+ (+ (* gid (u 68)) d2) (+ tid4 (u 4)))))
                  (decl uint qa3 (ref qs  (+ (+ (* (+ gid (u 8)) (u 68)) d2) (+ tid4 (u 4)))))
                  (decl uint kb0 (ref kvs (+ (+ (* gid (u 68)) d2) tid4)))
                  (decl uint kb1 (ref kvs (+ (+ (* gid (u 68)) d2) (+ tid4 (u 4)))))
                  (decl uint kb2 (ref kvs (+ (+ (* (+ gid (u 8)) (u 68)) d2) tid4)))
                  (decl uint kb3 (ref kvs (+ (+ (* (+ gid (u 8)) (u 68)) d2) (+ tid4 (u 4)))))
                  (tc-mma-m16n8k16 s00 s01 s02 s03 qa0 qa1 qa2 qa3 kb0 kb1 s00 s01 s02 s03)
                  (tc-mma-m16n8k16 s10 s11 s12 s13 qa0 qa1 qa2 qa3 kb2 kb3 s10 s11 s12 s13))
                ;; Exact causal + bounds mask + scale
                (decl uint kc00 (+ k0 (shl tid4 (u 1)))) (decl uint kc01 (+ kc00 (u 1)))
                (decl uint kc10 (+ kc00 (u 8)))          (decl uint kc11 (+ kc10 (u 1)))
                (decl float sc (field p scale))
                (set! s00 (?: (and (< kc00 (field p M_k)) (or (== (field p causal) (u 0)) (<= kc00 qr0))) (* s00 sc) (f -1.0e30)))
                (set! s01 (?: (and (< kc01 (field p M_k)) (or (== (field p causal) (u 0)) (<= kc01 qr0))) (* s01 sc) (f -1.0e30)))
                (set! s10 (?: (and (< kc10 (field p M_k)) (or (== (field p causal) (u 0)) (<= kc10 qr0))) (* s10 sc) (f -1.0e30)))
                (set! s11 (?: (and (< kc11 (field p M_k)) (or (== (field p causal) (u 0)) (<= kc11 qr0))) (* s11 sc) (f -1.0e30)))
                (set! s02 (?: (and (< kc00 (field p M_k)) (or (== (field p causal) (u 0)) (<= kc00 qr1))) (* s02 sc) (f -1.0e30)))
                (set! s03 (?: (and (< kc01 (field p M_k)) (or (== (field p causal) (u 0)) (<= kc01 qr1))) (* s03 sc) (f -1.0e30)))
                (set! s12 (?: (and (< kc10 (field p M_k)) (or (== (field p causal) (u 0)) (<= kc10 qr1))) (* s12 sc) (f -1.0e30)))
                (set! s13 (?: (and (< kc11 (field p M_k)) (or (== (field p causal) (u 0)) (<= kc11 qr1))) (* s13 sc) (f -1.0e30)))
                ;; 4-lane register-only online Softmax (zero shared memory roundtrip!)
                (decl float rm0 (call fmaxf (call fmaxf s00 s01) (call fmaxf s10 s11)))
                (set! rm0 (call fmaxf rm0 (warp-shfl-xor rm0 (u 1))))
                (set! rm0 (call fmaxf rm0 (warp-shfl-xor rm0 (u 2))))
                (decl float rm1 (call fmaxf (call fmaxf s02 s03) (call fmaxf s12 s13)))
                (set! rm1 (call fmaxf rm1 (warp-shfl-xor rm1 (u 1))))
                (set! rm1 (call fmaxf rm1 (warp-shfl-xor rm1 (u 2))))
                (decl float nm0 (call fmaxf m0 rm0))
                (decl float nm1 (call fmaxf m1 rm1))
                (decl float al0 (?: (and (> l0 (f 0.0)) (> nm0 (f -1.0e29))) (expf (- m0 nm0)) (f 1.0)))
                (decl float al1 (?: (and (> l1 (f 0.0)) (> nm1 (f -1.0e29))) (expf (- m1 nm1)) (f 1.0)))
                (decl float e00 (?: (> s00 (f -1.0e29)) (expf (- s00 nm0)) (f 0.0)))
                (decl float e01 (?: (> s01 (f -1.0e29)) (expf (- s01 nm0)) (f 0.0)))
                (decl float e10 (?: (> s10 (f -1.0e29)) (expf (- s10 nm0)) (f 0.0)))
                (decl float e11 (?: (> s11 (f -1.0e29)) (expf (- s11 nm0)) (f 0.0)))
                (decl float e02 (?: (> s02 (f -1.0e29)) (expf (- s02 nm1)) (f 0.0)))
                (decl float e03 (?: (> s03 (f -1.0e29)) (expf (- s03 nm1)) (f 0.0)))
                (decl float e12 (?: (> s12 (f -1.0e29)) (expf (- s12 nm1)) (f 0.0)))
                (decl float e13 (?: (> s13 (f -1.0e29)) (expf (- s13 nm1)) (f 0.0)))
                (decl float rs0 (fadd-rn (fadd-rn e00 e01) (fadd-rn e10 e11)))
                (set! rs0 (fadd-rn rs0 (warp-shfl-xor rs0 (u 1))))
                (set! rs0 (fadd-rn rs0 (warp-shfl-xor rs0 (u 2))))
                (decl float rs1 (fadd-rn (fadd-rn e02 e03) (fadd-rn e12 e13)))
                (set! rs1 (fadd-rn rs1 (warp-shfl-xor rs1 (u 1))))
                (set! rs1 (fadd-rn rs1 (warp-shfl-xor rs1 (u 2))))
                (set! l0 (fma l0 al0 rs0)) (set! m0 nm0)
                (set! l1 (fma l1 al1 rs1)) (set! m1 nm1)
                (decl uint p0 (call kont_pack_f32x2_f16u32 e00 e01))
                (decl uint p1 (call kont_pack_f32x2_f16u32 e02 e03))
                (decl uint p2 (call kont_pack_f32x2_f16u32 e10 e11))
                (decl uint p3 (call kont_pack_f32x2_f16u32 e12 e13))
                (for (decl uint j (u 0)) (< j (u 16)) (+= j (u 1))
                  (set! (ref o0 j) (* (ref o0 j) al0)) (set! (ref o1 j) (* (ref o1 j) al0))
                  (set! (ref o2 j) (* (ref o2 j) al1)) (set! (ref o3 j) (* (ref o3 j) al1)))
                ;; Load V[16 x hd] transposed into `kvs[hd][12]` (each u32 packs (V[2t,d], V[2t+1,d]))
                (sg-barrier)
                (decl uint vt_t (bit-and lane (u 7)))
                (decl uint vt_k0 (+ k0 (shl vt_t (u 1))))
                (decl uint vt_k1 (+ vt_k0 (u 1)))
                (for (decl uint d (shr lane (u 3))) (< d hd) (+= d (u 4))
                  (decl uint vlo (?: (< vt_k0 (field p M_k))
                                     (cast uint (call __ldg (+ V (+ (* (call ulong vt_k0) (call ulong kv_str))
                                                                    (call ulong (+ (* kvh hd) d))))))
                                     (u 0)))
                  (decl uint vhi (?: (< vt_k1 (field p M_k))
                                     (cast uint (call __ldg (+ V (+ (* (call ulong vt_k1) (call ulong kv_str))
                                                                    (call ulong (+ (* kvh hd) d))))))
                                     (u 0)))
                  (set! (ref kvs (+ (* d (u 12)) vt_t)) (bit-or vlo (shl vhi (u 16)))))
                (sg-barrier)
                ;; Tensor Core `O += P @ V` (`16 x hd` FP32)
                ,@(%emit-oopp-pv-unrolled)
                (sg-barrier))
              (decl float inv0 (?: (> l0 (f 0.0)) (/ (f 1.0) l0) (f 0.0)))
              (decl float inv1 (?: (> l1 (f 0.0)) (/ (f 1.0) l1) (f 0.0)))
              ,@(%emit-oopp-out-store)))))
    (c-tree-validate! cst)
    (let ((viols (c-tree-audit-0ulp-report cst)))
      (unless (null? viols)
        (error "CUDA Tensor Core + OOPP GPU-DSL CST failed Audit0ULP check" viols)))
    cst))

(def (render-cuda-tensorcore-oopp-source) => :string
  (c-tree->string (build-cuda-tensorcore-oopp-cst)))
