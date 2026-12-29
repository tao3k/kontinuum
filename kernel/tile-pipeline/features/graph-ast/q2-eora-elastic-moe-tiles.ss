;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable `S-Tile-Lang` Block-128 `Q2_0_EMMU` + Fused Hessian-EoRA
;;; Low-Rank Residual GPU Tile AST
;;; (`kernel/tile-pipeline/features/graph-ast/q2-eora-elastic-moe-tiles.ss`).
;;;
;;; Block-128 `Q2_0_EMMU` physical layout (`36 B / 128 weights = 2.25 bpw`):
;;;   - Bytes `[0..1]` : `half d` (block quantization scale)
;;;   - Bytes `[2..3]` : `half m` (block additive minimum / zero-point)
;;;   - Bytes `[4..35]`: `32 B` packed 2-bit unsigned quants (`4` weights/byte:
;;;                      bits `0..1`, `2..3`, `4..5`, `6..7`), `w = d * q + m`.
;;; Combined with rank-`r` (`r <= 32`) `FP32`/`FP16` Hessian-EoRA factors `U [N, r]`
;;; and `V [r, K]`, achieves `<= 65%` of `Q4_K_M` footprint on `Qwen4-35B-A3B` experts
;;; (`376,832 B` vs `589,824 B` at `H=2048, F=512, r=16`) with Pythagorean OOD
;;; non-expansion and ZERO intermediate DRAM spill for `z = V * x` (held in SRAM).

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export
  +q2-emmu-block-elems+
  +q2-emmu-block-bytes+
  +q2-emmu-max-eora-rank+
  emit-q2-eora-elastic-moe-tiles-ast)

(def +q2-emmu-block-elems+   128)
(def +q2-emmu-block-bytes+    36)
(def +q2-emmu-max-eora-rank+  32)

