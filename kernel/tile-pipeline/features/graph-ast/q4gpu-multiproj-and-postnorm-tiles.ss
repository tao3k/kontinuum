;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Lever A3 (`SC-10..SC-11`) `Q4_0_GPU` Single-Dispatch
;;; 3-Way / 2-Way Disjoint-Output Multi-Projection (`Q+K+V` / `Q+K`) and
;;; Fused `Split-K Reduce + Post-RMSNorm / Post-RMSNorm-Add`
;;; (`kernel/tile-pipeline/features/graph-ast/q4gpu-multiproj-and-postnorm-tiles.ss`).
;;;
;;; Architectural Guarantees (`Q4GpuMultiProjPostRmsNormAndParetoGluSafety.lean`):
;;;   - `Q4GpuTileMultiProjOp.` (`mg_qmm_q4gpu_multi3_m8/m16`, `B in [3..64]`):
;;;     Fuses 3-way (`Q+K+V`, `N2 > 0`) or 2-way (`Q+K`, `N2 == 0`) disjoint-output
;;;     projections sharing `X` into ONE GPU dispatch (`gx = gx0 + gx1 + gx2`),
;;;     saturating GPU cores with ZERO Split-K scratch, ZERO extra weight RAM,
;;;     and literal `0-ULP` bit-exactness vs `Q4GpuTileLinearOp.`.
;;;   - `Q4GpuRegDualKMultiProjM1Op.` (`mg_qmm_q4reg_dk_multi3_m1`, `B = 1`):
;;;     Zero-barrier Dual-K `256t` single-dispatch 3-way / 2-way projection for `B = 1`.
;;;   - `SplitKReducePostRmsNormOp.` (`mg_splitk_reduce_post_rmsnorm_f32`, `N <= 4096`):
;;;     Fuses ascending `S`-split partial-sum reduction with exact `mg_rmsnorm_b` /
;;;     `mg_rmsnorm_add_b` (`float4` FMA spine, register-resident `v_reg[4]`, `128 B` SRAM),
;;;     eliminating intermediate `[B, N]` DRAM write+read and `60` dispatches/wave.
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .cc)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/gpu-quant-tiles)

(export
  Q4GpuTileMultiProjOp.
  Q4GpuRegDualKMultiProjM1Op.
  SplitKReducePostRmsNormOp.
  +q4-gpu-multiproj-postnorm-catalog+
  emit-q4gpu-multiproj-postnorm-tiles-ast)

;; ---------------------------------------------------------------------------
;; 1. Single-Dispatch 3-Way / 2-Way Disjoint-Output `256t` `Q4_0_GPU` MMA
;;    (`mg_qmm_q4gpu_multi3_m8`, `mg_qmm_q4gpu_multi3_m16`, `SC-10`)
;; ---------------------------------------------------------------------------

