;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Warp-Autonomous K-Split (`0` K-Loop TG Barriers) &
;;; Certificate-Gated Dual-Rate FP16-Accumulator (`6.8 TFLOPS`) `Q4_0_GPU` + `Q4_0` MoE
;;; Matrix-Engine Tiles (`kernel/tile-pipeline/features/graph-ast/q4gpu-wks-and-dualrate-amx-tiles.ss`).
;;;
;;; Hardware Roofline & Occupancy Guarantees (`HardwareRooflineAndShannonBreakthroughLaw.lean`):
;;;   - `Q4GpuWksMultiProjOp.` (`mg_qmm_q4gpu_wks_multi3_m8{,_f16}`, `128t`, `5,888 B <= 8 KiB`):
;;;     Zero full-TG K-loop barriers (`(warp-barrier)` only), `4` independent accumulators
;;;     eliminating 4-cycle AMX latency stalls on 3-way `Q+K+V` (`5` TGs/core).
;;;   - `Q4GpuWksGluOp.` (`mg_glu_q4gpu_wks_m8{,_f16}`, `256t`, `11,776 B <= 12 KiB`):
;;;     Zero full-TG K-loop barriers (`4` K-slices x `2` `{Gate, Up}`, warp-private `sA_w`/`sBg`/`sBu`,
;;;     `4` independent accumulators per stream).
;;;   - `Q4GpuWksSplitKF16Op.` (`mg_qmm_q4gpu_wks_sk_m8_f16`, `128t`, `5,888 B`).
;;;   - `Q4GpuDualRateM16Ops` (`mg_qmm_q4gpu_{multi3_,sk_,}m16_f16`, `mg_glu_q4gpu_m16_f16`,
;;;     `<= 11,392 B <= 12 KiB`, `6.8 TFLOPS` FP16 AMX, strictly gated by `BoundedKlCert.` + `B >= 5`).
;;;   - `MoeKMajorV16Q40F16Ops` (`mg_moe_{gu,down}_ind_hot_kmajor_pf_w{8,4}_v16_f16_q4_0`,
;;;     `<= 11,392 B <= 12 KiB`, double-buffered 1-barrier `sA` on `cnt <= 8`, `6.8 TFLOPS` FP16 AMX).
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .cc .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/gpu-quant-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-q4k-tiles
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/kmajor-prefetch-moe-tiles)

(export
  Q4GpuWksMultiProjOp.
  Q4GpuWksGluOp.
  Q4GpuWksSplitKF16Op.
  Q4GpuMulti3M16F16Op.
  Q4GpuLinearM16F16Op.
  Q4GpuSplitKM16F16Op.
  Q4GpuGluM16F16Op.
  +q4gpu-wks-and-dualrate-op-catalog+
  emit-q4gpu-wks-and-dualrate-amx-tiles-ast)

;; ---------------------------------------------------------------------------
;; 1. Warp-Autonomous K-Split 3-Way / 2-Way `Q4_0_GPU` Multi-Projection (`BM=8`)
;;    `128t`, `BN=32`, `5,888 B <= 8 KiB` SRAM, `0` K-loop full-TG barriers, `4` accs.
;; ---------------------------------------------------------------------------

