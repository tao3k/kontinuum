;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Barrier-Free Direct-Grid Multi-Projection `Q4_0_GPU` Megakernel AST
;;; (`kernel/tile-pipeline/features/msl-staging/persistent-megakernel-direct-proj-ast.ss`):
;;;   Emits 4 single-pointer, zero-atomic, zero-`coherent(device)`, literal `0-ULP`
;;;   direct-grid multi-projection kernels into Persistent Megakernel VM `slot 7`:
;;;     1. `kont_direct_cat2_vm_q4gpu_m1`: `B = 1` `4,096 B` SRAM `256t` Dual-K
;;;        (`W_a + W_b + PAIR_CONCAT` -> `1` full-grid dispatch, `0` spin-wait).
;;;     2. `kont_direct_qkv_vm_q4gpu_m1`: `B = 1` `4,096 B` SRAM `256t` Dual-K
;;;        (`W_q + W_k + W_v` -> `1` full-grid dispatch, eliminates K/V wave tails).
;;;     3. `kont_direct_qkv_vm_q4gpu_m8`: `B in [3..8]` `256t` `BN = 64` Dual-N MMA
;;;        (`W_q + W_k + W_v` -> `1` dispatch, zero Split-K & zero reduce passes).
;;;     4. `kont_direct_qkv_vm_q4gpu_m16`: `B in [9..64]` `256t` `BN = 64` Dual-N MMA
;;;        (`W_q + W_k + W_v` -> `1` dispatch, zero Split-K & zero reduce passes).
;;;     5. `kont_direct_rmsnorm_qkv_vm_q4gpu_m8`: `B in [3..8]` `256t` `BN = 64`
;;;        (`RMSNorm + W_q + W_k + W_v` -> `1` dispatch, eliminates 8-TG norm barrier).
;;;     6. `kont_direct_rmsnorm_qkv_vm_q4gpu_m16`: `B in [9..64]` `256t` `BN = 64`
;;;        (`RMSNorm + W_q + W_k + W_v` -> `1` dispatch, `11,456 B` SRAM, `0-ULP`).
;;;
;;; Formal Verification Alignment (`tao3k/lean-poo`):
;;;   - `dev/proofs/lean/persistent-cps-mimo/DirectGridProjectionAndMultiProfilePvmSafety.lean`
;;;     (Theorems 1-9 & `[RED-NEG 66..68]`).
;;;   - `dev/proofs/lean/persistent-cps-mimo/WideWaveFusedRmsNormQ4GpuSafety.lean`
;;;     (`ww_rmsnorm_prologue_bit_identical`, `ww_sram_and_alias_bounded`).
;;;
;;; Pure Gerbil Scheme + `:tao3k/kontinuum/kernel/s-tile-lang` AST (ZERO C/FFI).

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/gpu-quant-tiles
                 +q4gpu-sa-stride+
                 +q4gpu-sb-stride+
                 emit-q4-gpu-unpack-ktrans-u2
                 emit-q4-gpu-unpack-ktrans-reg4)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/ordered-spine-fused-quant-tiles
                 emit-rmsnorm-prologue-256))

(export
  +direct-proj-b1-tg-threads+
  +direct-proj-b1-sram-bytes+
  emit-persistent-megakernel-direct-proj-kernels)

(def +direct-proj-b1-tg-threads+ 256)
(def +direct-proj-b1-sram-bytes+ 4096)

