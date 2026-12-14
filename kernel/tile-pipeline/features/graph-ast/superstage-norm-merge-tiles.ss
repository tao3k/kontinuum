;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cross-Op Super-Stage `RMSNORM + MERGE_NORM_SCALE` Metal 3 AST Feature
;;; (`kernel/tile-pipeline/features/graph-ast/superstage-norm-merge-tiles.ss`).
;;;
;;; Grounded in Lean 4: `CrossOpSuperstageAndSparseSplitKSafety.lean`
;;; (`cs_fma_barrier_blocks_fastmath`, `cs_merge_norm_reg_slots_cover_all`,
;;;  `[RED-NEG-CS-3..4]`, `0 sorry`, `0 axiom`):
;;;   - Collapses adjacent `RMSNORM(src_m -> b_tmp, w_m) + MERGE_NORM_SCALE(yd, b_tmp, w_post, lscale -> x)`
;;;     into a single `256`-thread `128 B`-SRAM dispatch across ALL `B >= 1`!
;;;   - Elides the intermediate `b_tmp` DRAM write+read round-trip and holds
;;;     `v4[0..3] = yd4 + ym4` in registers for `n <= 4096` (covering Gemma-4 `H = 2816`
;;;     with `3` slots/thread), falling back cleanly to streaming for `n > 4096`.
;;;   - Uses `fma(src_m4[i], float4(inv_m), float4(0.0f)) * wm4[i]` and
;;;     `fma(v4, float4(inv_p), float4(0.0f)) * wp4[i]` to block Metal `fast-math = 1`
;;;     reassociation for literal `0-ULP` parity.

(export emit-superstage-norm-merge-tiles-ast)

(def (emit-superstage-norm-merge-tiles-ast)
  '(
    (kernel mg_rmsnorm_merge_norm_scale_b (((device const float *) yd (buffer 0))
  ((device const float *) src_m (buffer 1))
  ((device const float *) w_m (buffer 2))
  ((device const float *) w_post (buffer 3))
  ((device const float *) lscale (buffer 4))
  ((device float *) x (buffer 5))
  ((constant uint &) n (buffer 6))
  ((constant float &) eps_m (buffer 7))
  ((constant float &) eps_p (buffer 8))
  ((constant uint &) has_ls (buffer 9))
  (uint b threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint tgs threads_per_threadgroup))
      (tg-array float sh 32)
      (decl uint n4 (shr n (int 2)))
      (decl (device const float4 *) yd4 (cast (device const float4 *) (+ yd (* b n))))
      (decl (device const float4 *) sm4 (cast (device const float4 *) (+ src_m (* b n))))
      (decl (device const float4 *) wm4 (cast (device const float4 *) w_m))
      (decl (device const float4 *) wp4 (cast (device const float4 *) w_post))
      (decl (device float4 *) x4 (cast (device float4 *) (+ x (* b n))))
      ;; Pass 1: exact `mg_rmsnorm_b` `float4` FMA reduction on `src_m`
      (decl float4 s4m (call float4 (f 0.0)))
      (for (decl uint i tid) (< i n4) (+= i tgs)
        (decl float4 v (ref sm4 i))
        (set! s4m (fma v v s4m)))
      (decl float sm (+ (+ (field s4m x) (field s4m y)) (+ (field s4m z) (field s4m w))))
      (set! sm (call simd_sum sm))
      (if (== (bit-and tid (u 31)) (u 0)) ((set! (ref sh (shr tid (int 5))) sm)))
      (tg-barrier)
      (if (< tid (u 32))
        ((decl uint nw (shr (+ tgs (u 31)) (int 5)))
         (decl float wv (?: (< tid nw) (ref sh tid) (f 0.0)))
         (decl float tot (call simd_sum wv))
         (if (== tid (u 0)) ((set! (ref sh (int 0)) (call rsqrt (+ (/ tot (call float n)) eps_m)))))))
      (tg-barrier)
      (decl float inv_m (ref sh (int 0)))
      (decl float4 inv_m4 (call float4 inv_m))
      (decl float4 z4 (call float4 (f 0.0)))
      (decl float ls (?: has_ls (ref lscale (int 0)) (f 1.0)))
      (if (<= n (u 4096))
        ;; Register-resident fast path (`n <= 4096`, `<= 4` `float4`s/thread at `tgs = 256`)
        ((array-decl float4 v_reg 4)
         (decl uint r (u 0))
         (decl float4 s4p (call float4 (f 0.0)))
         (for (decl uint i tid) (< i n4) (+= i tgs)
           (decl float4 ym4 (fma (fma (ref sm4 i) inv_m4 z4) (ref wm4 i) z4))
           (decl float4 v4 (+ (ref yd4 i) ym4))
           (set! (ref v_reg r) v4)
           (+= r (u 1))
           (set! s4p (fma v4 v4 s4p)))
         (decl float sp (+ (+ (field s4p x) (field s4p y)) (+ (field s4p z) (field s4p w))))
         (set! sp (call simd_sum sp))
         (if (== (bit-and tid (u 31)) (u 0)) ((set! (ref sh (shr tid (int 5))) sp)))
         (tg-barrier)
         (if (< tid (u 32))
           ((decl uint nw (shr (+ tgs (u 31)) (int 5)))
            (decl float wv (?: (< tid nw) (ref sh tid) (f 0.0)))
            (decl float tot (call simd_sum wv))
            (if (== tid (u 0)) ((set! (ref sh (int 0)) (call rsqrt (+ (/ tot (call float n)) eps_p)))))))
         (tg-barrier)
         (decl float4 inv_p4 (call float4 (ref sh (int 0))))
         (set! r (u 0))
         (for (decl uint i tid) (< i n4) (+= i tgs)
           (decl float4 v4 (ref v_reg r))
           (+= r (u 1))
           (set! (ref x4 i) (* (+ (ref x4 i) (* (fma v4 inv_p4 z4) (ref wp4 i))) ls))))
        ;; Streaming fallback for `n > 4096`
        ((decl float4 s4p (call float4 (f 0.0)))
         (for (decl uint i tid) (< i n4) (+= i tgs)
           (decl float4 ym4 (fma (fma (ref sm4 i) inv_m4 z4) (ref wm4 i) z4))
           (decl float4 v4 (+ (ref yd4 i) ym4))
           (set! s4p (fma v4 v4 s4p)))
         (decl float sp (+ (+ (field s4p x) (field s4p y)) (+ (field s4p z) (field s4p w))))
         (set! sp (call simd_sum sp))
         (if (== (bit-and tid (u 31)) (u 0)) ((set! (ref sh (shr tid (int 5))) sp)))
         (tg-barrier)
         (if (< tid (u 32))
           ((decl uint nw (shr (+ tgs (u 31)) (int 5)))
            (decl float wv (?: (< tid nw) (ref sh tid) (f 0.0)))
            (decl float tot (call simd_sum wv))
            (if (== tid (u 0)) ((set! (ref sh (int 0)) (call rsqrt (+ (/ tot (call float n)) eps_p)))))))
         (tg-barrier)
         (decl float4 inv_p4 (call float4 (ref sh (int 0))))
         (for (decl uint i tid) (< i n4) (+= i tgs)
           (decl float4 ym4 (fma (fma (ref sm4 i) inv_m4 z4) (ref wm4 i) z4))
           (decl float4 v4 (+ (ref yd4 i) ym4))
           (set! (ref x4 i) (* (+ (ref x4 i) (* (fma v4 inv_p4 z4) (ref wp4 i))) ls)))))))
)