(.def (Q4GpuTileMultiProjOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-notrans-multi3-proj-mma
  op-kind: 'linear staged-weights: 3 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm_multi3"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 64 bk: 64 bank-pad: 4 warps: 8 min-batch: 3 max-batch: 64
  operand-a-reuse: 8
  pso-name: (string-append "mg_qmm_q4gpu_multi3_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM   (.@ self bm))
             (m16? (fx= BM 16))
             (nm   (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar W0_gpu 0) (ro uchar W1_gpu 1) (ro uchar W2_gpu 2)
           (ro float X 3)
           (rw float Y0 4) (rw float Y1 5) (rw float Y2 6)
           (const uint N0 7) (const uint N1 8) (const uint N2 9)
           (const uint K 10) (const uint B 11))
          (decl uint gx  (gid-x))
          (decl uint gx0 (shr (+ N0 (u 63)) (int 6)))
          (decl uint gx1 (shr (+ N1 (u 63)) (int 6)))
          (decl uint gx2 (?: (> N2 (u 0)) (shr (+ N2 (u 63)) (int 6)) (u 0)))
          (decl uint b0  (* (gid-y) (u ,BM)))
          (if (or (>= gx (+ (+ gx0 gx1) gx2)) (>= b0 B)) ((return)))
          (decl uint m_idx (?: (< gx gx0) (u 0) (?: (< gx (+ gx0 gx1)) (u 1) (u 2))))
          (decl uint lgx   (?: (== m_idx (u 0)) gx (?: (== m_idx (u 1)) (- gx gx0) (- gx (+ gx0 gx1)))))
          (decl uint N_cur (?: (== m_idx (u 0)) N0 (?: (== m_idx (u 1)) N1 N2)))
          (decl uint n0_base (shl lgx (int 6)))
          (if (>= n0_base N_cur) ((return)))
          (decl uint bm   (call min (u ,BM) (- B b0)))
          (decl uint nt32 (shr (+ N_cur (u 31)) (int 5)))
          (decl uint nk64 (shr K (int 6)))
          (local-array half sA  (* BM +q4gpu-sa-stride+))
          (local-array half sB0 (* 64 +q4gpu-sb-stride+))
          (local-array half sB1 (* 64 +q4gpu-sb-stride+))
          (mma-acc-typed #f c0)
          (when-compile m16? (mma-acc-typed #f c1))
          (decl uint is_n1_sg (shr sg (int 2)))
          (decl uint sg_n (* (bit-and sg (u 3)) (u 8)))
          (decl uint is_n1 (shr tid (int 7)))
          (decl uint ltid  (bit-and tid (u 127)))
          (decl uint a_r (shr tid (int 4)))
          (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
          (decl uint nc4 (bit-and ltid (u 7)))
          (decl uint kg  (shr ltid (int 3)))
          (decl uint tn_safe (call min (+ (shl lgx (int 1)) is_n1) (- nt32 (u 1))))
          (decl (lptr-rw half) sb_dst (+ (?: (!= is_n1 (u 0)) sB1 sB0)
                                         (+ (* (shl kg (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
          (decl (gptr-ro uchar) W_cur (?: (== m_idx (u 0)) W0_gpu (?: (== m_idx (u 1)) W1_gpu W2_gpu)))
          (decl (gptr-rw float) Y_cur (?: (== m_idx (u 0)) Y0 (?: (== m_idx (u 1)) Y1 Y2)))
          (decl (gptr-ro uchar) tptr (+ W_cur (* (* (call ulong tn_safe) (call ulong nk64)) (ul 1152))))
          (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (decl uint2 v_cur  (ref (cast-ro uint2 tptr) ltid))
          (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint k0 (shl kp (int 6)))
            (if (< a_r (u ,BM))
              ((if (and (< a_r bm) (< (+ k0 a_c) K))
                 ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
                    (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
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
               (set! (ref Y_cur idx) val))))))))

;; ---------------------------------------------------------------------------
;; 2. Single-Dispatch 3-Way / 2-Way `256t` Dual-K Register-Tile `B = 1`
;;    (`mg_qmm_q4reg_dk_multi3_m1`, `SC-10`)
;; ---------------------------------------------------------------------------

(.def (Q4GpuRegDualKMultiProjM1Op. self [TileOpBase.])
  op-family: 'q4-gpu-native-reg
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-dualk-multi3-reg-tile
  op-kind: 'linear staged-weights: 3 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm_multi3"
  accum-prec: 'fp32-zero-ulp
  bm: 1 bn: 32 bk: 64 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 1
  sram-bytes: 4096 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_qmm_q4reg_dk_multi3_m1"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_qmm_q4reg_dk_multi3_m1
        ((ro uchar W0_gpu 0) (ro uchar W1_gpu 1) (ro uchar W2_gpu 2)
         (ro float X 3)
         (rw float Y0 4) (rw float Y1 5) (rw float Y2 6)
         (const uint N0 7) (const uint N1 8) (const uint N2 9)
         (const uint K 10) (const uint B 11))
        (decl uint gx  (gid-x))
        (decl uint gx0 (shr (+ N0 (u 31)) (int 5)))
        (decl uint gx1 (shr (+ N1 (u 31)) (int 5)))
        (decl uint gx2 (?: (> N2 (u 0)) (shr (+ N2 (u 31)) (int 5)) (u 0)))
        (if (or (>= gx (+ (+ gx0 gx1) gx2)) (== B (u 0))) ((return)))
        (decl uint m_idx (?: (< gx gx0) (u 0) (?: (< gx (+ gx0 gx1)) (u 1) (u 2))))
        (decl uint tn    (?: (== m_idx (u 0)) gx (?: (== m_idx (u 1)) (- gx gx0) (- gx (+ gx0 gx1)))))
        (decl uint N_cur (?: (== m_idx (u 0)) N0 (?: (== m_idx (u 1)) N1 N2)))
        (decl uint n0    (* tn (u 32)))
        (if (>= n0 N_cur) ((return)))
        (decl (gptr-ro uchar) W_cur (?: (== m_idx (u 0)) W0_gpu (?: (== m_idx (u 1)) W1_gpu W2_gpu)))
        (decl (gptr-rw float) Y_cur (?: (== m_idx (u 0)) Y0 (?: (== m_idx (u 1)) Y1 Y2)))
        (decl uint nk64 (shr K (int 6)))
        (decl uint is_k1 (shr tid (int 7)))
        (decl uint ltid  (bit-and tid (u 127)))
        (decl uint nc4   (bit-and ltid (u 7)))
        (decl uint kg    (shr ltid (int 3)))
        (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
        (decl (gptr-ro uchar) tptr (+ W_cur (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
        (decl half2 h1032 (call half2 (f16-lit 1032.0)))
        (decl float4 a0 (call float4 (f 0.0)))
        (decl (gptr-ro float) xp (+ X (shl kg (int 2))))
        (if (< is_k1 nk64)
          ((decl (gptr-ro uchar) t0 (+ tptr (* (call ulong is_k1) (ul 1152))))
           (decl uint2 v_cur  (ref (cast-ro uint2 t0) ltid))
           (decl half4 hd_cur (ref (cast-ro half4 (+ t0 (ul 1024))) hs4_idx))
           (for (decl uint kp is_k1) (< kp nk64) (+= kp (u 2))
             (decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
             (decl half4 hd hd_cur)
             (decl uint kp2 (+ kp (u 2)))
             (if (< kp2 nk64)
               ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp2) (ul 1152))))
                (set! v_cur  (ref (cast-ro uint2 tnx) ltid))
                (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
             (splice (emit-q4-gpu-unpack-ktrans-reg4 L 'vx 'vy 'hd "w"))
             (decl float4 xv (ld-ro float4 (+ xp (shl kp (int 6)))))
             (+= a0 (+ (+ (* w0 (field xv x)) (* w1 (field xv y)))
                       (+ (* w2 (field xv z)) (* w3 (field xv w))))))))
        (local-array float sRed 1024)
        (st-local float4 (+ sRed (+ (shl is_k1 (int 9)) (+ (shl kg (int 5)) (shl nc4 (int 2))))) a0)
        (barrier)
        (if (< tid (u 32))
          ((decl float s (f 0.0))
           (pragma-unroll)
           (for (decl uint j (u 0)) (< j (u 16)) (++ j)
             (+= s (+ (ref sRed (+ (shl j (int 5)) tid))
                      (ref sRed (+ (u 512) (+ (shl j (int 5)) tid))))))
           (if (< (+ n0 tid) N_cur)
             ((set! (ref Y_cur (call ulong (+ n0 tid))) s))))))))

;; ---------------------------------------------------------------------------
;; 3. Fused `Split-K Reduce + Post-RMSNorm / Post-RMSNorm-Add`
;;    (`mg_splitk_reduce_post_rmsnorm_f32`, `SC-11`, `128 B` SRAM, `0-ULP`)
;;    Register-resident (`v_reg[4]` for `N <= 4096`, `N % 4 == 0`, `bx = 256`).
;;    Replicates exact ascending `s = 0..S-1` Split-K reduction and exact
;;    256t `float4` FMA `mg_rmsnorm_b` / `mg_rmsnorm_add_b` spine!
;; ---------------------------------------------------------------------------

(.def (SplitKReducePostRmsNormOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma
  feature-name: 'q4-gpu-native-mma
  tile-family: 'splitk-deterministic-reduce-post-rmsnorm
  op-kind: 'reduce staged-weights: 0 dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_splitk_reduce"
  accum-prec: 'fp32-zero-ulp
  bm: 16 bn: 256 bk: 1 bank-pad: 0 warps: 8 min-batch: 3 max-batch: 16
  sram-bytes: 128 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_splitk_reduce_post_rmsnorm_f32"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_splitk_reduce_post_rmsnorm_f32
        ((ro float P 0) (ro float W_norm 1) (rw float Y 2)
         (const uint N 3) (const uint B 4) (const uint S 5)
         (const float eps 6) (const uint ctrl 7))
        (decl uint r (gid-x))
        (if (or (>= r B) (> N (u 4096))) ((return)))
        (decl uint add_y (bit-and ctrl (u 1)))
        (decl uint has_w (bit-and (shr ctrl (int 1)) (u 1)))
        (decl uint n4 (shr N (int 2)))
        (decl ulong stride_s (* (call ulong B) (call ulong N)))
        (decl ulong row_off  (* (call ulong r) (call ulong N)))
        (local-array float sSh 32)
        (array-decl float4 v_reg 4)
        (decl float4 s4 (call float4 (f 0.0)))
        (decl uint slot (u 0))
        (for (decl uint i tid) (< i n4) (+= i (u 256))
          (decl ulong c_off (+ row_off (call ulong (shl i (int 2)))))
          (decl float4 acc (call float4 (f 0.0)))
          (for (decl uint s (u 0)) (< s S) (++ s)
            (+= acc (ld-ro float4 (+ P (+ (* (call ulong s) stride_s) c_off)))))
          (set! (ref v_reg slot) acc)
          (+= slot (u 1))
          (set! s4 (fma acc acc s4)))
        (decl float ws (warp-sum (+ (+ (field s4 x) (field s4 y)) (+ (field s4 z) (field s4 w)))))
        (if (== lane (u 0)) ((set! (ref sSh sg) ws)))
        (barrier)
        (if (< tid (u 32))
          ((decl float wv (?: (< tid (u 8)) (ref sSh tid) (f 0.0)))
           (decl float tot (warp-sum wv))
           (if (== tid (u 0))
             ((set! (ref sSh (int 0)) (call rsqrt (+ (/ tot (call float N)) eps)))))))
        (barrier)
        (decl float inv (ref sSh (int 0)))
        (decl (gptr-ro float4) w4 (cast-ro float4 W_norm))
        (decl (gptr-rw float) y_row (+ Y row_off))
        (set! slot (u 0))
        (for (decl uint i tid) (< i n4) (+= i (u 256))
          (decl float4 v   (ref v_reg slot))
          (+= slot (u 1))
          (decl float4 wv  (?: (!= has_w (u 0)) (ref w4 i) (call float4 (f 1.0))))
          (decl float4 out (* (* v inv) wv))
          (decl uint c0 (shl i (int 2)))
          (if (!= add_y (u 0))
            ((+= (ref y_row c0)              (field out x))
             (+= (ref y_row (+ c0 (u 1)))    (field out y))
             (+= (ref y_row (+ c0 (u 2)))    (field out z))
             (+= (ref y_row (+ c0 (u 3)))    (field out w)))
            ((set! (ref y_row c0)            (field out x))
             (set! (ref y_row (+ c0 (u 1)))  (field out y))
             (set! (ref y_row (+ c0 (u 2)))  (field out z))
             (set! (ref y_row (+ c0 (u 3)))  (field out w))))))))

(def +q4-gpu-multiproj-postnorm-catalog+
  (list
    (.cc Q4GpuTileMultiProjOp. bm: 8  min-batch: 3 max-batch: 8)
    (.cc Q4GpuTileMultiProjOp. bm: 16 min-batch: 9 max-batch: 64)
    Q4GpuRegDualKMultiProjM1Op.
    SplitKReducePostRmsNormOp.))

(def (emit-q4gpu-multiproj-postnorm-tiles-ast (L MetalTileLowering.))
  (map (lambda (op) ((.@ op .emit-ast) L)) +q4-gpu-multiproj-postnorm-catalog+))