(def (%emit-q4gpu-wks-multi3-m8 L f16?)
  (let ((nm (if f16? 'mg_qmm_q4gpu_wks_multi3_m8_f16 'mg_qmm_q4gpu_wks_multi3_m8)))
    (tile-kernel-2d-tid L nm
      ((ro uchar W0_gpu 0) (ro uchar W1_gpu 1) (ro uchar W2_gpu 2)
       (ro float X 3)
       (rw float Y0 4) (rw float Y1 5) (rw float Y2 6)
       (const uint N0 7) (const uint N1 8) (const uint N2 9)
       (const uint K 10) (const uint B 11))
      (decl uint gx  (gid-x))
      (decl uint gx0 (shr (+ N0 (u 31)) (int 5)))
      (decl uint gx1 (shr (+ N1 (u 31)) (int 5)))
      (decl uint gx2 (?: (> N2 (u 0)) (shr (+ N2 (u 31)) (int 5)) (u 0)))
      (decl uint b0  (* (gid-y) (u 8)))
      (if (or (>= gx (+ (+ gx0 gx1) gx2)) (>= b0 B)) ((return)))
      (decl uint m_idx (?: (< gx gx0) (u 0) (?: (< gx (+ gx0 gx1)) (u 1) (u 2))))
      (decl uint tn    (?: (== m_idx (u 0)) gx (?: (== m_idx (u 1)) (- gx gx0) (- gx (+ gx0 gx1)))))
      (decl uint N_cur (?: (== m_idx (u 0)) N0 (?: (== m_idx (u 1)) N1 N2)))
      (decl uint n0    (* tn (u 32)))
      (if (>= n0 N_cur) ((return)))
      (decl uint bm   (call min (u 8) (- B b0)))
      (decl uint nk64 (shr K (int 6)))
      (local-array half sA 640)
      (local-array half sB 2304)
      (mma-acc-typed f16? c0) (mma-acc-typed f16? c1)
      (mma-acc-typed f16? c2) (mma-acc-typed f16? c3)
      (decl (lptr-rw half) sA_w (+ sA (* sg (u 160))))
      (decl (lptr-rw half) sB_w (+ sB (* sg (u 576))))
      (decl uint nc4  (bit-and lane (u 7)))
      (decl uint kg_l (shr lane (int 3)))
      (decl uint a_r  (shr lane (int 2)))
      (decl uint a_c  (shl (bit-and lane (u 3)) (int 2)))
      (decl uint k_sg (shl sg (int 4)))
      (decl (lptr-rw half) sa_dst (+ sA_w (+ (* a_r (u 20)) a_c)))
      (decl (lptr-rw half) sb_dst (+ sB_w (+ (* (shl kg_l (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
      (decl (gptr-ro uchar) W_cur (?: (== m_idx (u 0)) W0_gpu (?: (== m_idx (u 1)) W1_gpu W2_gpu)))
      (decl (gptr-rw float) Y_cur (?: (== m_idx (u 0)) Y0 (?: (== m_idx (u 1)) Y1 Y2)))
      (decl (gptr-ro uchar) tptr (+ W_cur (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
      (decl uint hs4_idx (bit-or (shl (shr sg (int 1)) (int 3)) nc4))
      (decl half2 h1032 (call half2 (f16-lit 1032.0)))
      (decl uint2 v_cur  (ref (cast-ro uint2 tptr) tid))
      (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
      (decl (gptr-ro float) x_row (+ X (* (call ulong (+ b0 (call min a_r (- bm (u 1))))) (call ulong K))))
      (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
        (decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
        (decl half4 hd hd_cur)
        (decl uint kp1 (+ kp (u 1)))
        (if (< kp1 nk64)
          ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
           (set! v_cur  (ref (cast-ro uint2 tnx) tid))
           (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
        (decl uint k0 (+ (shl kp (int 6)) k_sg))
        (if (and (< a_r bm) (< (+ k0 a_c) K))
          ((st-local half4 sa_dst (f32x4->f16x4 (ld-ro float4 (+ x_row (+ k0 a_c))))))
          ((st-local half4 sa_dst (call half4 (f16-lit 0.0)))))
        (splice (emit-q4-gpu-unpack-ktrans-u2 L 'vx 'vy 'hd 'sb_dst))
        (warp-barrier)
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 16)) (+= kk (u 8))
          (mma-frag ma)  (mma-load ma sA_w 20 kk (u 0) #f)
          (mma-frag mb0) (mma-load mb0 sB_w +q4gpu-sb-stride+ (u 0)  kk #f) (mma-mulacc c0 ma mb0)
          (mma-frag mb1) (mma-load mb1 sB_w +q4gpu-sb-stride+ (u 8)  kk #f) (mma-mulacc c1 ma mb1)
          (mma-frag mb2) (mma-load mb2 sB_w +q4gpu-sb-stride+ (u 16) kk #f) (mma-mulacc c2 ma mb2)
          (mma-frag mb3) (mma-load mb3 sB_w +q4gpu-sb-stride+ (u 24) kk #f) (mma-mulacc c3 ma mb3))
        (warp-barrier))
      (barrier)
      (if-compile f16?
        ((decl (lptr-rw half) sC_w (+ sB (* sg (u 256))))
         (mma-store c0 sC_w 32 (u 0)  (u 0))
         (mma-store c1 sC_w 32 (u 8)  (u 0))
         (mma-store c2 sC_w 32 (u 16) (u 0))
         (mma-store c3 sC_w 32 (u 24) (u 0))
         (barrier)
         (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 128))
           (decl uint r (shr i (int 5))) (decl uint c (bit-and i (u 31)))
           (if (< (+ n0 c) N_cur)
             ((decl float val (+ (+ (f16->f32 (ref sB i)) (f16->f32 (ref sB (+ i (u 256)))))
                                 (+ (f16->f32 (ref sB (+ i (u 512)))) (f16->f32 (ref sB (+ i (u 768)))))))
              (set! (ref Y_cur (+ (* (call ulong (+ b0 r)) (call ulong N_cur)) (call ulong (+ n0 c)))) val)))))
        ((decl (lptr-rw float) sC (lcast float sB))
         (decl (lptr-rw float) sC_w (+ sC (* sg (u 256))))
         (mma-store c0 sC_w 32 (u 0)  (u 0))
         (mma-store c1 sC_w 32 (u 8)  (u 0))
         (mma-store c2 sC_w 32 (u 16) (u 0))
         (mma-store c3 sC_w 32 (u 24) (u 0))
         (barrier)
         (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 128))
           (decl uint r (shr i (int 5))) (decl uint c (bit-and i (u 31)))
           (if (< (+ n0 c) N_cur)
             ((decl float val (+ (+ (ref sC i) (ref sC (+ i (u 256))))
                                 (+ (ref sC (+ i (u 512))) (ref sC (+ i (u 768))))))
              (set! (ref Y_cur (+ (* (call ulong (+ b0 r)) (call ulong N_cur)) (call ulong (+ n0 c)))) val)))))))))

(.def (Q4GpuWksMultiProjOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-warp-ksplit-multi3-mma
  op-kind: 'linear staged-weights: 3 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm_wks_multi3"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 4 warps: 4 min-batch: 3 max-batch: 8
  operand-a-reuse: 4 sram-bytes: 5888
  pso-name: (if (eq? (.@ self accum-prec) 'fp16-high-throughput)
              "mg_qmm_q4gpu_wks_multi3_m8_f16"
              "mg_qmm_q4gpu_wks_multi3_m8")
  .emit-ast: (lambda (L) (%emit-q4gpu-wks-multi3-m8 L (eq? (.@ self accum-prec) 'fp16-high-throughput))))

;; ---------------------------------------------------------------------------
;; 2. Warp-Autonomous K-Split Dual-Stream `Q4_0_GPU` GLU (`BM=8`, `256t`)
;;    `11,776 B <= 12 KiB` SRAM, `0` K-loop full-TG barriers, `4` accs/stream.
;; ---------------------------------------------------------------------------

(def (%emit-q4gpu-wks-glu-m8 L f16?)
  (let ((nm (if f16? 'mg_glu_q4gpu_wks_m8_f16 'mg_glu_q4gpu_wks_m8)))
    (tile-kernel-2d-tid L nm
      ((ro uchar Wg_gpu 0) (ro uchar Wu_gpu 1) (ro float X 2) (rw float Y 3)
       (const uint N 4) (const uint K 5) (const uint B 6) (const uint act_kind 7))
      (decl uint tn (gid-x))
      (decl uint b0 (* (gid-y) (u 8)))
      (decl uint n0 (* tn (u 32)))
      (if (or (>= n0 N) (>= b0 B)) ((return)))
      (decl uint bm   (call min (u 8) (- B b0)))
      (decl uint nk64 (shr K (int 6)))
      (local-array half sA  1280)
      (local-array half sBg 2304)
      (local-array half sBu 2304)
      (mma-acc-typed f16? c0) (mma-acc-typed f16? c1)
      (mma-acc-typed f16? c2) (mma-acc-typed f16? c3)
      (decl uint is_up (shr sg (int 2)))
      (decl uint sg_k  (bit-and sg (u 3)))
      (decl uint ltid  (bit-and tid (u 127)))
      (decl (lptr-rw half) sA_w (+ sA (* sg (u 160))))
      (decl (lptr-rw half) sB_my (?: (== is_up (u 0)) sBg sBu))
      (decl (lptr-rw half) sB_w (+ sB_my (* sg_k (u 576))))
      (decl uint nc4  (bit-and lane (u 7)))
      (decl uint kg_l (shr lane (int 3)))
      (decl uint a_r  (shr lane (int 2)))
      (decl uint a_c  (shl (bit-and lane (u 3)) (int 2)))
      (decl uint k_sg (shl sg_k (int 4)))
      (decl (lptr-rw half) sa_dst (+ sA_w (+ (* a_r (u 20)) a_c)))
      (decl (lptr-rw half) sb_dst (+ sB_w (+ (* (shl kg_l (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
      (decl (gptr-ro uchar) W_cur (?: (== is_up (u 0)) Wg_gpu Wu_gpu))
      (decl (gptr-ro uchar) tptr (+ W_cur (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
      (decl uint hs4_idx (bit-or (shl (shr sg_k (int 1)) (int 3)) nc4))
      (decl half2 h1032 (call half2 (f16-lit 1032.0)))
      (decl uint2 v_cur  (ref (cast-ro uint2 tptr) ltid))
      (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
      (decl (gptr-ro float) x_row (+ X (* (call ulong (+ b0 (call min a_r (- bm (u 1))))) (call ulong K))))
      (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
        (decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
        (decl half4 hd hd_cur)
        (decl uint kp1 (+ kp (u 1)))
        (if (< kp1 nk64)
          ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
           (set! v_cur  (ref (cast-ro uint2 tnx) ltid))
           (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
        (decl uint k0 (+ (shl kp (int 6)) k_sg))
        (if (and (< a_r bm) (< (+ k0 a_c) K))
          ((st-local half4 sa_dst (f32x4->f16x4 (ld-ro float4 (+ x_row (+ k0 a_c))))))
          ((st-local half4 sa_dst (call half4 (f16-lit 0.0)))))
        (splice (emit-q4-gpu-unpack-ktrans-u2 L 'vx 'vy 'hd 'sb_dst))
        (warp-barrier)
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 16)) (+= kk (u 8))
          (mma-frag ma)  (mma-load ma sA_w 20 kk (u 0) #f)
          (mma-frag mb0) (mma-load mb0 sB_w +q4gpu-sb-stride+ (u 0)  kk #f) (mma-mulacc c0 ma mb0)
          (mma-frag mb1) (mma-load mb1 sB_w +q4gpu-sb-stride+ (u 8)  kk #f) (mma-mulacc c1 ma mb1)
          (mma-frag mb2) (mma-load mb2 sB_w +q4gpu-sb-stride+ (u 16) kk #f) (mma-mulacc c2 ma mb2)
          (mma-frag mb3) (mma-load mb3 sB_w +q4gpu-sb-stride+ (u 24) kk #f) (mma-mulacc c3 ma mb3))
        (warp-barrier))
      (barrier)
      (if-compile f16?
        ((decl (lptr-rw half) sC_w (+ sB_my (* sg_k (u 256))))
         (mma-store c0 sC_w 32 (u 0)  (u 0))
         (mma-store c1 sC_w 32 (u 8)  (u 0))
         (mma-store c2 sC_w 32 (u 16) (u 0))
         (mma-store c3 sC_w 32 (u 24) (u 0))
         (barrier)
         (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 256))
           (decl uint r (shr i (int 5))) (decl uint c (bit-and i (u 31)))
           (if (< (+ n0 c) N)
             ((decl float gv (+ (+ (f16->f32 (ref sBg i)) (f16->f32 (ref sBg (+ i (u 256)))))
                                (+ (f16->f32 (ref sBg (+ i (u 512)))) (f16->f32 (ref sBg (+ i (u 768)))))))
              (decl float uv (+ (+ (f16->f32 (ref sBu i)) (f16->f32 (ref sBu (+ i (u 256)))))
                                (+ (f16->f32 (ref sBu (+ i (u 512)))) (f16->f32 (ref sBu (+ i (u 768)))))))
              (set! (ref Y (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
                    (* (call mg_act gv act_kind) uv))))))
        ((decl (lptr-rw float) sCg (lcast float sBg))
         (decl (lptr-rw float) sCu (lcast float sBu))
         (decl (lptr-rw float) sC_w (+ (?: (== is_up (u 0)) sCg sCu) (* sg_k (u 256))))
         (mma-store c0 sC_w 32 (u 0)  (u 0))
         (mma-store c1 sC_w 32 (u 8)  (u 0))
         (mma-store c2 sC_w 32 (u 16) (u 0))
         (mma-store c3 sC_w 32 (u 24) (u 0))
         (barrier)
         (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 256))
           (decl uint r (shr i (int 5))) (decl uint c (bit-and i (u 31)))
           (if (< (+ n0 c) N)
             ((decl float gv (+ (+ (ref sCg i) (ref sCg (+ i (u 256))))
                                (+ (ref sCg (+ i (u 512))) (ref sCg (+ i (u 768))))))
              (decl float uv (+ (+ (ref sCu i) (ref sCu (+ i (u 256))))
                                (+ (ref sCu (+ i (u 512))) (ref sCu (+ i (u 768))))))
              (set! (ref Y (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
                    (* (call mg_act gv act_kind) uv))))))))))

(.def (Q4GpuWksGluOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-warp-ksplit-glu-mma
  op-kind: 'gated-linear-unit staged-weights: 2 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_glu_wks"
  accum-prec: 'fp32-zero-ulp
  bm: 8 bn: 32 bk: 64 bank-pad: 4 warps: 8 min-batch: 3 max-batch: 8
  operand-a-reuse: 4 sram-bytes: 11776
  pso-name: (if (eq? (.@ self accum-prec) 'fp16-high-throughput)
              "mg_glu_q4gpu_wks_m8_f16"
              "mg_glu_q4gpu_wks_m8")
  .emit-ast: (lambda (L) (%emit-q4gpu-wks-glu-m8 L (eq? (.@ self accum-prec) 'fp16-high-throughput))))

;; ---------------------------------------------------------------------------
;; 3. Certificate-Gated FP16-Accum `Q4_0_GPU` WKS Split-K (`BM=8`) & `BM=16`
;;    (`6.8 TFLOPS` Dual-Rate AMX, strictly `<= 11,392 B <= 12 KiB` SRAM!)
;; ---------------------------------------------------------------------------

(.def (Q4GpuWksSplitKF16Op. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-warp-ksplit-splitk-mma
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm_wks_sk"
  accum-prec: 'fp16-high-throughput
  bm: 8 bn: 32 bk: 64 bank-pad: 4 warps: 4 min-batch: 5 max-batch: 8
  operand-a-reuse: 4 sram-bytes: 5888
  pso-name: "mg_qmm_q4gpu_wks_sk_m8_f16"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_qmm_q4gpu_wks_sk_m8_f16
        ((ro uchar W_gpu 0) (ro float X 1) (rw float P 2)
         (const uint N 3) (const uint K 4) (const uint B 5) (const uint S 6))
        (decl uint tn (gid-x)) (decl uint s (gid-y)) (decl uint n0 (* tn (u 32)))
        (if (or (>= n0 N) (>= s S) (== B (u 0))) ((return)))
        (decl uint bm (call min (u 8) B)) (decl uint nk64 (shr K (int 6)))
        (decl uint kp_lo (/ (* s nk64) S)) (decl uint kp_hi (/ (* (+ s (u 1)) nk64) S))
        (if (>= kp_lo kp_hi) ((return)))
        (local-array half sA 640) (local-array half sB 2304)
        (mma-acc-typed #t c0) (mma-acc-typed #t c1) (mma-acc-typed #t c2) (mma-acc-typed #t c3)
        (decl (lptr-rw half) sA_w (+ sA (* sg (u 160))))
        (decl (lptr-rw half) sB_w (+ sB (* sg (u 576))))
        (decl uint nc4 (bit-and lane (u 7))) (decl uint kg_l (shr lane (int 3)))
        (decl uint a_r (shr lane (int 2))) (decl uint a_c (shl (bit-and lane (u 3)) (int 2)))
        (decl uint k_sg (shl sg (int 4)))
        (decl (lptr-rw half) sa_dst (+ sA_w (+ (* a_r (u 20)) a_c)))
        (decl (lptr-rw half) sb_dst (+ sB_w (+ (* (shl kg_l (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
        (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
        (decl uint hs4_idx (bit-or (shl (shr sg (int 1)) (int 3)) nc4))
        (decl half2 h1032 (call half2 (f16-lit 1032.0)))
        (decl (gptr-ro uchar) t0 (+ tptr (* (call ulong kp_lo) (ul 1152))))
        (decl uint2 v_cur (ref (cast-ro uint2 t0) tid))
        (decl half4 hd_cur (ref (cast-ro half4 (+ t0 (ul 1024))) hs4_idx))
        (decl (gptr-ro float) x_row (+ X (* (call ulong (call min a_r (- bm (u 1)))) (call ulong K))))
        (for (decl uint kp kp_lo) (< kp kp_hi) (++ kp)
          (decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
          (decl half4 hd hd_cur)
          (decl uint kp1 (+ kp (u 1)))
          (if (< kp1 kp_hi)
            ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
             (set! v_cur  (ref (cast-ro uint2 tnx) tid))
             (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
          (decl uint k0 (+ (shl kp (int 6)) k_sg))
          (if (and (< a_r bm) (< (+ k0 a_c) K))
            ((st-local half4 sa_dst (f32x4->f16x4 (ld-ro float4 (+ x_row (+ k0 a_c))))))
            ((st-local half4 sa_dst (call half4 (f16-lit 0.0)))))
          (splice (emit-q4-gpu-unpack-ktrans-u2 L 'vx 'vy 'hd 'sb_dst))
          (warp-barrier)
          (pragma-unroll)
          (for (decl uint kk (u 0)) (< kk (u 16)) (+= kk (u 8))
            (mma-frag ma)  (mma-load ma sA_w 20 kk (u 0) #f)
            (mma-frag mb0) (mma-load mb0 sB_w +q4gpu-sb-stride+ (u 0)  kk #f) (mma-mulacc c0 ma mb0)
            (mma-frag mb1) (mma-load mb1 sB_w +q4gpu-sb-stride+ (u 8)  kk #f) (mma-mulacc c1 ma mb1)
            (mma-frag mb2) (mma-load mb2 sB_w +q4gpu-sb-stride+ (u 16) kk #f) (mma-mulacc c2 ma mb2)
            (mma-frag mb3) (mma-load mb3 sB_w +q4gpu-sb-stride+ (u 24) kk #f) (mma-mulacc c3 ma mb3))
          (warp-barrier))
        (barrier)
        (decl (lptr-rw half) sC_w (+ sB (* sg (u 256))))
        (mma-store c0 sC_w 32 (u 0) (u 0)) (mma-store c1 sC_w 32 (u 8) (u 0))
        (mma-store c2 sC_w 32 (u 16) (u 0)) (mma-store c3 sC_w 32 (u 24) (u 0))
        (barrier)
        (decl ulong p_base (* (* (call ulong s) (call ulong B)) (call ulong N)))
        (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 128))
          (decl uint r (shr i (int 5))) (decl uint c (bit-and i (u 31)))
          (if (< (+ n0 c) N)
            ((decl float val (+ (+ (f16->f32 (ref sB i)) (f16->f32 (ref sB (+ i (u 256)))))
                                (+ (f16->f32 (ref sB (+ i (u 512)))) (f16->f32 (ref sB (+ i (u 768)))))))
             (set! (ref P (+ p_base (+ (* (call ulong r) (call ulong N)) (call ulong (+ n0 c))))) val)))))))

;; Shared `BM=16, BN=64, BK=64` FP16-accum K-loop body (`11,392 B <= 12 KiB` SRAM).
(def (%q4gpu-m16-f16-loop-body L kp-lo-expr kp-hi-expr x-row-expr)
  (tile-ir-stmts L
    (local-array half sA (* 16 +q4gpu-sa-stride+))
    (local-array half sB0 (* 64 +q4gpu-sb-stride+))
    (local-array half sB1 (* 64 +q4gpu-sb-stride+))
    (mma-acc-typed #t c0) (mma-acc-typed #t c1)
    (decl uint is_n1_sg (shr sg (int 2))) (decl uint sg_n (* (bit-and sg (u 3)) (u 8)))
    (decl uint is_n1 (shr tid (int 7))) (decl uint ltid (bit-and tid (u 127)))
    (decl uint a_r (shr tid (int 4))) (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
    (decl uint nc4 (bit-and ltid (u 7))) (decl uint kg (shr ltid (int 3)))
    (decl uint tn_safe (call min (+ (shl gx_loc (int 1)) is_n1) (- nt32 (u 1))))
    (decl (lptr-rw half) sb_dst (+ (?: (!= is_n1 (u 0)) sB1 sB0)
                                   (+ (* (shl kg (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
    (decl (gptr-ro uchar) tptr (+ W_cur (* (* (call ulong tn_safe) (call ulong nk64)) (ul 1152))))
    (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
    (decl half2 h1032 (call half2 (f16-lit 1032.0)))
    (decl (gptr-ro uchar) t0 (+ tptr (* (call ulong ,kp-lo-expr) (ul 1152))))
    (decl uint2 v_cur (ref (cast-ro uint2 t0) ltid))
    (decl half4 hd_cur (ref (cast-ro half4 (+ t0 (ul 1024))) hs4_idx))
    (for (decl uint kp ,kp-lo-expr) (< kp ,kp-hi-expr) (++ kp)
      (decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
      (decl half4 hd hd_cur)
      (decl uint kp1 (+ kp (u 1)))
      (if (< kp1 ,kp-hi-expr)
        ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
         (set! v_cur  (ref (cast-ro uint2 tnx) ltid))
         (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
      (decl uint k0 (shl kp (int 6)))
      (if (and (< a_r bm) (< (+ k0 a_c) K))
        ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
           (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong ,x-row-expr) (call ulong K))) (+ k0 a_c))))))
        ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
      (splice (emit-q4-gpu-unpack-ktrans-u2 L 'vx 'vy 'hd 'sb_dst))
      (barrier)
      (decl (lptr-rw half) sb_my (?: (!= is_n1_sg (u 0)) sB1 sB0))
      (pragma-unroll)
      (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
        (mma-frag mb)  (mma-load mb sb_my +q4gpu-sb-stride+ sg_n kk #f)
        (mma-frag ma0) (mma-load ma0 sA +q4gpu-sa-stride+ kk (u 0) #f) (mma-mulacc c0 ma0 mb)
        (mma-frag ma1) (mma-load ma1 sA +q4gpu-sa-stride+ kk (u 8) #f) (mma-mulacc c1 ma1 mb))
      (barrier))
    (if (== is_n1_sg (u 0))
      ((mma-store c0 sB0 32 sg_n (u 0)) (mma-store c1 sB0 32 sg_n (u 8)))
      ((mma-store c0 sB1 32 sg_n (u 0)) (mma-store c1 sB1 32 sg_n (u 8))))
    (barrier)))

(.def (Q4GpuMulti3M16F16Op. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-notrans-multi3-proj-mma
  op-kind: 'linear staged-weights: 3 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm_multi3"
  accum-prec: 'fp16-high-throughput
  bm: 16 bn: 64 bk: 64 bank-pad: 4 warps: 8 min-batch: 9 max-batch: 64
  operand-a-reuse: 8 sram-bytes: 11392
  pso-name: "mg_qmm_q4gpu_multi3_m16_f16"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_qmm_q4gpu_multi3_m16_f16
        ((ro uchar W0_gpu 0) (ro uchar W1_gpu 1) (ro uchar W2_gpu 2) (ro float X 3)
         (rw float Y0 4) (rw float Y1 5) (rw float Y2 6)
         (const uint N0 7) (const uint N1 8) (const uint N2 9) (const uint K 10) (const uint B 11))
        (decl uint gx (gid-x))
        (decl uint gx0 (shr (+ N0 (u 63)) (int 6)))
        (decl uint gx1 (shr (+ N1 (u 63)) (int 6)))
        (decl uint gx2 (?: (> N2 (u 0)) (shr (+ N2 (u 63)) (int 6)) (u 0)))
        (decl uint b0 (* (gid-y) (u 16)))
        (if (or (>= gx (+ (+ gx0 gx1) gx2)) (>= b0 B)) ((return)))
        (decl uint m_idx (?: (< gx gx0) (u 0) (?: (< gx (+ gx0 gx1)) (u 1) (u 2))))
        (decl uint gx_loc (?: (== m_idx (u 0)) gx (?: (== m_idx (u 1)) (- gx gx0) (- gx (+ gx0 gx1)))))
        (decl uint N_cur (?: (== m_idx (u 0)) N0 (?: (== m_idx (u 1)) N1 N2)))
        (decl uint n0_base (shl gx_loc (int 6)))
        (if (>= n0_base N_cur) ((return)))
        (decl uint bm (call min (u 16) (- B b0)))
        (decl uint nt32 (shr (+ N_cur (u 31)) (int 5))) (decl uint nk64 (shr K (int 6)))
        (decl (gptr-ro uchar) W_cur (?: (== m_idx (u 0)) W0_gpu (?: (== m_idx (u 1)) W1_gpu W2_gpu)))
        (decl (gptr-rw float) Y_cur (?: (== m_idx (u 0)) Y0 (?: (== m_idx (u 1)) Y1 Y2)))
        (splice (%q4gpu-m16-f16-loop-body L '(u 0) 'nk64 '(+ b0 a_r)))
        (for (decl uint i tid) (< i (* bm (u 64))) (+= i (u 256))
          (decl uint r (shr i (int 6))) (decl uint c64 (bit-and i (u 63)))
          (if (< (+ n0_base c64) N_cur)
            ((decl uint si (+ (shl r (int 5)) (bit-and c64 (u 31))))
             (decl float val (f16->f32 (?: (>= c64 (u 32)) (ref sB1 si) (ref sB0 si))))
             (set! (ref Y_cur (+ (* (call ulong (+ b0 r)) (call ulong N_cur)) (call ulong (+ n0_base c64)))) val)))))))

(.def (Q4GpuLinearM16F16Op. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-notrans-mma
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm"
  accum-prec: 'fp16-high-throughput
  bm: 16 bn: 64 bk: 64 bank-pad: 4 warps: 8 min-batch: 9 max-batch: 64
  operand-a-reuse: 8 sram-bytes: 11392
  pso-name: "mg_qmm_q4gpu_m16_f16"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_qmm_q4gpu_m16_f16
        ((ro uchar W_cur 0) (ro float X 1) (rw float Y 2)
         (const uint N 3) (const uint K 4) (const uint B 5) (const uint y_ctrl 6) (const uint y_stride 7))
        (decl uint gx_loc (gid-x)) (decl uint n0_base (shl gx_loc (int 6))) (decl uint b0 (* (gid-y) (u 16)))
        (if (or (>= n0_base N) (>= b0 B)) ((return)))
        (decl uint bm (call min (u 16) (- B b0)))
        (decl uint nt32 (shr (+ N (u 31)) (int 5))) (decl uint nk64 (shr K (int 6)))
        (decl uint add_y (bit-and y_ctrl (u 1))) (decl uint y_col (shr y_ctrl (int 1)))
        (decl uint y_str (?: (!= y_stride (u 0)) y_stride N))
        (splice (%q4gpu-m16-f16-loop-body L '(u 0) 'nk64 '(+ b0 a_r)))
        (for (decl uint i tid) (< i (* bm (u 64))) (+= i (u 256))
          (decl uint r (shr i (int 6))) (decl uint c64 (bit-and i (u 63)))
          (if (< (+ n0_base c64) N)
            ((decl uint si (+ (shl r (int 5)) (bit-and c64 (u 31))))
             (decl float val (f16->f32 (?: (>= c64 (u 32)) (ref sB1 si) (ref sB0 si))))
             (decl ulong idx (+ (* (call ulong (+ b0 r)) (call ulong y_str)) (call ulong (+ y_col (+ n0_base c64)))))
             (set! (ref Y idx) (?: (!= add_y (u 0)) (+ (ref Y idx) val) val))))))))

(.def (Q4GpuSplitKM16F16Op. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-notrans-splitk-mma
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm_sk"
  accum-prec: 'fp16-high-throughput
  bm: 16 bn: 64 bk: 64 bank-pad: 4 warps: 8 min-batch: 9 max-batch: 16
  operand-a-reuse: 2 sram-bytes: 11392
  pso-name: "mg_qmm_q4gpu_sk_m16_f16"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_qmm_q4gpu_sk_m16_f16
        ((ro uchar W_cur 0) (ro float X 1) (rw float P 2)
         (const uint N 3) (const uint K 4) (const uint B 5) (const uint S 6))
        (decl uint gx_loc (gid-x)) (decl uint s (gid-y)) (decl uint n0_base (shl gx_loc (int 6)))
        (if (or (>= n0_base N) (>= s S) (== B (u 0))) ((return)))
        (decl uint bm (call min (u 16) B))
        (decl uint nt32 (shr (+ N (u 31)) (int 5))) (decl uint nk64 (shr K (int 6)))
        (decl uint kp_lo (/ (* s nk64) S)) (decl uint kp_hi (/ (* (+ s (u 1)) nk64) S))
        (if (>= kp_lo kp_hi) ((return)))
        (splice (%q4gpu-m16-f16-loop-body L 'kp_lo 'kp_hi 'a_r))
        (decl ulong p_base (* (* (call ulong s) (call ulong B)) (call ulong N)))
        (for (decl uint i tid) (< i (* bm (u 64))) (+= i (u 256))
          (decl uint r (shr i (int 6))) (decl uint c64 (bit-and i (u 63)))
          (if (< (+ n0_base c64) N)
            ((decl uint si (+ (shl r (int 5)) (bit-and c64 (u 31))))
             (decl float val (f16->f32 (?: (>= c64 (u 32)) (ref sB1 si) (ref sB0 si))))
             (set! (ref P (+ p_base (+ (* (call ulong r) (call ulong N)) (call ulong (+ n0_base c64))))) val)))))))

(.def (Q4GpuGluM16F16Op. self [TileOpBase.])
  op-family: 'q4-gpu-native-mma feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-notrans-mma
  op-kind: 'gated-linear-unit staged-weights: 2 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_glu"
  accum-prec: 'fp16-high-throughput
  bm: 16 bn: 32 bk: 64 bank-pad: 4 warps: 8 min-batch: 9 max-batch: 64
  operand-a-reuse: 2 sram-bytes: 11392
  pso-name: "mg_glu_q4gpu_m16_f16"
  .emit-ast:
    (lambda (L)
      (tile-kernel-2d-tid L 'mg_glu_q4gpu_m16_f16
        ((ro uchar Wg_gpu 0) (ro uchar Wu_gpu 1) (ro float X 2) (rw float Y 3)
         (const uint N 4) (const uint K 5) (const uint B 6) (const uint act_kind 7))
        (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32))) (decl uint b0 (* (gid-y) (u 16)))
        (if (or (>= n0 N) (>= b0 B)) ((return)))
        (decl uint bm (call min (u 16) (- B b0))) (decl uint nk64 (shr K (int 6)))
        (local-array half sA  (* 16 +q4gpu-sa-stride+))
        (local-array half sBg (* 64 +q4gpu-sb-stride+)) (local-array half sBu (* 64 +q4gpu-sb-stride+))
        (mma-acc-typed #t c0) (mma-acc-typed #t c1)
        (decl uint is_up (shr tid (int 7))) (decl uint ltid (bit-and tid (u 127)))
        (decl uint a_r (shr tid (int 4))) (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
        (decl uint nc4 (bit-and ltid (u 7))) (decl uint kg (shr ltid (int 3)))
        (decl uint sg_up (shr sg (int 2))) (decl uint sg_n (* (bit-and sg (u 3)) (u 8)))
        (decl (lptr-rw half) sb_dst (+ (?: (== is_up (u 0)) sBg sBu)
                                       (+ (* (shl kg (int 2)) (u ,+q4gpu-sb-stride+)) (shl nc4 (int 2)))))
        (decl (gptr-ro uchar) W_cur (?: (== is_up (u 0)) Wg_gpu Wu_gpu))
        (decl (gptr-ro uchar) tptr (+ W_cur (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
        (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
        (decl half2 h1032 (call half2 (f16-lit 1032.0)))
        (decl uint2 v_cur (ref (cast-ro uint2 tptr) ltid))
        (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
        (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
          (decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
          (decl half4 hd hd_cur)
          (decl uint kp1 (+ kp (u 1)))
          (if (< kp1 nk64)
            ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
             (set! v_cur  (ref (cast-ro uint2 tnx) ltid))
             (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
          (decl uint k0 (shl kp (int 6)))
          (if (and (< a_r bm) (< (+ k0 a_c) K))
            ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c))
               (f32x4->f16x4 (ld-ro float4 (+ (+ X (* (call ulong (+ b0 a_r)) (call ulong K))) (+ k0 a_c))))))
            ((st-local half4 (+ sA (+ (* a_r (u ,+q4gpu-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
          (splice (emit-q4-gpu-unpack-ktrans-u2 L 'vx 'vy 'hd 'sb_dst))
          (barrier)
          (decl (lptr-rw half) sb_my (?: (== sg_up (u 0)) sBg sBu))
          (pragma-unroll)
          (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
            (mma-frag mb)  (mma-load mb sb_my +q4gpu-sb-stride+ sg_n kk #f)
            (mma-frag ma0) (mma-load ma0 sA +q4gpu-sa-stride+ kk (u 0) #f) (mma-mulacc c0 ma0 mb)
            (mma-frag ma1) (mma-load ma1 sA +q4gpu-sa-stride+ kk (u 8) #f) (mma-mulacc c1 ma1 mb))
          (barrier))
        (if (== sg_up (u 0))
          ((mma-store c0 sBg 32 sg_n (u 0)) (mma-store c1 sBg 32 sg_n (u 8)))
          ((mma-store c0 sBu 32 sg_n (u 0)) (mma-store c1 sBu 32 sg_n (u 8))))
        (barrier)
        (for (decl uint i tid) (< i (* bm (u 32))) (+= i (u 256))
          (decl uint r (shr i (int 5))) (decl uint c (bit-and i (u 31)))
          (if (< (+ n0 c) N)
            ((set! (ref Y (+ (* (call ulong (+ b0 r)) (call ulong N)) (call ulong (+ n0 c))))
                   (* (call mg_act (f16->f32 (ref sBg i)) act_kind) (f16->f32 (ref sBu i))))))))))

;; ---------------------------------------------------------------------------
;; 4. Certificate-Gated FP16-Accum `Q4_0` Hot-MoE `v16` Kernels (`<= 11,392 B`)
;; ---------------------------------------------------------------------------

(def (%emit-moe-gu-ind-hot-kmajor-pf-w8-v16-f16-q4-0 L)
  (let ((unpack
          (tile-ir-stmts L
            (splice (emit-q4-0-magic-kmajor-half L 'sb0 'sb1 'd0 'q40))
            (splice (emit-q4-0-magic-kmajor-half L 'sb2 'sb3 'd1 'q41))))
        (prefetch
          (tile-ir-stmts L
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl (gptr-ro uchar) bnx (+ wrow (* (call ulong kp1) (ul 36))))
               (set! d0  ,(.call L .ld-f16-raw 'bnx))
               (set! q40 ,(.call L .ld-packed-u16x2 '(+ (+ bnx (u 2)) sh)))
               (set! d1  ,(.call L .ld-f16-raw '(+ bnx (u 18))))
               (set! q41 ,(.call L .ld-packed-u16x2 '(+ (+ bnx (u 20)) sh))))))))
    (tile-kernel-2d-tid L 'mg_moe_gu_ind_hot_kmajor_pf_w8_v16_f16_q4_0
      ((ro ulong e2addr_gu 0) (ro uint coal_meta 1) (ro float x 2) (rw float moe_act 3)
       (const uint H 4) (const uint ff_e 5) (const uint K 6) (const uint act_kind 7))
      (decl uint n0 (* (gid-x) (u 32)))
      (if (>= n0 ff_e) ((return)))
      (decl uint g (gid-y)) (decl uint goff (+ (u 288) (* g (u 20))))
      (decl uint eid (ref coal_meta goff)) (decl uint cnt (ref coal_meta (+ goff (u 1))))
      (decl ulong addr (ref e2addr_gu eid))
      (if (or (== addr (ul 0)) (== cnt (u 0))) ((return)))
      (decl uint nk64 (shr H (int 6))) (decl ulong rb (* (call ulong nk64) (ul 36)))
      (decl (gptr-ro uchar) Wg (cast (gptr-ro uchar) addr))
      (decl (gptr-ro uchar) Wu (+ Wg (* (call ulong ff_e) rb)))
      (local-array half sA  (* 16 +kmajor-pf-sa-stride+))
      (local-array half sBg (* 64 +kmajor-pf-sb-stride+)) (local-array half sBu (* 64 +kmajor-pf-sb-stride+))
      (decl uint is_up (shr tid (int 7))) (decl uint t128 (bit-and tid (u 127)))
      (decl uint lr (shr t128 (int 2))) (decl uint wq (bit-and t128 (u 3))) (decl uint sh (shl wq (int 2)))
      (decl uint a_r (shr tid (int 4))) (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
      (decl uint sg_up (shr sg (int 2))) (decl uint sg_n (* (bit-and sg (u 3)) (u 8)))
      (decl uint tok_ar (?: (< a_r cnt) (/ (ref coal_meta (+ (+ goff (u 2)) a_r)) K) (u 0)))
      (decl uint row (call min (+ n0 lr) (- ff_e (u 1))))
      (decl (gptr-ro uchar) wptr (?: (== is_up (u 0)) Wg Wu))
      (decl (lptr-rw half) wdst (?: (== is_up (u 0)) sBg sBu))
      (decl (gptr-ro uchar) wrow (+ wptr (* (call ulong row) rb)))
      (decl (lptr-rw half) sb0 (+ wdst (+ (* sh (u ,+kmajor-pf-sb-stride+)) lr)))
      (decl (lptr-rw half) sb1 (+ sb0 (u 576))) (decl (lptr-rw half) sb2 (+ sb0 (u 1152))) (decl (lptr-rw half) sb3 (+ sb0 (u 1728)))
      (decl half2 h1032 (call half2 ,(.call L .f16-lit 1032.0)))
      (decl half d0 ,(.call L .ld-f16-raw 'wrow))
      (decl uint q40 ,(.call L .ld-packed-u16x2 '(+ (+ wrow (u 2)) sh)))
      (decl half d1 ,(.call L .ld-f16-raw '(+ wrow (u 18))))
      (decl uint q41 ,(.call L .ld-packed-u16x2 '(+ (+ wrow (u 20)) sh)))
      (decl (gptr-ro float) x_ar (+ x (* (call ulong tok_ar) (call ulong H))))
      (decl (lptr-rw half) sb_my (?: (== sg_up (u 0)) sBg sBu))
      (if (<= cnt (u 8))
        ((mma-acc-typed #t c0)
         (if (< a_r (u 8))
           ((if (< a_r cnt)
              ((st-local half4 (+ sA (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (f32x4->f16x4 (ld-ro float4 (+ x_ar a_c)))))
              ((st-local half4 (+ sA (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))))
         (splice unpack) (barrier)
         (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
           (decl uint cur (bit-and kp (u 1))) (decl uint nxt (bit-xor cur (u 1)))
           (decl (lptr-rw half) sA_cur (+ sA (* cur (u ,(fx* 8 +kmajor-pf-sa-stride+)))))
           (decl (lptr-rw half) sA_nxt (+ sA (* nxt (u ,(fx* 8 +kmajor-pf-sa-stride+)))))
           (decl uint kp1 (+ kp (u 1)))
           (if (< kp1 nk64)
             ((decl uint k1 (shl kp1 (int 6)))
              (decl (gptr-ro uchar) bnx (+ wrow (* (call ulong kp1) (ul 36))))
              (set! d0  ,(.call L .ld-f16-raw 'bnx))
              (set! q40 ,(.call L .ld-packed-u16x2 '(+ (+ bnx (u 2)) sh)))
              (set! d1  ,(.call L .ld-f16-raw '(+ bnx (u 18))))
              (set! q41 ,(.call L .ld-packed-u16x2 '(+ (+ bnx (u 20)) sh)))
              (if (< a_r (u 8))
                ((if (< a_r cnt)
                   ((st-local half4 (+ sA_nxt (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (f32x4->f16x4 (ld-ro float4 (+ x_ar (+ k1 a_c))))))
                   ((st-local half4 (+ sA_nxt (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))))))
           (pragma-unroll)
           (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
             (mma-frag mb) (mma-load mb sb_my +kmajor-pf-sb-stride+ sg_n kk #f)
             (mma-frag ma0) (mma-load ma0 sA_cur +kmajor-pf-sa-stride+ kk (u 0) #f)
             (mma-mulacc c0 ma0 mb))
           (if (< kp1 nk64) ((warp-barrier) (splice unpack) (barrier))))
         (barrier)
         (if (== sg_up (u 0)) ((mma-store c0 sBg 32 sg_n (u 0))) ((mma-store c0 sBu 32 sg_n (u 0)))))
        ((mma-acc-typed #t c0) (mma-acc-typed #t c1)
         (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
           (decl half d0_c d0) (decl uint q40_c q40)
           (decl half d1_c d1) (decl uint q41_c q41)
           (splice prefetch)
           (decl uint k0 (shl kp (int 6)))
           (if (< a_r cnt)
             ((st-local half4 (+ sA (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (f32x4->f16x4 (ld-ro float4 (+ x_ar (+ k0 a_c))))))
             ((st-local half4 (+ sA (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
           (splice (emit-q4-0-magic-kmajor-half L 'sb0 'sb1 'd0_c 'q40_c))
           (splice (emit-q4-0-magic-kmajor-half L 'sb2 'sb3 'd1_c 'q41_c))
           (barrier)
           (pragma-unroll)
           (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
             (mma-frag mb) (mma-load mb sb_my +kmajor-pf-sb-stride+ sg_n kk #f)
             (mma-frag ma0) (mma-load ma0 sA +kmajor-pf-sa-stride+ kk (u 0) #f) (mma-mulacc c0 ma0 mb)
             (mma-frag ma1) (mma-load ma1 sA +kmajor-pf-sa-stride+ kk (u 8) #f) (mma-mulacc c1 ma1 mb))
           (barrier))
         (if (== sg_up (u 0))
           ((mma-store c0 sBg 32 sg_n (u 0)) (mma-store c1 sBg 32 sg_n (u 8)))
           ((mma-store c0 sBu 32 sg_n (u 0)) (mma-store c1 sBu 32 sg_n (u 8))))))
      (barrier)
      (for (decl uint i tid) (< i (* cnt (u 32))) (+= i (u 256))
        (decl uint r (shr i (int 5))) (decl uint c (bit-and i (u 31)))
        (if (< (+ n0 c) ff_e)
          ((decl uint p (ref coal_meta (+ (+ goff (u 2)) r)))
           (set! (ref moe_act (+ (* (call ulong p) (call ulong ff_e)) (call ulong (+ n0 c))))
                 (* (call mg_act (f16->f32 (ref sBg i)) act_kind) (f16->f32 (ref sBu i))))))))))

(def (%emit-moe-dn-ind-hot-kmajor-pf-w4-v16-f16-q4-0 L)
  (let ((unpack
          (tile-ir-stmts L
            (splice (emit-q4-0-magic-kmajor-half L 'sb0 'sb1 'd0 'q40))
            (splice (emit-q4-0-magic-kmajor-half L 'sb2 'sb3 'd1 'q41))))
        (prefetch
          (tile-ir-stmts L
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl (gptr-ro uchar) bnx (+ wrow (* (call ulong kp1) (ul 36))))
               (set! d0  ,(.call L .ld-f16-raw 'bnx))
               (set! q40 ,(.call L .ld-packed-u16x2 '(+ (+ bnx (u 2)) sh)))
               (set! d1  ,(.call L .ld-f16-raw '(+ bnx (u 18))))
               (set! q41 ,(.call L .ld-packed-u16x2 '(+ (+ bnx (u 20)) sh))))))))
    (tile-kernel-2d-tid L 'mg_moe_down_ind_hot_kmajor_pf_w4_v16_f16_q4_0
      ((ro ulong e2addr_dn 0) (ro uint coal_meta 1) (ro float moe_act 2) (rw float ym_part 3)
       (const uint H 4) (const uint ff_e 5))
      (decl uint n0 (* (gid-x) (u 32)))
      (if (>= n0 H) ((return)))
      (decl uint g (gid-y)) (decl uint goff (+ (u 288) (* g (u 20))))
      (decl uint eid (ref coal_meta goff)) (decl uint cnt (ref coal_meta (+ goff (u 1))))
      (decl ulong addr (ref e2addr_dn eid))
      (if (or (== addr (ul 0)) (== cnt (u 0))) ((return)))
      (decl (gptr-ro uchar) Wd (cast (gptr-ro uchar) addr))
      (decl uint nk64 (shr ff_e (int 6)))
      (local-array half sA (* 16 +kmajor-pf-sa-stride+))
      (local-array half sB (* 64 +kmajor-pf-sb-stride+))
      (decl uint lr (shr tid (int 2))) (decl uint wq (bit-and tid (u 3))) (decl uint sh (shl wq (int 2)))
      (decl uint a_r (shr tid (int 4))) (decl uint a_c (shl (bit-and tid (u 15)) (int 2)))
      (decl uint sg_n (* sg (u 8)))
      (decl uint p_ar0 (?: (< a_r cnt) (ref coal_meta (+ (+ goff (u 2)) a_r)) (u 0)))
      (decl uint p_ar1 (?: (< (+ a_r (u 8)) cnt) (ref coal_meta (+ (+ goff (u 2)) (+ a_r (u 8)))) (u 0)))
      (decl uint row (call min (+ n0 lr) (- H (u 1))))
      (decl (gptr-ro uchar) wrow (+ Wd (* (* (call ulong row) (call ulong nk64)) (ul 36))))
      (decl (lptr-rw half) sb0 (+ sB (+ (* sh (u ,+kmajor-pf-sb-stride+)) lr)))
      (decl (lptr-rw half) sb1 (+ sb0 (u 576))) (decl (lptr-rw half) sb2 (+ sb0 (u 1152))) (decl (lptr-rw half) sb3 (+ sb0 (u 1728)))
      (decl half2 h1032 (call half2 ,(.call L .f16-lit 1032.0)))
      (decl half d0 ,(.call L .ld-f16-raw 'wrow))
      (decl uint q40 ,(.call L .ld-packed-u16x2 '(+ (+ wrow (u 2)) sh)))
      (decl half d1 ,(.call L .ld-f16-raw '(+ wrow (u 18))))
      (decl uint q41 ,(.call L .ld-packed-u16x2 '(+ (+ wrow (u 20)) sh)))
      (decl (gptr-ro float) a_ptr0 (+ moe_act (* (call ulong p_ar0) (call ulong ff_e))))
      (decl (gptr-ro float) a_ptr1 (+ moe_act (* (call ulong p_ar1) (call ulong ff_e))))
      (if (<= cnt (u 8))
        ((mma-acc-typed #t c0)
         (if (< a_r cnt)
           ((st-local half4 (+ sA (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (f32x4->f16x4 (ld-ro float4 (+ a_ptr0 a_c)))))
           ((st-local half4 (+ sA (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
         (splice unpack) (barrier)
         (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
           (decl uint cur (bit-and kp (u 1))) (decl uint nxt (bit-xor cur (u 1)))
           (decl (lptr-rw half) sA_cur (+ sA (* cur (u ,(fx* 8 +kmajor-pf-sa-stride+)))))
           (decl (lptr-rw half) sA_nxt (+ sA (* nxt (u ,(fx* 8 +kmajor-pf-sa-stride+)))))
           (decl uint kp1 (+ kp (u 1)))
           (if (< kp1 nk64)
             ((decl uint k1 (shl kp1 (int 6)))
              (decl (gptr-ro uchar) bnx (+ wrow (* (call ulong kp1) (ul 36))))
              (set! d0  ,(.call L .ld-f16-raw 'bnx))
              (set! q40 ,(.call L .ld-packed-u16x2 '(+ (+ bnx (u 2)) sh)))
              (set! d1  ,(.call L .ld-f16-raw '(+ bnx (u 18))))
              (set! q41 ,(.call L .ld-packed-u16x2 '(+ (+ bnx (u 20)) sh)))
              (if (< a_r cnt)
                ((st-local half4 (+ sA_nxt (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (f32x4->f16x4 (ld-ro float4 (+ a_ptr0 (+ k1 a_c))))))
                ((st-local half4 (+ sA_nxt (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))))
           (pragma-unroll)
           (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
             (mma-frag mb) (mma-load mb sB +kmajor-pf-sb-stride+ sg_n kk #f)
             (mma-frag ma0) (mma-load ma0 sA_cur +kmajor-pf-sa-stride+ kk (u 0) #f)
             (mma-mulacc c0 ma0 mb))
           (if (< kp1 nk64) ((warp-barrier) (splice unpack) (barrier))))
         (barrier)
         (mma-store c0 sB 32 sg_n (u 0)))
        ((mma-acc-typed #t c0) (mma-acc-typed #t c1)
         (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
           (decl half d0_c d0) (decl uint q40_c q40)
           (decl half d1_c d1) (decl uint q41_c q41)
           (splice prefetch)
           (decl uint k0 (shl kp (int 6)))
           (if (< a_r cnt)
             ((st-local half4 (+ sA (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (f32x4->f16x4 (ld-ro float4 (+ a_ptr0 (+ k0 a_c))))))
             ((st-local half4 (+ sA (+ (* a_r (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
           (if (< (+ a_r (u 8)) cnt)
             ((st-local half4 (+ sA (+ (* (+ a_r (u 8)) (u ,+kmajor-pf-sa-stride+)) a_c)) (f32x4->f16x4 (ld-ro float4 (+ a_ptr1 (+ k0 a_c))))))
             ((st-local half4 (+ sA (+ (* (+ a_r (u 8)) (u ,+kmajor-pf-sa-stride+)) a_c)) (call half4 (f16-lit 0.0)))))
           (splice (emit-q4-0-magic-kmajor-half L 'sb0 'sb1 'd0_c 'q40_c))
           (splice (emit-q4-0-magic-kmajor-half L 'sb2 'sb3 'd1_c 'q41_c))
           (barrier)
           (pragma-unroll)
           (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
             (mma-frag mb) (mma-load mb sB +kmajor-pf-sb-stride+ sg_n kk #f)
             (mma-frag ma0) (mma-load ma0 sA +kmajor-pf-sa-stride+ kk (u 0) #f) (mma-mulacc c0 ma0 mb)
             (mma-frag ma1) (mma-load ma1 sA +kmajor-pf-sa-stride+ kk (u 8) #f) (mma-mulacc c1 ma1 mb))
           (barrier))
         (mma-store c0 sB 32 sg_n (u 0)) (mma-store c1 sB 32 sg_n (u 8))))
      (barrier)
      (for (decl uint i tid) (< i (* cnt (u 32))) (+= i (u 128))
        (decl uint r (shr i (int 5))) (decl uint c (bit-and i (u 31)))
        (if (< (+ n0 c) H)
          ((decl uint pw (ref coal_meta (+ (+ goff (u 2)) r)))
           (set! (ref ym_part (+ (* (call ulong pw) (call ulong H)) (call ulong (+ n0 c))))
                 (f16->f32 (ref sB i)))))))))

(def +q4gpu-wks-and-dualrate-op-catalog+
  (list
    Q4GpuWksMultiProjOp.
    (.cc Q4GpuWksMultiProjOp. accum-prec: 'fp16-high-throughput min-batch: 5 max-batch: 8)
    Q4GpuWksGluOp.
    (.cc Q4GpuWksGluOp. accum-prec: 'fp16-high-throughput min-batch: 5 max-batch: 8)
    Q4GpuWksSplitKF16Op.
    Q4GpuMulti3M16F16Op.
    Q4GpuLinearM16F16Op.
    Q4GpuSplitKM16F16Op.
    Q4GpuGluM16F16Op.))

(def (emit-q4gpu-wks-and-dualrate-amx-tiles-ast (L MetalTileLowering.))
  (append
    (map (lambda (op) ((.@ op .emit-ast) L)) +q4gpu-wks-and-dualrate-op-catalog+)
    (list
      (%emit-moe-gu-ind-hot-kmajor-pf-w8-v16-f16-q4-0 L)
      (%emit-moe-dn-ind-hot-kmajor-pf-w4-v16-f16-q4-0 L))))
