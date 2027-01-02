;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Deterministic Split-K `256t` Dual-N `BN=64` `Q4_0_GPU`
;;; Narrow-Batch Linear MMA (`BM in {8, 16}`, `S in {2, 4}`) and Fixed-Order
;;; FP32 Partial-Sum Reduction (`kernel/tile-pipeline/features/graph-ast/split-k-quant-tiles.ss`).
;;;
;;; Eliminates narrow-N GPU wave-tail quantization (e.g., `N=2560, gx=40` over
;;; `38` concurrent `256t` slots on 19-core GPUs) with ZERO atomics, ZERO extra
;;; weight DRAM, and `<= 1 MiB` SLC-resident partial scratch (Lean Theorem 32).
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .cc)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/gpu-quant-tiles)

(export
  Q4GpuSplitKLinearOp.
  Q4GpuWksSplitKLinearOp.
  Q4GpuWksSplitKLinearM16Op.
  SplitKReduceOp.
  Q4GpuRegDualKLinearOp.
  Q4GpuRegDualKLmHeadOp.
  Q4GpuTileDualProjOp.
  +q4-gpu-splitk-op-catalog+
  emit-split-k-quant-tiles-ast)

(.def (Q4GpuSplitKLinearOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-notrans-splitk-mma
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm_sk"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 64 bk: 64 bank-pad: 4 warps: 8 min-batch: 5 max-batch: 16
  operand-a-reuse: 2
  pso-name: (string-append "mg_qmm_q4gpu_sk_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM   (.@ self bm))
             (m16? (fx= BM 16))
             (nm   (string->symbol (.@ self pso-name))))
        ;; Deterministic Split-K (`gy = S in {2, 4}`, `B <= BM`, Lean Theorem 32):
        ;; Each split `s = gid-y` covers `[s*nk64/S .. (s+1)*nk64/S)` and writes
        ;; disjoint FP32 partial outputs to `P[(s*B + r)*N + c]`.
        (tile-kernel-2d-tid L nm
          ((ro uchar W_gpu 0) (ro float X 1) (rw float P 2)
           (const uint N 3) (const uint K 4) (const uint B 5) (const uint S 6))
          (decl uint gx (gid-x))
          (decl uint s  (gid-y))
          (decl uint n0_base (shl gx (int 6)))
          (if (or (>= n0_base N) (>= s S) (== B (u 0))) ((return)))
          (decl uint bm (call min (u ,BM) B))
          (decl uint nt32 (shr (+ N (u 31)) (int 5)))
          (decl uint nk64 (shr K (int 6)))
          (decl uint kp_lo (/ (* s nk64) S))
          (decl uint kp_hi (/ (* (+ s (u 1)) nk64) S))
          (if (>= kp_lo kp_hi) ((return)))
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
          (decl uint tn_safe (call min (+ (shl gx (int 1)) is_n1) (- nt32 (u 1))))
          (decl (lptr-rw half) sb_dst (+ (?: (!= is_n1 (u 0)) sB1 sB0)
                                         (+ (* (shl kg (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
          (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn_safe) (call ulong nk64)) (ul 1152))))
          (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (decl (gptr-ro uchar) t0 (+ tptr (* (call ulong kp_lo) (ul 1152))))
          (decl uint2 v_cur  (ref (cast-ro uint2 t0) ltid))
          (decl half4 hd_cur (ref (cast-ro half4 (+ t0 (ul 1024))) hs4_idx))
          (for (decl uint kp kp_lo) (< kp kp_hi) (++ kp)
            (decl uint k0 (shl kp (int 6)))
            (if (< a_r (u ,BM))
              ((if (and (< a_r bm) (< (+ k0 a_c) K))
                 ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
                    (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong a_r) (call ulong K))) (+ k0 a_c))))))
                 ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))))
            (decl uint vx (field v_cur x))
            (decl uint vy (field v_cur y))
            (splice (emit-q4-gpu-unpack-ktrans-u2 L 'vx 'vy 'hd_cur 'sb_dst))
            (barrier)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 kp_hi)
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
          (decl ulong p_base (* (* (call ulong s) (call ulong B)) (call ulong N)))
          (for (decl uint i tid) (< i (* bm (u 64))) (+= i (u 256))
            (decl uint r   (shr i (int 6)))
            (decl uint c64 (bit-and i (u 63)))
            (if (< (+ n0_base c64) N)
              ((decl uint c32 (bit-and c64 (u 31)))
               (decl uint si  (+ (shl r (int 5)) c32))
               (decl float val (?: (>= c64 (u 32)) (ref sC1 si) (ref sC0 si)))
               (set! (ref P (+ p_base (+ (* (call ulong r) (call ulong N)) (call ulong (+ n0_base c64))))) val))))))))