;; Kernel 1: Fused `Q2_0_EMMU + Hessian-EoRA` GEMV/Matmul (`grid=(ceil(N/4), B, 1), tg=(128, 1, 1)`).
;;   - Computes `sh_z[r] = dot(V[r, :], X[b, :])` once in threadgroup SRAM (`0` DRAM spill).
;;   - Each of the 4 warps evaluates 1 output row `n = tgid.x * 4 + sg`, streaming
;;     block-128 `Q2_0_EMMU` blocks across all 32 lanes (4 weights/lane/block) +
;;     adding `dot(U[n, 0..rank), sh_z[0..rank))` before writing `Y[b*N + n]`.
(def (%emit-moe-q2-eora-gemv-b L)
  (.call L .kernel-2d 'mg_moe_q2_eora_gemv_b
    (list (.call L .buf-arg (.call L .gptr-ro 'uchar) 'W_q2 0)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'X 1)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'U_eora 2)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'V_eora 3)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'Y 4)
          (.call L .const-arg 'uint 'N 5)
          (.call L .const-arg 'uint 'K 6)
          (.call L .const-arg 'uint 'B 7)
          (.call L .const-arg 'uint 'rank 8)
          (.call L .const-arg 'uint 'add_y 9))
    `(,(.call L .local-arr 'float 'sh_z 32)
      (decl uint tid (+ (shl sg (int 5)) lane))
      (decl uint b ,(.call L .gid-y))
      (decl uint n (+ (shl ,(.call L .gid-x) (int 2)) sg))
      (decl uint rk (?: (< rank (u 32)) rank (u 32)))
      (if (>= b B) ((return)))
      (decl ,(.call L .gptr-ro 'float) xb (+ X (* (call ulong b) (call ulong K))))
      ;; Phase 1: Collaborative SRAM projection `sh_z[r] = V[r, :] . xb` (`0` DRAM spill!)
      (for (decl uint r sg) (< r rk) (+= r (u 4))
        (decl ,(.call L .gptr-ro 'float) vr (+ V_eora (* (call ulong r) (call ulong K))))
        (decl float pa (f 0.0))
        (for (decl uint k lane) (< k K) (+= k (u 32))
          (+= pa (* (ref vr k) (ref xb k))))
        (decl float rs ,(.call L .warp-sum 'pa))
        (if (== lane (u 0)) ((set! (ref sh_z r) rs))))
      ,(.call L .local-sync)
      ;; Phase 2: Block-128 `Q2_0_EMMU` dequantized dot product + EoRA residual epilogue
      (if (< n N)
        ((decl uint nb (shr K (int 7)))
         (decl ulong row_bytes (* (call ulong nb) (ul 36)))
         (decl ,(.call L .gptr-ro 'uchar) wrow (+ W_q2 (* (call ulong n) row_bytes)))
         (decl float acc (f 0.0))
         (for (decl uint bi (u 0)) (< bi nb) (++ bi)
           (decl ,(.call L .gptr-ro 'uchar) bp (+ wrow (* (call ulong bi) (ul 36))))
           (decl ,(.call L .gptr-ro 'half) hp (cast ,(.call L .gptr-ro 'half) bp))
           (decl float d (call float (ref hp (int 0))))
           (decl float m (call float (ref hp (int 1))))
           ;; Each of 32 lanes reads 1 packed byte = 4 consecutive 2-bit weights!
           (decl uint qbyte (call uint (ref bp (+ (u 4) lane))))
           (decl uint k0 (+ (shl bi (int 7)) (shl lane (int 2))))
           (decl float w0 (+ (* d (call float (bit-and qbyte (u 3)))) m))
           (decl float w1 (+ (* d (call float (bit-and (shr qbyte (int 2)) (u 3)))) m))
           (decl float w2 (+ (* d (call float (bit-and (shr qbyte (int 4)) (u 3)))) m))
           (decl float w3 (+ (* d (call float (bit-and (shr qbyte (int 6)) (u 3)))) m))
           (+= acc (+ (+ (* w0 (ref xb k0))
                         (* w1 (ref xb (+ k0 (u 1)))))
                      (+ (* w2 (ref xb (+ k0 (u 2))))
                         (* w3 (ref xb (+ k0 (u 3))))))))
         (decl float row_sum ,(.call L .warp-sum 'acc))
         (if (== lane (u 0))
           ((decl ,(.call L .gptr-ro 'float) ur (+ U_eora (* (call ulong n) (call ulong rk))))
            (decl float eora_acc (f 0.0))
            (for (decl uint r (u 0)) (< r rk) (++ r)
              (+= eora_acc (* (ref ur r) (ref sh_z r))))
            (decl float out_v (+ row_sum eora_acc))
            (decl ulong yi (+ (* (call ulong b) (call ulong N)) (call ulong n)))
            (if (!= add_y (u 0))
              ((+= (ref Y yi) out_v))
              ((set! (ref Y yi) out_v))))))))))

;; Kernel 2: Indirect Per-Expert Sliced `Q2_0_EMMU + EoRA` (`e2addr` 64-bit GPU pointers).
;;   `grid = (ceil(N / 4), n_kept, 1)`, `tg = (128, 1, 1)`, `kept_bk[g] = (b << 8) | k`.
(def (%emit-moe-q2-eora-split-ind L)
  (.call L .kernel-2d 'mg_moe_q2_eora_split_ind
    (list (.call L .buf-arg (.call L .gptr-ro 'ulong) 'e2addr_q2 0)
          (.call L .buf-arg (.call L .gptr-ro 'ulong) 'e2addr_u 1)
          (.call L .buf-arg (.call L .gptr-ro 'ulong) 'e2addr_v 2)
          (.call L .buf-arg (.call L .gptr-ro 'uint)  'top_ids 3)
          (.call L .buf-arg (.call L .gptr-ro 'uint)  'kept_bk 4)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'X 5)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'Y 6)
          (.call L .const-arg 'uint 'N 7)
          (.call L .const-arg 'uint 'K 8)
          (.call L .const-arg 'uint 'E 9)
          (.call L .const-arg 'uint 'top_k 10)
          (.call L .const-arg 'uint 'rank 11))
    `(,(.call L .local-arr 'float 'sh_z 32)
      (decl uint slot ,(.call L .gid-y))
      (decl uint ent (ref kept_bk slot))
      (decl uint b (shr ent (int 8)))
      (decl uint k_slot (bit-and ent (u 255)))
      (decl uint bk (+ (* b top_k) k_slot))
      (decl uint eid (ref top_ids bk))
      (if (>= eid E) ((return)))
      (decl ulong aq2 (ref e2addr_q2 eid))
      (if (== aq2 (ul 0)) ((return)))
      (decl ulong au (ref e2addr_u eid))
      (decl ulong av (ref e2addr_v eid))
      (decl uint n (+ (shl ,(.call L .gid-x) (int 2)) sg))
      (decl uint rk (?: (and (!= au (ul 0)) (!= av (ul 0))) (?: (< rank (u 32)) rank (u 32)) (u 0)))
      (decl ,(.call L .gptr-ro 'float) xb (+ X (* (call ulong b) (call ulong K))))
      (if (> rk (u 0))
        ((decl ,(.call L .gptr-ro 'float) V_eora (cast ,(.call L .gptr-ro 'float) av))
         (for (decl uint r sg) (< r rk) (+= r (u 4))
           (decl ,(.call L .gptr-ro 'float) vr (+ V_eora (* (call ulong r) (call ulong K))))
           (decl float pa (f 0.0))
           (for (decl uint k lane) (< k K) (+= k (u 32))
             (+= pa (* (ref vr k) (ref xb k))))
           (decl float rs ,(.call L .warp-sum 'pa))
           (if (== lane (u 0)) ((set! (ref sh_z r) rs))))))
      ,(.call L .local-sync)
      (if (< n N)
        ((decl uint nb (shr K (int 7)))
         (decl ulong row_bytes (* (call ulong nb) (ul 36)))
         (decl ,(.call L .gptr-ro 'uchar) W_q2 (cast ,(.call L .gptr-ro 'uchar) aq2))
         (decl ,(.call L .gptr-ro 'uchar) wrow (+ W_q2 (* (call ulong n) row_bytes)))
         (decl float acc (f 0.0))
         (for (decl uint bi (u 0)) (< bi nb) (++ bi)
           (decl ,(.call L .gptr-ro 'uchar) bp (+ wrow (* (call ulong bi) (ul 36))))
           (decl ,(.call L .gptr-ro 'half) hp (cast ,(.call L .gptr-ro 'half) bp))
           (decl float d (call float (ref hp (int 0))))
           (decl float m (call float (ref hp (int 1))))
           (decl uint qbyte (call uint (ref bp (+ (u 4) lane))))
           (decl uint k0 (+ (shl bi (int 7)) (shl lane (int 2))))
           (decl float w0 (+ (* d (call float (bit-and qbyte (u 3)))) m))
           (decl float w1 (+ (* d (call float (bit-and (shr qbyte (int 2)) (u 3)))) m))
           (decl float w2 (+ (* d (call float (bit-and (shr qbyte (int 4)) (u 3)))) m))
           (decl float w3 (+ (* d (call float (bit-and (shr qbyte (int 6)) (u 3)))) m))
           (+= acc (+ (+ (* w0 (ref xb k0))
                         (* w1 (ref xb (+ k0 (u 1)))))
                      (+ (* w2 (ref xb (+ k0 (u 2))))
                         (* w3 (ref xb (+ k0 (u 3))))))))
         (decl float row_sum ,(.call L .warp-sum 'acc))
         (if (== lane (u 0))
           ((decl float eora_acc (f 0.0))
            (if (> rk (u 0))
              ((decl ,(.call L .gptr-ro 'float) U_eora (cast ,(.call L .gptr-ro 'float) au))
               (decl ,(.call L .gptr-ro 'float) ur (+ U_eora (* (call ulong n) (call ulong rk))))
               (for (decl uint r (u 0)) (< r rk) (++ r)
                 (+= eora_acc (* (ref ur r) (ref sh_z r))))))
            (set! (ref Y (+ (* (call ulong bk) (call ulong N)) (call ulong n)))
              (+ row_sum eora_acc)))))))))

(def (emit-q2-eora-elastic-moe-tiles-ast (lowering MetalTileLowering.))
  (list
    (%emit-moe-q2-eora-gemv-b    lowering)
    (%emit-moe-q2-eora-split-ind lowering)))
