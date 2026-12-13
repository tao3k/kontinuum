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
        :tao3k/kontinuum/kernel/tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/gpu-native-quant-tiles)

(export
  Q4GpuSplitKLinearOp.
  SplitKReduceOp.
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

(def +q4-gpu-splitk-op-catalog+
  (list
    (.cc Q4GpuSplitKLinearOp. bm: 8  min-batch: 5 max-batch: 8)
    (.cc Q4GpuSplitKLinearOp. bm: 16 min-batch: 9 max-batch: 16)
    SplitKReduceOp.))

(def (emit-split-k-quant-tiles-ast (L MetalTileLowering.))
  (map (lambda (op) ((.@ op .emit-ast) L)) +q4-gpu-splitk-op-catalog+))