(.def (SplitKReduceOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma
  feature-name: 'q4-gpu-native-mma
  tile-family: 'splitk-deterministic-reduce
  op-kind: 'reduce staged-weights: 0 dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_splitk_reduce"
  accum-prec: 'fp32-zero-ulp
  bm: 16 bn: 256 bk: 1 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 16
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_splitk_reduce_f32"
  .emit-ast:
    (lambda (L)
      ;; Deterministic ascending-split (`s = 0 .. S-1`) FP32 partial-sum reduction
      ;; with fused `add_y` and strided `y_col`/`y_stride` writeback (ZERO atomics).
      (tile-kernel-2d-tid L 'mg_splitk_reduce_f32
        ((ro float P 0) (rw float Y 1)
         (const uint N 2) (const uint B 3) (const uint S 4)
         (const uint y_ctrl 5) (const uint y_stride 6))
        (decl uint idx (+ (* (gid-x) (u 256)) tid))
        (decl uint tot (* B N))
        (if (>= idx tot) ((return)))
        (decl uint r (/ idx N))
        (decl uint c (- idx (* r N)))
        (decl ulong stride_s (* (call ulong B) (call ulong N)))
        (decl float acc (f 0.0))
        (for (decl uint s (u 0)) (< s S) (++ s)
          (+= acc (ref P (+ (* (call ulong s) stride_s) (call ulong idx)))))
        (decl uint add_y (bit-and y_ctrl (u 1)))
        (decl uint y_col (shr y_ctrl (int 1)))
        (decl uint y_str (?: (!= y_stride (u 0)) y_stride N))
        (decl ulong y_idx (+ (* (call ulong r) (call ulong y_str)) (call ulong (+ y_col c))))
        (set! (ref Y y_idx) (?: (!= add_y (u 0)) (+ (ref Y y_idx) acc) acc)))))

;; ---------------------------------------------------------------------------
;; 3. `256t` Dual-K `Q4_0_GPU` Register-Tile Linear `m1` (`mg_qmm_q4reg_dk_m1`)
;;    & LM-Head `m1` (`mg_lmhead_q4reg_dk_m1`, Lean Theorem 35):
;;    2 concurrent `128t` half-teams (`is_k1 = tid >> 7`) walk even/odd `kp` tiles
;;    with `kp + 2` software prefetch, zero K-loop barriers, disjoint `sRed[1024]`.
;; ---------------------------------------------------------------------------

(.def (Q4GpuRegDualKLinearOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-reg
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-dualk-reg-tile
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm"
  accum-prec: 'fp32-zero-ulp
  bm: 1 bn: 32 bk: 64 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 1
  sram-bytes: 4096 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_qmm_q4reg_dk_m1"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_qmm_q4reg_dk_m1
        ((ro uchar W_gpu 0) (ro float X 1) (rw float Y 2)
         (const uint N 3) (const uint K 4) (const uint B 5)
         (const uint y_ctrl 6) (const uint y_stride 7))
        (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32)))
        (if (or (>= n0 N) (== B (u 0))) ((return)))
        (decl uint nk64 (shr K (int 6)))
        (decl uint add_y (bit-and y_ctrl (u 1)))
        (decl uint y_col (shr y_ctrl (int 1)))
        (decl uint y_str (?: (!= y_stride (u 0)) y_stride N))
        (decl uint is_k1 (shr tid (int 7)))
        (decl uint ltid  (bit-and tid (u 127)))
        (decl uint nc4   (bit-and ltid (u 7)))
        (decl uint kg    (shr ltid (int 3)))
        (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
        (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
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
           (if (< (+ n0 tid) N)
             ((decl ulong idx (call ulong (+ y_col (+ n0 tid))))
              (set! (ref Y idx) (?: (!= add_y (u 0)) (+ (ref Y idx) s) s)))))))))

(.def (Q4GpuRegDualKLmHeadOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-reg
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-dualk-reg-tile
  op-kind: 'lm-head staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_lmhead"
  accum-prec: 'fp32-zero-ulp
  bm: 1 bn: 32 bk: 64 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 1
  sram-bytes: 4096 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_lmhead_q4reg_dk_m1"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_lmhead_q4reg_dk_m1
        ((ro uchar W_gpu 0) (ro float X 1) (rw float blk_val 2) (rw uint blk_idx 3)
         (const uint V 4) (const uint K 5) (const uint B 6)
         (const float softcap 7) (const uint n_blks 8))
        (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32)))
        (if (or (>= n0 V) (== B (u 0))) ((return)))
        (decl uint nk64 (shr K (int 6)))
        (decl uint is_k1 (shr tid (int 7)))
        (decl uint ltid  (bit-and tid (u 127)))
        (decl uint nc4   (bit-and ltid (u 7)))
        (decl uint kg    (shr ltid (int 3)))
        (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
        (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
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
           (if (> softcap (f 0.0)) ((set! s (* softcap (call tanh (call clamp (/ s softcap) (neg (f 20.0)) (f 20.0)))))))
           (decl float lv (?: (< (+ n0 tid) V) s (neg (f 1e+30))))
           (decl uint  li (+ n0 tid))
           (decl float gmax (warp-max lv))
           (decl uint  cand (?: (== lv gmax) li (u 4294967295)))
           (decl uint  win  (warp-min cand))
           (if (== tid (u 0))
             ((set! (ref blk_val tn) gmax)
              (set! (ref blk_idx tn) win))))))))

;; ---------------------------------------------------------------------------
;; 4. Single-Dispatch Dual-Matrix `256t` `Q4_0_GPU` Projection (`mg_qmm_q4gpu_dual_m8/m16`,
;;    Lean Theorem 36 + Quint Invariant 25):
;;    Fuses `(W0_gpu[N0,K], W1_gpu[N1,K])` + strided concat into ONE GPU launch
;;    (`gx = ceil(N0/64) + ceil(N1/64)`), preserving exact `0-ULP` K-tile reduction order.
;; ---------------------------------------------------------------------------

(.def (Q4GpuTileDualProjOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-notrans-dual-proj-mma
  op-kind: 'linear staged-weights: 2 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm_dual"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 64 bk: 64 bank-pad: 4 warps: 8 min-batch: 3 max-batch: 64
  operand-a-reuse: 8
  pso-name: (string-append "mg_qmm_q4gpu_dual_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM   (.@ self bm))
             (m16? (fx= BM 16))
             (nm   (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar W0_gpu 0) (ro uchar W1_gpu 1) (ro float X 2) (rw float Y 3)
           (const uint N0 4) (const uint N1 5) (const uint K 6) (const uint B 7))
          (decl uint gx  (gid-x))
          (decl uint gx0 (shr (+ N0 (u 63)) (int 6)))
          (decl uint gx1 (shr (+ N1 (u 63)) (int 6)))
          (decl uint b0  (* (gid-y) (u ,BM)))
          (if (or (>= gx (+ gx0 gx1)) (>= b0 B)) ((return)))
          (decl uint is_m1 (?: (>= gx gx0) (u 1) (u 0)))
          (decl uint lgx   (?: (!= is_m1 (u 0)) (- gx gx0) gx))
          (decl uint N_cur (?: (!= is_m1 (u 0)) N1 N0))
          (decl uint y_col (?: (!= is_m1 (u 0)) N0 (u 0)))
          (decl uint y_str (+ N0 N1))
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
          (decl (gptr-ro uchar) W_cur (?: (!= is_m1 (u 0)) W1_gpu W0_gpu))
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
               (decl ulong idx (+ (* (call ulong (+ b0 r)) (call ulong y_str)) (call ulong (+ y_col (+ n0_base c64)))))
               (set! (ref Y idx) val))))))))

