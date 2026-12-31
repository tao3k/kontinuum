;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Zero-Barrier Register-Tile `Q4_0_GPU` Linear / GLU / LM-Head (`BM in {1, 2, 4}`)
;;; & Fused Narrow FP32 Dual-Linear + Concat (`mg_qmm_f32_dual_concat_b`)
;;; (`kernel/tile-pipeline/features/graph-ast/gpu-quant-reg-tiles.ss`, ADR-0246).
;;;
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/spec-quant-formats)

(export
  emit-q4-gpu-unpack-ktrans-reg4
  Q4GpuRegLinearOp.
  Q4GpuRegGluOp.
  Q4GpuRegLmHeadOp.
  F32DualConcatLinearOp.)

;; Unpack K-major pre-swizzled `uint2 (vx, vy)` + `half4 hd` directly into 4 FP32
;; `float4` weight registers (`w0..w3`), ZERO `sB` SRAM and ZERO barriers!
(def (emit-q4-gpu-unpack-ktrans-reg4 L vx-sym vy-sym hd-sym pfx)
  (let ((pair (lambda (v sh)
                (let ((shifted (if (= sh 0) v `(shr ,v (u ,sh)))))
                  `(- ,(.call L .u32-as-f16x2
                         `(bit-or (bit-and ,shifted (u 983055))
                                  (u 1677747200)))
                      h1032)))))
    (tile-ir-stmts L
      (decl float4 ,(%sym pfx 0) (f16x4->f32x4 (* (call half4 ,(pair vx-sym 0) ,(pair vx-sym 4)) ,hd-sym)))
      (decl float4 ,(%sym pfx 1) (f16x4->f32x4 (* (call half4 ,(pair vx-sym 8) ,(pair vx-sym 12)) ,hd-sym)))
      (decl float4 ,(%sym pfx 2) (f16x4->f32x4 (* (call half4 ,(pair vy-sym 0) ,(pair vy-sym 4)) ,hd-sym)))
      (decl float4 ,(%sym pfx 3) (f16x4->f32x4 (* (call half4 ,(pair vy-sym 8) ,(pair vy-sym 12)) ,hd-sym))))))

;; ---------------------------------------------------------------------------
;; 1. Zero-Barrier Register-Tile `Q4_0_GPU` Linear / GLU / LM-Head (`BM in {1, 2, 4}`, `BN=32`)
;;    Eliminates `sA`, `sB`, and ALL barriers inside the `K`-loop (`2 KB` SRAM only
;;    for final `kg=0..15` reduction; 100% coalesced `128 B` K-major tile stream,
;;    exact FP32 accumulation without FP16 `X` truncation, `0-ULP` invariant!).
;; ---------------------------------------------------------------------------

(.def (Q4GpuRegLinearOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-reg
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-reg-tile
  op-kind: 'linear staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_qmm"
  accum-prec: 'fp32-zero-ulp
  bm: 4 bn: 32 bk: 64 bank-pad: 0 warps: 4 min-batch: 3 max-batch: 4
  sram-bytes: 2048 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (string-append "mg_qmm_q4reg_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM (.@ self bm)) (ms (%iota BM)) (nm (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar W_gpu 0) (ro float X 1) (rw float Y 2)
           (const uint N 3) (const uint K 4) (const uint B 5)
           (const uint y_ctrl 6) (const uint y_stride 7))
          (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32))) (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 N) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0))) (decl uint nk64 (shr K (int 6)))
          (decl uint add_y (bit-and y_ctrl (u 1))) (decl uint y_col (shr y_ctrl (int 1)))
          (decl uint y_str (?: (!= y_stride (u 0)) y_stride N))
          (decl uint nc4 (bit-and tid (u 7))) (decl uint kg (shr tid (int 3)))
          (decl uint hs4_idx (bit-or (shl (shr tid (int 6)) (int 3)) nc4))
          (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (decl uint2 v_cur  (ref (cast-ro uint2 tptr) tid))
          (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
          (for-unroll (m ms)
            (decl float4 ,(%sym "a" m) (call float4 (f 0.0)))
            (decl (gptr-ro float) ,(%sym "xp" m) (+ (+ X (* (call ulong (+ b0 (call min (u ,m) (- bm (u 1))))) (call ulong K))) (shl kg (int 2)))))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
            (decl half4 hd hd_cur)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
               (set! v_cur  (ref (cast-ro uint2 tnx) tid))
               (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
            (splice (emit-q4-gpu-unpack-ktrans-reg4 L 'vx 'vy 'hd "w"))
            (decl uint k0 (shl kp (int 6)))
            (for-unroll (m ms)
              (if (< (u ,m) bm)
                ((decl float4 xv (ld-ro float4 (+ ,(%sym "xp" m) k0)))
                 (+= ,(%sym "a" m) (+ (+ (* w0 (field xv x)) (* w1 (field xv y)))
                                      (+ (* w2 (field xv z)) (* w3 (field xv w)))))))))
          (local-array float sRed 512)
          (for-unroll (m ms)
            (if (< (u ,m) bm)
              ((st-local float4 (+ sRed (+ (shl kg (int 5)) (shl nc4 (int 2)))) ,(%sym "a" m))
               (barrier)
               (if (< tid (u 32))
                 ((decl float s (f 0.0))
                  (pragma-unroll)
                  (for (decl uint j (u 0)) (< j (u 16)) (++ j) (+= s (ref sRed (+ (shl j (int 5)) tid))))
                  (if (< (+ n0 tid) N)
                    ((decl ulong idx (+ (* (call ulong (+ b0 (u ,m))) (call ulong y_str)) (call ulong (+ y_col (+ n0 tid)))))
                     (set! (ref Y idx) (?: (!= add_y (u 0)) (+ (ref Y idx) s) s))))))
               (barrier))))))))

(.def (Q4GpuRegGluOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-reg
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-reg-tile
  op-kind: 'gated-linear-unit staged-weights: 2 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_glu"
  accum-prec: 'fp32-zero-ulp
  bm: 4 bn: 32 bk: 64 bank-pad: 0 warps: 8 min-batch: 2 max-batch: 4
  sram-bytes: 4096 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (string-append "mg_glu_q4reg_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      ;; `256t` (`8`-warp) Parallel Dual-Stream `Wg`+`Wu` with `kp+1` Software Prefetch
      ;; (Lean Theorem 30: halves live regs/thread, issues `Wg` and `Wu` streams concurrently,
      ;; bit-identical `sRed[0..512)`/`sRed[512..1024)` reduction order -> `100% 0-ULP`!).
      (let* ((BM (.@ self bm)) (ms (%iota BM)) (nm (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar Wg_gpu 0) (ro uchar Wu_gpu 1) (ro float X 2) (rw float Y 3)
           (const uint N 4) (const uint K 5) (const uint B 6) (const uint act_kind 7))
          (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32))) (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 N) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0))) (decl uint nk64 (shr K (int 6)))
          (decl uint is_u (shr tid (int 7))) (decl uint ltid (bit-and tid (u 127)))
          (decl uint nc4 (bit-and ltid (u 7))) (decl uint kg (shr ltid (int 3)))
          (decl uint hs4_idx (bit-or (shl (shr ltid (int 6)) (int 3)) nc4))
          (decl (gptr-ro uchar) w_cur (?: (!= is_u (u 0)) Wu_gpu Wg_gpu))
          (decl (gptr-ro uchar) tptr (+ w_cur (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (decl uint2 v_cur  (ref (cast-ro uint2 tptr) ltid))
          (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
          (for-unroll (m ms)
            (decl float4 ,(%sym "a" m) (call float4 (f 0.0)))
            (decl (gptr-ro float) ,(%sym "xp" m) (+ (+ X (* (call ulong (+ b0 (call min (u ,m) (- bm (u 1))))) (call ulong K))) (shl kg (int 2)))))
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
            (for-unroll (m ms)
              (if (< (u ,m) bm)
                ((decl float4 xv (ld-ro float4 (+ ,(%sym "xp" m) k0)))
                 (+= ,(%sym "a" m) (+ (+ (* w0 (field xv x)) (* w1 (field xv y)))
                                      (+ (* w2 (field xv z)) (* w3 (field xv w)))))))))
          (local-array float sRed 1024)
          (decl uint r_off (+ (shl is_u (int 9)) (+ (shl kg (int 5)) (shl nc4 (int 2)))))
          (for-unroll (m ms)
            (if (< (u ,m) bm)
              ((st-local float4 (+ sRed r_off) ,(%sym "a" m))
               (barrier)
               (if (< tid (u 32))
                 ((decl float sgv (f 0.0)) (decl float suv (f 0.0))
                  (pragma-unroll)
                  (for (decl uint j (u 0)) (< j (u 16)) (++ j)
                    (+= sgv (ref sRed (+ (shl j (int 5)) tid)))
                    (+= suv (ref sRed (+ (u 512) (+ (shl j (int 5)) tid)))))
                  (if (< (+ n0 tid) N)
                    ((set! (ref Y (+ (* (call ulong (+ b0 (u ,m))) (call ulong N)) (call ulong (+ n0 tid))))
                           (* (call mg_act sgv act_kind) suv))))))
               (barrier))))))))

(.def (Q4GpuRegLmHeadOp. self [TileOpBase.])
  op-family: 'q4-gpu-native-reg
  feature-name: 'q4-gpu-native-mma
  tile-family: 'coalesced-ktrans-reg-tile
  op-kind: 'lm-head staged-weights: 1 dtype-sym: 'q4_0 qname: "q4_0" pso-prefix: "mg_lmhead"
  accum-prec: 'fp32-zero-ulp
  bm: 4 bn: 32 bk: 64 bank-pad: 0 warps: 4 min-batch: 2 max-batch: 4
  sram-bytes: 2048 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: (string-append "mg_lmhead_q4reg_m" (number->string (.@ self bm)))
  .emit-ast:
    (lambda (L)
      (let* ((BM (.@ self bm)) (ms (%iota BM)) (nm (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((ro uchar W_gpu 0) (ro float X 1) (rw float blk_val 2) (rw uint blk_idx 3)
           (const uint V 4) (const uint K 5) (const uint B 6)
           (const float softcap 7) (const uint n_blks 8))
          (decl uint tn (gid-x)) (decl uint n0 (* tn (u 32))) (decl uint b0 (* (gid-y) (u ,BM)))
          (if (or (>= n0 V) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,BM) (- B b0))) (decl uint nk64 (shr K (int 6)))
          (decl uint nc4 (bit-and tid (u 7))) (decl uint kg (shr tid (int 3)))
          (decl uint hs4_idx (bit-or (shl (shr tid (int 6)) (int 3)) nc4))
          (decl (gptr-ro uchar) tptr (+ W_gpu (* (* (call ulong tn) (call ulong nk64)) (ul 1152))))
          (decl half2 h1032 (call half2 (f16-lit 1032.0)))
          (decl uint2 v_cur  (ref (cast-ro uint2 tptr) tid))
          (decl half4 hd_cur (ref (cast-ro half4 (+ tptr (ul 1024))) hs4_idx))
          (for-unroll (m ms)
            (decl float4 ,(%sym "a" m) (call float4 (f 0.0)))
            (decl (gptr-ro float) ,(%sym "xp" m) (+ (+ X (* (call ulong (+ b0 (call min (u ,m) (- bm (u 1))))) (call ulong K))) (shl kg (int 2)))))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint vx (field v_cur x)) (decl uint vy (field v_cur y))
            (decl half4 hd hd_cur)
            (decl uint kp1 (+ kp (u 1)))
            (if (< kp1 nk64)
              ((decl (gptr-ro uchar) tnx (+ tptr (* (call ulong kp1) (ul 1152))))
               (set! v_cur  (ref (cast-ro uint2 tnx) tid))
               (set! hd_cur (ref (cast-ro half4 (+ tnx (ul 1024))) hs4_idx))))
            (splice (emit-q4-gpu-unpack-ktrans-reg4 L 'vx 'vy 'hd "w"))
            (decl uint k0 (shl kp (int 6)))
            (for-unroll (m ms)
              (if (< (u ,m) bm)
                ((decl float4 xv (ld-ro float4 (+ ,(%sym "xp" m) k0)))
                 (+= ,(%sym "a" m) (+ (+ (* w0 (field xv x)) (* w1 (field xv y)))
                                      (+ (* w2 (field xv z)) (* w3 (field xv w)))))))))
          (local-array float sRed 512)
          (for-unroll (m ms)
            (if (< (u ,m) bm)
              ((st-local float4 (+ sRed (+ (shl kg (int 5)) (shl nc4 (int 2)))) ,(%sym "a" m))
               (barrier)
               (if (< tid (u 32))
                 ((decl float s (f 0.0))
                  (pragma-unroll)
                  (for (decl uint j (u 0)) (< j (u 16)) (++ j) (+= s (ref sRed (+ (shl j (int 5)) tid))))
                  (if (> softcap (f 0.0)) ((set! s (* softcap (call tanh (call clamp (/ s softcap) (neg (f 20.0)) (f 20.0)))))))
                  (decl float lv (?: (< (+ n0 tid) V) s (neg (f 1e+30))))
                  (decl uint  li (+ n0 tid))
                  (decl float gmax (warp-max lv))
                  (decl uint  cand (?: (== lv gmax) li (u 4294967295)))
                  (decl uint  win  (warp-min cand))
                  (if (== tid (u 0))
                    ((set! (ref blk_val (+ (* (+ b0 (u ,m)) n_blks) tn)) gmax)
                     (set! (ref blk_idx (+ (* (+ b0 (u ,m)) n_blks) tn)) win)))))
               (barrier))))))))

;; ---------------------------------------------------------------------------
;; 2. Fused Narrow FP32 Dual-Linear + Concat (`mg_qmm_f32_dual_concat_b`)
;;    Fuses GDN `in_proj_b (N0=32)` + `in_proj_a (N1=32)` + `PAIR_CONCAT` into
;;    ONE single `float4`-coalesced dispatch (`16` TGs x `ceil(B/4)`), 0-ULP exact!
;; ---------------------------------------------------------------------------

(.def (F32DualConcatLinearOp. self [TileOpBase.])
  op-family: 'f32-dual-concat-linear
  feature-name: 'q4-gpu-native-mma
  impl-name: 'f32-dual-linear-concat-fused
  op-kind: 'linear dtype-sym: 'f32 qname: "f32" pso-prefix: "mg_qmm"
  accum-prec: 'fp32-zero-ulp
  bm: 4 bn: 4 bk: 128 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 16
  sram-bytes: 0 live-mmas: 0 requires-half-staging?: #f uses-matrix-engine?: #f
  pso-name: "mg_qmm_f32_dual_concat_b"
  .emit-ast:
    (lambda (L)
      (.call L .kernel-2d 'mg_qmm_f32_dual_concat_b
        (list (.call L .buf-arg (.call L .gptr-ro 'uchar) 'W0_raw 0)
              (.call L .buf-arg (.call L .gptr-ro 'uchar) 'W1_raw 1)
              (.call L .buf-arg (.call L .gptr-ro 'float) 'X 2)
              (.call L .buf-arg (.call L .gptr-rw 'float) 'Y 3)
              (.call L .const-arg 'uint 'N0 4)
              (.call L .const-arg 'uint 'N1 5)
              (.call L .const-arg 'uint 'K 6)
              (.call L .const-arg 'uint 'B 7))
        `((decl uint r (+ (* ,(.call L .gid-x) (u 4)) sg))
          (decl uint b0 (* ,(.call L .gid-y) (u 4)))
          (decl uint tot (+ N0 N1))
          (if (or (>= r tot) (>= b0 B)) ((return)))
          (decl uint bm (call min (u 4) (- B b0)))
          (decl ,(.call L .gptr-ro 'float) W0 ,(.call L .cast-ro 'float 'W0_raw))
          (decl ,(.call L .gptr-ro 'float) W1 ,(.call L .cast-ro 'float 'W1_raw))
          (decl ,(.call L .gptr-ro 'float) wr
            (?: (< r N0)
                (+ W0 (* (call ulong r) (call ulong K)))
                (+ W1 (* (call ulong (- r N0)) (call ulong K)))))
          (decl ,(.call L .gptr-ro 'float) x0 (+ X (* (call ulong b0) (call ulong K))))
          (decl ,(.call L .gptr-ro 'float) x1 (+ X (* (call ulong (call min (+ b0 (u 1)) (- B (u 1)))) (call ulong K))))
          (decl ,(.call L .gptr-ro 'float) x2 (+ X (* (call ulong (call min (+ b0 (u 2)) (- B (u 1)))) (call ulong K))))
          (decl ,(.call L .gptr-ro 'float) x3 (+ X (* (call ulong (call min (+ b0 (u 3)) (- B (u 1)))) (call ulong K))))
          (decl float a0 (f 0.0)) (decl float a1 (f 0.0)) (decl float a2 (f 0.0)) (decl float a3 (f 0.0))
          (for (decl uint k (* lane (u 4))) (< k K) (+= k (u 128))
            (decl float4 wv ,(.call L .ld-ro 'float4 '(+ wr k)))
            (+= a0 ,(.call L .dot 'wv (.call L .ld-ro 'float4 '(+ x0 k))))
            (if (> bm (u 1)) ((+= a1 ,(.call L .dot 'wv (.call L .ld-ro 'float4 '(+ x1 k))))))
            (if (> bm (u 2)) ((+= a2 ,(.call L .dot 'wv (.call L .ld-ro 'float4 '(+ x2 k))))))
            (if (> bm (u 3)) ((+= a3 ,(.call L .dot 'wv (.call L .ld-ro 'float4 '(+ x3 k)))))))
          ,@(map (lambda (m)
                   (let ((acc (%sym "a" m)))
                     `(if (> bm (u ,m))
                        ((decl float sv ,(.call L .warp-sum acc))
                         (if (== lane (u 0))
                           ((set! (ref Y (+ (* (call ulong (+ b0 (u ,m))) (call ulong tot)) (call ulong r))) sv)))))))
                 '(0 1 2 3))))))