;; Single-pointer `256t` Dual-K `Q4_0_GPU` tile body (ZERO branch duplication,
;; identical register footprint & `0-ULP` reduction order to `mg_qmm_q4reg_dk_m1`).
;; When `fused-rmsnorm?` is `#t`, applies `inv` and `W_norm` inline (`0-ULP` = `mg_rmsnorm_b`).
(def (%emit-single-ptr-dk-tail L (fused-rmsnorm? #f))
  `((decl uint n0 (shl lt (int 5)))
    (decl uint nk64 (shr K (int 6)))
    (decl uint is_k1 (shr tid (int 7)))
    (decl uint ltid  (bit-and tid (u 127)))
    (decl uint nc4   (bit-and ltid (u 7)))
    (decl uint kg    (shr ltid (int 3)))
    (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
    (decl half2 h1032 (call half2 (call half (f 1032.0))))
    (decl uint r_off (+ (shl is_k1 (int 9)) (+ (shl kg (int 5)) (shl nc4 (int 2)))))
    (decl (device const uchar *) tptr (+ W_sel (* (* (call ulong lt) (call ulong nk64)) (ul 1152))))
    (decl float4 a0 (call float4 (f 0.0)))
    (if (< is_k1 nk64)
      ((decl (device const uchar *) t0 (+ tptr (* (call ulong is_k1) (ul 1152))))
       (decl uint2 v_cur  (ref (cast (device const uint2 *) t0) ltid))
       (decl half4 hd_cur (ref (cast (device const half4 *) (+ t0 (ul 1024))) hs4_idx))
       (for (decl uint kp is_k1) (< kp nk64) (+= kp (u 2))
         (decl uint vx (field v_cur x))
         (decl uint vy (field v_cur y))
         (decl half4 hd hd_cur)
         (decl uint kp2 (+ kp (u 2)))
         (if (< kp2 nk64)
           ((decl (device const uchar *) tnx (+ tptr (* (call ulong kp2) (ul 1152))))
            (set! v_cur  (ref (cast (device const uint2 *) tnx) ltid))
            (set! hd_cur (ref (cast (device const half4 *) (+ tnx (ul 1024))) hs4_idx))))
         ,@(emit-q4-gpu-unpack-ktrans-reg4 L 'vx 'vy 'hd "w")
         ,@(if fused-rmsnorm?
             `((decl uint xoff (+ (shl kg (int 2)) (shl kp (int 6))))
               (decl float4 x_raw (deref-cast (device const float4 *) (+ X xoff)))
               (decl float4 w_raw (deref-cast (device const float4 *) (+ W_norm xoff)))
               (decl float4 xv (* (* x_raw inv) w_raw)))
             `((decl float4 xv (deref-cast (device const float4 *) (+ (+ X (shl kg (int 2))) (shl kp (int 6)))))))
         (+= a0 (+ (+ (* w0 (field xv x)) (* w1 (field xv y)))
                   (+ (* w2 (field xv z)) (* w3 (field xv w))))))))
    (set! (deref-cast (threadgroup float4 *) (+ sRed r_off)) a0)
    (tg-barrier)
    (if (< tid (u 32))
      ((decl float s (f 0.0))
       (pragma-unroll)
       (for (decl uint j (u 0)) (< j (u 16)) (++ j)
         (+= s (+ (ref sRed (+ (shl j (int 5)) tid))
                  (ref sRed (+ (u 512) (+ (shl j (int 5)) tid))))))
       (if (< (+ n0 tid) N_sel)
         ((decl uint idx (+ ycol_sel (+ n0 tid)))
          (set! (ref Y_sel idx) (?: (!= add_sel (u 0)) (+ (ref Y_sel idx) s) s))))))))

;; Single-dispatch `256t` `BN = 64` Dual-N MMA Tri-Proj QKV (`BM in {8, 16}`),
;; optionally fusing the exact 256t `mg_rmsnorm_b` prologue (`fused-rmsnorm? = #t`):
;; shares exact `Q4GpuTileLinearOp.` K-tile reduction order (`0-ULP` exact!)
;; while collapsing `(RMSNorm +) W_q + W_k + W_v` into `1` launch.
(def (%emit-direct-qkv-mma-kernel L nm BM (fused-rmsnorm? #f))
  (let* ((m16? (fx= BM 16))
         (args (if fused-rmsnorm?
                 (tile-args L
                   ((ro uchar Wq 0) (ro uchar Wk 1) (ro uchar Wv 2) (ro float X 3) (ro float W_norm 4)
                    (rw float Oq 5) (rw float Ok 6) (rw float Ov 7)
                    (const uint K 8) (const uint Nq 9) (const uint Nk 10) (const uint Nv 11)
                    (const uint B 12) (const uint add_flags 13) (const float eps 14)))
                 (tile-args L
                   ((ro uchar Wq 0) (ro uchar Wk 1) (ro uchar Wv 2) (ro float X 3)
                    (rw float Oq 4) (rw float Ok 5) (rw float Ov 6)
                    (const uint K 7) (const uint Nq 8) (const uint Nk 9) (const uint Nv 10)
                    (const uint B 11) (const uint add_flags 12))))))
    (.call L .kernel-2d-tid nm args
      (tile-ir-stmts L
      (decl uint gx  (gid-x))
      (decl uint gxq (shr (+ Nq (u 63)) (int 6)))
      (decl uint gxk (shr (+ Nk (u 63)) (int 6)))
      (decl uint gxv (shr (+ Nv (u 63)) (int 6)))
      (decl uint b0  (* (gid-y) (u ,BM)))
      (if (or (>= gx (+ (+ gxq gxk) gxv)) (>= b0 B)) ((return)))
      (decl bool is_q (< gx gxq))
      (decl bool is_k (and (>= gx gxq) (< gx (+ gxq gxk))))
      (decl (gptr-ro uchar) W_cur (?: is_q Wq (?: is_k Wk Wv)))
      (decl (gptr-rw float) Y_cur (?: is_q Oq (?: is_k Ok Ov)))
      (decl uint lgx     (?: is_q gx (?: is_k (- gx gxq) (- gx (+ gxq gxk)))))
      (decl uint N_cur   (?: is_q Nq (?: is_k Nk Nv)))
      (decl uint add_cur (?: is_q (bit-and add_flags (u 1))
                             (?: is_k (bit-and (shr add_flags (int 1)) (u 1))
                                      (bit-and (shr add_flags (int 2)) (u 1)))))
      (decl uint n0_base (shl lgx (int 6)))
      (if (>= n0_base N_cur) ((return)))
      (decl uint bm   (call min (u ,BM) (- B b0)))
      (decl uint nt32 (shr (+ N_cur (u 31)) (int 5)))
      (decl uint nk64 (shr K (int 6)))
      (local-array half sA  (* BM +q4gpu-sa-stride+))
      (local-array half sB0 (* 64 +q4gpu-sb-stride+))
      (local-array half sB1 (* 64 +q4gpu-sb-stride+))
      (when-compile fused-rmsnorm?
        (local-array float sInv 16)
        (decl (lptr-rw float) sSh (lcast float sB0))
        (splice (emit-rmsnorm-prologue-256 L BM 'sSh 'sInv)))
      (mma-acc-typed #f c0)
      (when-compile m16? (mma-acc-typed #f c1))
      (decl uint is_n1_sg (shr sg (int 2)))
      (decl uint sg_n (* (bit-and sg (u 3)) (u 8)))
      (decl uint is_n1 (shr tid (int 7)))
      (decl uint ltid  (bit-and tid (u 127)))
      (decl uint a_r (shr tid (int 4)))
      (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
      (when-compile fused-rmsnorm?
        (decl float inv_a (?: (< a_r bm) (ref sInv a_r) (f 0.0))))
      (decl uint nc4 (bit-and ltid (u 7)))
      (decl uint kg  (shr ltid (int 3)))
      (decl uint tn_safe (call min (+ (shl lgx (int 1)) is_n1) (- nt32 (u 1))))
      (decl (lptr-rw half) sb_dst (+ (?: (!= is_n1 (u 0)) sB1 sB0)
                                     (+ (* (shl kg (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
      (decl (gptr-ro uchar) tptr (+ W_cur (* (* (call ulong tn_safe) (call ulong nk64)) (ul 1152))))
      (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
      (decl half2 h1032 (call half2 (f16-lit 1032.0)))
      (decl uint2 v_cur  (ref (cast-ro uint2 tptr) ltid))
      (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
      (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
        (decl uint k0 (shl kp (int 6)))
        (if (< a_r (u ,BM))
          ((if (and (< a_r bm) (< (+ k0 a_c) K))
             ((when-compile fused-rmsnorm?
                (decl float4 wn (ld-ro float4 (+ W_norm (+ k0 a_c))))
                (decl float4 xs (fma (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c)))
                                     (call float4 inv_a) (call float4 (f 0.0))))
                (st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
                  (f32x4->f16x4 (* xs wn))))
              (when-compile (not fused-rmsnorm?)
                (st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
                  (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c)))))))
             ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))))
        (decl uint vx (field v_cur x))
        (decl uint vy (field v_cur y))
        (splice (emit-q4-gpu-unpack-ktrans-u2 L 'vx 'vy 'hd_cur 'sb_dst))
        (barrier)
        (decl uint kp1 (+ kp (u 1)))
        (if (< kp1 nk64)
          ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
           (set! v_cur  (ref (cast-ro uint2 tnx) ltid))
           (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
        (decl (lptr-rw half) sb_my (?: (!= is_n1_sg (u 0)) sB1 sB0))
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
          (mma-frag mb)  (mma-load mb sb_my +q4gpu-sb-stride+ sg_n kk #f)
          (mma-frag ma0) (mma-load ma0 sA +q4gpu-sa-stride+ kk (u 0) #f)
          (mma-mulacc c0 ma0 mb)
          (when-compile m16?
            (mma-frag ma1) (mma-load ma1 sA +q4gpu-sa-stride+ kk (u 8) #f)
            (mma-mulacc c1 ma1 mb)))
        (barrier))
      (decl (lptr-rw float) sC0 (lcast float sB0))
      (decl (lptr-rw float) sC1 (lcast float sB1))
      (if (== is_n1_sg (u 0))
        ((mma-store c0 sC0 32 sg_n (u 0))
         (when-compile m16? (mma-store c1 sC0 32 sg_n (u 8))))
        ((mma-store c0 sC1 32 sg_n (u 0))
         (when-compile m16? (mma-store c1 sC1 32 sg_n (u 8)))))
      (barrier)
      (for (decl uint i tid) (< i (* bm (u 64))) (+= i (u 256))
        (decl uint r   (shr i (int 6)))
        (decl uint c64 (bit-and i (u 63)))
        (if (< (+ n0_base c64) N_cur)
          ((decl uint c32 (bit-and c64 (u 31)))
           (decl uint si  (+ (shl r (int 5)) c32))
           (decl float val (?: (>= c64 (u 32)) (ref sC1 si) (ref sC0 si)))
           (decl ulong idx (+ (* (call ulong (+ b0 r)) (call ulong N_cur)) (call ulong (+ n0_base c64))))
           (set! (ref Y_cur idx) (?: (!= add_cur (u 0)) (+ (ref Y_cur idx) val) val)))))))))

(def (emit-persistent-megakernel-direct-proj-kernels (L MetalTileLowering.))
  (let* ((ro-u8  (.call L .gptr-ro 'uchar))
         (ro-f32 (.call L .gptr-ro 'float))
         (rw-f32 (.call L .gptr-rw 'float))
         (tail   (%emit-single-ptr-dk-tail L))
         (k-cat2-m1
           `(kernel kont_direct_cat2_vm_q4gpu_m1
              (,(.call L .buf-arg ro-u8  'W0 0)
               ,(.call L .buf-arg ro-u8  'W1 1)
               ,(.call L .buf-arg ro-f32 'X  2)
               ,(.call L .buf-arg rw-f32 'Y  3)
               ,(.call L .const-arg 'uint4 'dims 4)
               (uint tgid threadgroup_position_in_grid)
               (uint tid  thread_index_in_threadgroup))
              (tg-array float sRed 1024)
              (decl uint N0 (field dims x))
              (decl uint N1 (field dims y))
              (decl uint K  (field dims z))
              (decl uint t0 (shr (+ N0 (u 31)) (int 5)))
              (decl uint t1 (shr (+ N1 (u 31)) (int 5)))
              (if (>= tgid (+ t0 t1)) ((return)))
              (decl bool is1 (>= tgid t0))
              (decl (device const uchar *) W_sel (?: is1 W1 W0))
              (decl (device float *) Y_sel Y)
              (decl uint lt       (?: is1 (- tgid t0) tgid))
              (decl uint N_sel    (?: is1 N1 N0))
              (decl uint ycol_sel (?: is1 N0 (u 0)))
              (decl uint add_sel  (u 0))
              ,@tail))
         (k-qkv-m1
           `(kernel kont_direct_qkv_vm_q4gpu_m1
              (,(.call L .buf-arg ro-u8  'Wq 0)
               ,(.call L .buf-arg ro-u8  'Wk 1)
               ,(.call L .buf-arg ro-u8  'Wv 2)
               ,(.call L .buf-arg ro-f32 'X  3)
               ,(.call L .buf-arg rw-f32 'Oq 4)
               ,(.call L .buf-arg rw-f32 'Ok 5)
               ,(.call L .buf-arg rw-f32 'Ov 6)
               ,(.call L .const-arg 'uint4 'dims0 7)
               ,(.call L .const-arg 'uint4 'dims1 8)
               (uint tgid threadgroup_position_in_grid)
               (uint tid  thread_index_in_threadgroup))
              (tg-array float sRed 1024)
              (decl uint K  (field dims0 x))
              (decl uint Nq (field dims0 y))
              (decl uint Nk (field dims0 z))
              (decl uint Nv (field dims0 w))
              (decl uint fl (field dims1 x))
              (decl uint tq (shr (+ Nq (u 31)) (int 5)))
              (decl uint tk (shr (+ Nk (u 31)) (int 5)))
              (decl uint tv (shr (+ Nv (u 31)) (int 5)))
              (if (>= tgid (+ (+ tq tk) tv)) ((return)))
              (decl bool is_q (< tgid tq))
              (decl bool is_k (and (>= tgid tq) (< tgid (+ tq tk))))
              (decl (device const uchar *) W_sel (?: is_q Wq (?: is_k Wk Wv)))
              (decl (device float *) Y_sel       (?: is_q Oq (?: is_k Ok Ov)))
              (decl uint lt       (?: is_q tgid (?: is_k (- tgid tq) (- tgid (+ tq tk)))))
              (decl uint N_sel    (?: is_q Nq (?: is_k Nk Nv)))
              (decl uint add_sel  (?: is_q (bit-and fl (u 1))
                                      (?: is_k (bit-and (shr fl (int 1)) (u 1))
                                               (bit-and (shr fl (int 2)) (u 1)))))
              (decl uint ycol_sel (u 0))
              ,@tail))
         (tail-rms (%emit-single-ptr-dk-tail L #t))
         (k-rms-qkv-m1
           `(kernel kont_direct_rmsnorm_qkv_vm_q4gpu_m1
              (,(.call L .buf-arg ro-u8  'Wq 0)
               ,(.call L .buf-arg ro-u8  'Wk 1)
               ,(.call L .buf-arg ro-u8  'Wv 2)
               ,(.call L .buf-arg ro-f32 'X  3)
               ,(.call L .buf-arg ro-f32 'W_norm 4)
               ,(.call L .buf-arg rw-f32 'Oq 5)
               ,(.call L .buf-arg rw-f32 'Ok 6)
               ,(.call L .buf-arg rw-f32 'Ov 7)
               ,(.call L .const-arg 'uint4 'dims0 8)
               ,(.call L .const-arg 'uint4 'dims1 9)
               (uint tgid threadgroup_position_in_grid)
               (uint tid  thread_index_in_threadgroup))
              (tg-array float sRed 1024)
              (decl uint K  (field dims0 x))
              (decl uint Nq (field dims0 y))
              (decl uint Nk (field dims0 z))
              (decl uint Nv (field dims0 w))
              (decl uint fl (field dims1 x))
              (decl float eps (call-t as_type (float) (field dims1 y)))
              (decl uint tq (shr (+ Nq (u 31)) (int 5)))
              (decl uint tk (shr (+ Nk (u 31)) (int 5)))
              (decl uint tv (shr (+ Nv (u 31)) (int 5)))
              (if (>= tgid (+ (+ tq tk) tv)) ((return)))
              ;; Exact 256t `float4` `fma` + `simd_sum` RMSNorm inverse scale (`0-ULP` = `mg_rmsnorm_b`).
              (decl uint n4 (shr K (int 2)))
              (decl float4 s4 (call float4 (f 0.0)))
              (for (decl uint i tid) (< i n4) (+= i (u 256))
                (decl float4 xv4 (deref-cast (device const float4 *) (+ X (shl i (int 2)))))
                (set! s4 (call fma xv4 xv4 s4)))
              (decl float s_rms ,(.call L .warp-sum '(+ (+ (field s4 x) (field s4 y)) (+ (field s4 z) (field s4 w)))))
              (if (== (bit-and tid (u 31)) (u 0)) ((set! (ref sRed (shr tid (int 5))) s_rms)))
              (tg-barrier)
              (if (< tid (u 32))
                ((decl float wv (?: (< tid (u 8)) (ref sRed tid) (f 0.0)))
                 (decl float tot ,(.call L .warp-sum 'wv))
                 (if (== tid (u 0)) ((set! (ref sRed (u 0)) (call rsqrt (+ (/ tot (call float K)) eps)))))))
              (tg-barrier)
              (decl float inv (ref sRed (u 0)))
              (tg-barrier)
              (decl bool is_q (< tgid tq))
              (decl bool is_k (and (>= tgid tq) (< tgid (+ tq tk))))
              (decl (device const uchar *) W_sel (?: is_q Wq (?: is_k Wk Wv)))
              (decl (device float *) Y_sel       (?: is_q Oq (?: is_k Ok Ov)))
              (decl uint lt       (?: is_q tgid (?: is_k (- tgid tq) (- tgid (+ tq tk)))))
              (decl uint N_sel    (?: is_q Nq (?: is_k Nk Nv)))
              (decl uint add_sel  (?: is_q (bit-and fl (u 1))
                                      (?: is_k (bit-and (shr fl (int 1)) (u 1))
                                               (bit-and (shr fl (int 2)) (u 1)))))
              (decl uint ycol_sel (u 0))
              ,@tail-rms)))
    (list k-cat2-m1
          k-qkv-m1
          k-rms-qkv-m1
          (%emit-direct-qkv-mma-kernel L 'kont_direct_qkv_vm_q4gpu_m8          8  #f)
          (%emit-direct-qkv-mma-kernel L 'kont_direct_qkv_vm_q4gpu_m16         16 #f)
          (%emit-direct-qkv-mma-kernel L 'kont_direct_rmsnorm_qkv_vm_q4gpu_m8  8  #t)
          (%emit-direct-qkv-mma-kernel L 'kont_direct_rmsnorm_qkv_vm_q4gpu_m16 16 #t))))