;; ---------------------------------------------------------------------------
;; 5. Law 15 Fused `B=1` `RMSNorm + Q4_0_GPU` Dual-Stream GLU (`mg_rmsnorm_glu_q4reg_ds_m1`,
;;    Lean Theorem `BR-2a`, `4 KiB` SRAM, literal `0-ULP` matching `mg_rmsnorm_b + mg_glu_q4reg_m1`):
;;    Eliminates 32 pre-GLU `RMSNorm` dispatches on `OpenJEV-4B` & 30 on `Gemma-4-26B`!
;; ---------------------------------------------------------------------------

(.def (Q4GpuRegRmsNormGluM1Op. self [TileOpBase.])
  op-family: 'q4-gpu-native-reg
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-rmsnorm-glu-m1
  op-kind: 'gated-linear-unit staged-weights: 2 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_rmsnorm_glu"
  accum-prec: 'fp32-zero-ulp
  bm: 1 bn: 32 bk: 64 bank-pad: 0 warps: 8 min-batch: 1 max-batch: 1
  sram-bytes: 4096 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_rmsnorm_glu_q4reg_ds_m1"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_rmsnorm_glu_q4reg_ds_m1
        ((ro uchar Wg_gpu 0) (ro uchar Wu_gpu 1) (ro float X 2) (ro float W_norm 3) (rw float Y 4)
         (const uint N 5) (const uint K 6) (const uint B 7) (const uint act_kind 8) (const float eps 9))
        (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32)))
        (if (or (>= n0 N) (== B (u 0))) ((return)))
        (local-array float sRed 1024)
        ;; Exact 256t `float4` `fma` + `simd_sum` RMSNorm inverse scale (`0-ULP` = `mg_rmsnorm_b`).
        (decl uint n4 (shr K (int 2)))
        (decl float4 s4 (call float4 (f 0.0)))
        (for (decl uint i tid) (< i n4) (+= i (u 256))
          (decl float4 xv4 (ld-ro float4 (+ X (shl i (int 2)))))
          (set! s4 (fma xv4 xv4 s4)))
        (decl float s (warp-sum (+ (+ (field s4 x) (field s4 y)) (+ (field s4 z) (field s4 w)))))
        (if (== (bit-and tid (u 31)) (u 0)) ((set! (ref sRed (shr tid (int 5))) s)))
        (barrier)
        (if (< tid (u 32))
          ((decl float wv (?: (< tid (u 8)) (ref sRed tid) (f 0.0)))
           (decl float tot (warp-sum wv))
           (if (== tid (u 0)) ((set! (ref sRed (u 0)) (call rsqrt (+ (/ tot (call float K)) eps)))))))
        (barrier)
        (decl float inv (ref sRed (u 0)))
        (barrier)
        ;; Exact `256t` Parallel Dual-Stream `Wg`+`Wu` K-major `Q4_0_GPU` loop (`kp+1` prefetch).
        (decl uint nk64 (shr K (int 6)))
        (decl uint is_u (shr tid (int 7))) (decl uint ltid (bit-and tid (u 127)))
        (decl uint nc4 (bit-and ltid (u 7))) (decl uint kg (shr ltid (int 3)))
        (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
        (decl (gptr-ro uchar) w_cur (?: (!= is_u (u 0)) Wu_gpu Wg_gpu))
        (decl (gptr-ro uchar) tptr (+ w_cur (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
        (decl half2 h1032 (call half2 (f16-lit 1032.0)))
        (decl uint2 v_cur  (ref (cast-ro uint2 tptr) ltid))
        (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
        (decl float4 a0 (call float4 (f 0.0)))
        (decl (gptr-ro float) xp (+ X (shl kg (int 2))))
        (decl (gptr-ro float) wp (+ W_norm (shl kg (int 2))))
        (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
          (decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
          (decl half4 hd hd_cur)
          (decl uint kp1 (+ kp (u 1)))
          (if (< kp1 nk64)
            ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
             (set! v_cur  (ref (cast-ro uint2 tnx) ltid))
             (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
          (splice (emit-q4-gpu-unpack-ktrans-reg4 L 'vx 'vy 'hd "w"))
          (decl uint k0 (shl kp (int 6)))
          (decl float4 x_raw (ld-ro float4 (+ xp k0)))
          (decl float4 w_raw (ld-ro float4 (+ wp k0)))
          (decl float4 xv (* (* x_raw inv) w_raw))
          (+= a0 (+ (+ (* w0 (field xv x)) (* w1 (field xv y)))
                    (+ (* w2 (field xv z)) (* w3 (field xv w))))))
        (decl uint r_off (+ (shl is_u (int 9)) (+ (shl kg (int 5)) (shl nc4 (int 2)))))
        (st-local float4 (+ sRed r_off) a0)
        (barrier)
        (if (< tid (u 32))
          ((decl float sgv (f 0.0)) (decl float suv (f 0.0))
           (pragma-unroll)
           (for (decl uint j (u 0)) (< j (u 16)) (++ j)
             (+= sgv (ref sRed (+ (shl j (int 5)) tid)))
             (+= suv (ref sRed (+ (u 512) (+ (shl j (int 5)) tid)))))
           (if (< (+ n0 tid) N)
             ((set! (ref Y (call ulong (+ n0 tid))) (* (call mg_act sgv act_kind) suv)))))))))

;; Warp-Autonomous K-Split AMX `Q4_0_GPU` Split-K Linear (`128t`, `BN=32`, `BM=8`,
;; `5.75 KiB` SRAM, ZERO cross-warp K-loop barriers via portable `(warp-barrier)`).
(.def (Q4GpuWksSplitKLinearOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-warp-ksplit-splitk-mma
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm_wks_sk"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 4 warps: 4 min-batch: 3 max-batch: 8
  operand-a-reuse: 4
  pso-name: "mg_qmm_q4gpu_wks_sk_m8"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_qmm_q4gpu_wks_sk_m8
        ((ro uchar W_gpu 0) (ro float X 1) (rw float P 2)
         (const uint N 3) (const uint K 4) (const uint B 5) (const uint S 6))
        (decl uint tn (gid-x))
        (decl uint s  (gid-y))
        (decl uint n0 (* tn (u 32)))
        (if (or (>= n0 N) (>= s S) (== B (u 0))) ((return)))
        (decl uint bm (call min (u 8) B))
        (decl uint nk64 (shr K (int 6)))
        (decl uint kp_lo (/ (* s nk64) S))
        (decl uint kp_hi (/ (* (+ s (u 1)) nk64) S))
        (if (>= kp_lo kp_hi) ((return)))
        (local-array half sA 640)
        (local-array half sB 2304)
        (mma-acc-typed #f c0) (mma-acc-typed #f c1)
        (mma-acc-typed #f c2) (mma-acc-typed #f c3)
        (decl (lptr-rw half) sA_w (+ sA (* sg (u 160))))
        (decl (lptr-rw half) sB_w (+ sB (* sg (u 576))))
        (decl uint nc4  (bit-and lane (u 7)))
        (decl uint kg_l (shr lane (int 3)))
        (decl uint a_r  (shr lane (int 2)))
        (decl uint a_c  (shl (bit-and lane (u 3)) (int 2)))
        (decl uint k_sg (shl sg (int 4)))
        (decl (lptr-rw half) sa_dst (+ sA_w (+ (* a_r (u 20)) a_c)))
        (decl (lptr-rw half) sb_dst (+ sB_w (+ (* (shl kg_l (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
        (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
        (decl uint hs4_idx (bit-or (shl (shr sg (int 1)) (int 3)) nc4))
        (decl half2 h1032 (call half2 (f16-lit 1032.0)))
        (decl (gptr-ro uchar) t0 (+ tptr (* (call ulong kp_lo) (ul 1152))))
        (decl uint2 v_cur  (ref (cast-ro uint2 t0) tid))
        (decl half4 hd_cur (ref (cast-ro half4 (+ t0 (ul 1024))) hs4_idx))
        (decl (gptr-ro float) x_row (+ X (* (call ulong (call min a_r (- bm (u 1)))) (call ulong K))))
        (for (decl uint kp kp_lo) (< kp kp_hi) (++ kp)
          (decl uint k0 (+ (shl kp (int 6)) k_sg))
          (if (and (< a_r bm) (< (+ k0 a_c) K))
            ((st-local half4 sa_dst (f32x4->f16x4 (ld-ro float4 (+ x_row (+ k0 a_c))))))
            ((st-local half4 sa_dst (call half4 (f16-lit 0.0)))))
          (decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
          (splice (emit-q4-gpu-unpack-ktrans-u2 L 'vx 'vy 'hd_cur 'sb_dst))
          (warp-barrier)
          (decl uint kp1 (+ kp (u 1)))
          (if (< kp1 kp_hi)
            ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
             (set! v_cur  (ref (cast-ro uint2 tnx) tid))
             (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
          (pragma-unroll)
          (for (decl uint kk (u 0)) (< kk (u 16)) (+= kk (u 8))
            (mma-frag ma)  (mma-load ma sA_w 20 kk (u 0) #f)
            (mma-frag mb0) (mma-load mb0 sB_w +q4gpu-sb-stride+ (u 0)  kk #f) (mma-mulacc c0 ma mb0)
            (mma-frag mb1) (mma-load mb1 sB_w +q4gpu-sb-stride+ (u 8)  kk #f) (mma-mulacc c1 ma mb1)
            (mma-frag mb2) (mma-load mb2 sB_w +q4gpu-sb-stride+ (u 16) kk #f) (mma-mulacc c2 ma mb2)
            (mma-frag mb3) (mma-load mb3 sB_w +q4gpu-sb-stride+ (u 24) kk #f) (mma-mulacc c3 ma mb3))
          (warp-barrier))
        ;; Full TG barrier required before aliasing `sB` (`576h/warp`) as `sC` (`256f/warp`)
        ;; so no fast warp overwrites a lagging warp's `sB_w` during its final K-tile.
        (barrier)
        (decl (lptr-rw float) sC (lcast float sB))
        (decl (lptr-rw float) sC_w (+ sC (* sg (u 256))))
        (mma-store c0 sC_w 32 (u 0)  (u 0))
        (mma-store c1 sC_w 32 (u 8)  (u 0))
        (mma-store c2 sC_w 32 (u 16) (u 0))
        (mma-store c3 sC_w 32 (u 24) (u 0))
        (barrier)
        (decl ulong p_base (* (* (call ulong s) (call ulong B)) (call ulong N)))
        (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 128))
          (decl uint r (shr i (int 5))) (decl uint c (bit-and i (u 31)))
          (if (< (+ n0 c) N)
            ((decl float val (+ (+ (ref sC i) (ref sC (+ i (u 256))))
                                (+ (ref sC (+ i (u 512))) (ref sC (+ i (u 768))))))
             (set! (ref P (+ p_base (+ (* (call ulong r) (call ulong N)) (call ulong (+ n0 c))))) val)))))))

;; Warp-Autonomous K-Split AMX `Q4_0_GPU` Split-K Linear `BM=16` (`256t` = `4` K-slices x `2` N-halves,
;; `BN=32`, `BM=16`, `4` live FP32 MMAs/warp -> ZERO register spill, `13.0 KiB` SRAM,
;; ZERO cross-warp K-loop barriers via portable `(warp-barrier)`).
(.def (Q4GpuWksSplitKLinearM16Op. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-warp-ksplit-splitk-mma
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm_wks_sk"
  accum-prec: 'fp32-zero-ulp
  bm: 16 bn: 32 bk: 64 bank-pad: 4 warps: 8 min-batch: 9 max-batch: 16
  operand-a-reuse: 4
  pso-name: "mg_qmm_q4gpu_wks_sk_m16"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_qmm_q4gpu_wks_sk_m16
        ((ro uchar W_gpu 0) (ro float X 1) (rw float P 2)
         (const uint N 3) (const uint K 4) (const uint B 5) (const uint S 6))
        (decl uint tn (gid-x))
        (decl uint s  (gid-y))
        (decl uint n0 (* tn (u 32)))
        (if (or (>= n0 N) (>= s S) (== B (u 0))) ((return)))
        (decl uint bm (call min (u 16) B))
        (decl uint nk64 (shr K (int 6)))
        (decl uint kp_lo (/ (* s nk64) S))
        (decl uint kp_hi (/ (* (+ s (u 1)) nk64) S))
        (if (>= kp_lo kp_hi) ((return)))
        (local-array half sA 2560)
        (local-array half sB 4096)
        (mma-acc-typed #f c00) (mma-acc-typed #f c01)
        (mma-acc-typed #f c10) (mma-acc-typed #f c11)
        (decl uint sg_k (bit-and sg (u 3)))
        (decl uint nh   (shr sg (int 2)))
        (decl (lptr-rw half) sA_w (+ sA (* sg (u 320))))
        (decl (lptr-rw half) sB_w (+ sB (* sg (u 320))))
        (decl uint a_r0 (shr lane (int 2)))
        (decl uint a_r1 (+ a_r0 (u 8)))
        (decl uint a_c  (shl (bit-and lane (u 3)) (int 2)))
        (decl uint k_sg (shl sg_k (int 4)))
        (decl (lptr-rw half) sa_dst0 (+ sA_w (+ (* a_r0 (u 20)) a_c)))
        (decl (lptr-rw half) sa_dst1 (+ sA_w (+ (* a_r1 (u 20)) a_c)))
        (decl uint kg_l  (shr lane (int 2)))
        (decl uint nc4_l (bit-and lane (u 3)))
        (decl uint nc4   (bit-or (shl nh (int 2)) nc4_l))
        (decl uint w_idx (bit-or (shl (bit-or (shl sg_k (int 2)) kg_l) (int 3)) nc4))
        (decl (lptr-rw half) sb_dst (+ sB_w (+ (* (shl kg_l (int 2)) (u 20)) (shl nc4_l (int 2)))))
        (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
        (decl uint hs4_idx (bit-or (shl (shr sg_k (int 1)) (int 3)) nc4))
        (decl half2 h1032 (call half2 (f16-lit 1032.0)))
        (decl (gptr-ro uchar) t0 (+ tptr (* (call ulong kp_lo) (ul 1152))))
        (decl uint2 v_cur  (?: (< lane (u 16)) (ref (cast-ro uint2 t0) w_idx) (call uint2 (u 0) (u 0))))
        (decl half4 hd_cur (?: (< lane (u 16)) (ref (cast-ro half4 (+ t0 (ul 1024))) hs4_idx) (call half4 (f16-lit 0.0))))
        (decl (gptr-ro float) x_r0 (+ X (* (call ulong (call min a_r0 (- bm (u 1)))) (call ulong K))))
        (decl (gptr-ro float) x_r1 (+ X (* (call ulong (call min a_r1 (- bm (u 1)))) (call ulong K))))
        (for (decl uint kp kp_lo) (< kp kp_hi) (++ kp)
          (decl uint k0 (+ (shl kp (int 6)) k_sg))
          (if (and (< a_r0 bm) (< (+ k0 a_c) K))
            ((st-local half4 sa_dst0 (f32x4->f16x4 (ld-ro float4 (+ x_r0 (+ k0 a_c))))))
            ((st-local half4 sa_dst0 (call half4 (f16-lit 0.0)))))
          (if (and (< a_r1 bm) (< (+ k0 a_c) K))
            ((st-local half4 sa_dst1 (f32x4->f16x4 (ld-ro float4 (+ x_r1 (+ k0 a_c))))))
            ((st-local half4 sa_dst1 (call half4 (f16-lit 0.0)))))
          (if (< lane (u 16))
            ((decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
             (splice (emit-q4-gpu-unpack-ktrans-u2-stride L 'vx 'vy 'hd_cur 'sb_dst 20))))
          (warp-barrier)
          (decl uint kp1 (+ kp (u 1)))
          (if (and (< lane (u 16)) (< kp1 kp_hi))
            ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
             (set! v_cur  (ref (cast-ro uint2 tnx) w_idx))
             (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
          (pragma-unroll)
          (for (decl uint kk (u 0)) (< kk (u 16)) (+= kk (u 8))
            (mma-frag ma0) (mma-load ma0 sA_w 20 kk (u 0) #f)
            (mma-frag ma1) (mma-load ma1 sA_w 20 kk (u 8) #f)
            (mma-frag mb0) (mma-load mb0 sB_w 20 (u 0) kk #f)
            (mma-frag mb1) (mma-load mb1 sB_w 20 (u 8) kk #f)
            (mma-mulacc c00 ma0 mb0)
            (mma-mulacc c01 ma0 mb1)
            (mma-mulacc c10 ma1 mb0)
            (mma-mulacc c11 ma1 mb1))
          (warp-barrier))
        ;; Full TG barrier required before aliasing `sB` (`4096h = 8192B`) as `sC` (`2048f = 8192B`).
        (barrier)
        (decl (lptr-rw float) sC (lcast float sB))
        (decl (lptr-rw float) sC_k (+ sC (* sg_k (u 512))))
        (decl uint n_off (shl nh (int 4)))
        (mma-store c00 sC_k 32 n_off (u 0))
        (mma-store c01 sC_k 32 (+ n_off (u 8)) (u 0))
        (mma-store c10 sC_k 32 n_off (u 8))
        (mma-store c11 sC_k 32 (+ n_off (u 8)) (u 8))
        (barrier)
        (decl ulong p_base (* (* (call ulong s) (call ulong B)) (call ulong N)))
        (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 256))
          (decl uint r (shr i (int 5))) (decl uint c (bit-and i (u 31)))
          (if (< (+ n0 c) N)
            ((decl float val (+ (+ (ref sC i) (ref sC (+ i (u 512))))
                                (+ (ref sC (+ i (u 1024))) (ref sC (+ i (u 1536))))))
             (set! (ref P (+ p_base (+ (* (call ulong r) (call ulong N)) (call ulong (+ n0 c))))) val)))))))

(def +q4-gpu-splitk-op-catalog+
  (list
    (.cc Q4GpuSplitKLinearOp. bm: 8  min-batch: 3 max-batch: 8)
    (.cc Q4GpuSplitKLinearOp. bm: 16 min-batch: 9 max-batch: 16)
    Q4GpuWksSplitKLinearOp.
    Q4GpuWksSplitKLinearM16Op.
    SplitKReduceOp.
    Q4GpuRegDualKLinearOp.
    Q4GpuRegDualKLmHeadOp.
    Q4GpuRegRmsNormGluM1Op.
    (.cc Q4GpuTileDualProjOp. bm: 8  min-batch: 3 max-batch: 8)
    (.cc Q4GpuTileDualProjOp. bm: 16 min-batch: 9 max-batch: 64)))

(def (emit-split-k-quant-tiles-ast (L MetalTileLowering.))
  (map (lambda (op) ((.@ op .emit-ast) L)) +q4-gpu-splitk-op-catalog+))
