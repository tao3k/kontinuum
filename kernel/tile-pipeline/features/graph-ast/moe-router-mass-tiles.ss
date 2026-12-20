;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Tile IR: MoE Router Top-K Selection with Exact Dropped
;;; Router-Mass Accumulation (`kernel/tile-pipeline/features/graph-ast/moe-router-mass-tiles.ss`).
;;;
;;; Formal Feature Name:        `moe-router-mass-certified-selection`
;;; Formal Implementation Name: `portable-warp-router-topk-with-rho-accum`
;;;
;;; Formal Grounding (ADR-0243 Campaign 2B, Lean Theorem 10):
;;;   `bt2b_router_mass_certified_expert_skip_preserves_argmax`:
;;;   Accumulates exact per-layer dropped relative router mass
;;;     `rho_l = (sum_{k=eff_k}^{full_K-1} p_k) / max(sum_{k=0}^{full_K-1} p_k, 1e-30)`
;;;   into `rho_accum[b]` across all MoE layers in ZERO extra dispatches and
;;;   ZERO atomics (`reset_rho = 1` on layer 0, `0` on subsequent layers).
;;;   Zero vendor-specific syntax; lowers identically across Metal, CUDA,
;;;   Ascend, ROCm, and Vulkan via `MetalTileLowering.`.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export emit-moe-router-mass-tiles-ast)

(def (%emit-router-sel-mass-b L)
  (.call L .kernel-1d 'mg_router_sel_mass_b
    (list (.call L .buf-arg (.call L .gptr-ro 'float) 'logits_all 0)
          (.call L .buf-arg (.call L .gptr-ro 'float) 'exp_scale 1)
          (.call L .buf-arg (.call L .gptr-rw 'uint)  'top_ids 2)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'top_w 3)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'rho_accum 4)
          (.call L .const-arg 'MgRouterParams 'p 5)
          (.call L .const-arg 'uint 'eff_k 6)
          (.call L .const-arg 'uint 'reset_rho 7))
    `(,(.call L .local-arr 'float 'sh_p 512)
      (decl uint b ,(.call L .gid-1d))
      (decl uint Ee (call min (field p E) (u 512)))
      (decl ,(.call L .gptr-ro 'float) logits (+ logits_all (* b (field p E))))
      (decl float mx (neg (f 1e+30)))
      (for (decl uint e lane) (< e Ee) (+= e (u 32))
        (decl float v (ref logits e))
        (set! (ref sh_p e) v)
        (set! mx (call max mx v)))
      (set! mx ,(.call L .warp-max 'mx))
      (decl float denom (f 0.0))
      (for (decl uint e lane) (< e Ee) (+= e (u 32))
        (decl float pv (call exp (- (ref sh_p e) mx)))
        (set! (ref sh_p e) pv)
        (+= denom pv))
      (set! denom ,(.call L .warp-sum 'denom))
      (decl float inv_d (/ (f 1.0) (call max denom (f 1e-30))))
      ,(.call L .local-sync)
      (decl uint full_K (call min (field p K) (u 16)))
      (decl uint K (call min eff_k full_K))
      (array-decl uint  best_i 16)
      (array-decl float best_p 16)
      (for (decl uint k (u 0)) (< k full_K) (++ k)
        (decl float lv (neg (f 1.0)))
        (decl uint  li (u 4294967295))
        (for (decl uint e lane) (< e Ee) (+= e (u 32))
          (decl float pv (ref sh_p e))
          (if (> pv lv) ((set! lv pv) (set! li e))))
        (decl float gmax ,(.call L .warp-max 'lv))
        (decl uint  cand (?: (== lv gmax) li (u 4294967295)))
        (decl uint  win_i ,(.call L .warp-min 'cand))
        (if (== lane (u 0))
          ((set! (ref best_i k) (?: (< win_i Ee) win_i (u 0)))
           (set! (ref best_p k) (* gmax inv_d))
           (if (< win_i Ee) ((set! (ref sh_p win_i) (neg (f 1.0)))))))
        ,(.call L .local-sync))
      (if (== lane (u 0))
        ((decl float keep_sum (f 0.0))
         (decl float full_sum (f 0.0))
         (for (decl uint k (u 0)) (< k full_K) (++ k)
           (decl float pk (ref best_p k))
           (+= full_sum pk)
           (if (< k K) ((+= keep_sum pk))))
         (decl float inv_t (/ (f 1.0) (call max keep_sum (f 1e-30))))
         (decl bool has_es (!= (bit-and (field p flags) (u 2)) (u 0)))
         (for (decl uint k (u 0)) (< k K) (++ k)
           (set! (ref top_ids (+ (* b K) k)) (ref best_i k))
           (set! (ref top_w (+ (* b K) k))
                 (* (* (ref best_p k) inv_t)
                    (?: has_es (ref exp_scale (ref best_i k)) (f 1.0)))))
         (decl float rho_l (?: (< K full_K)
                             (/ (call max (f 0.0) (- full_sum keep_sum))
                                (call max full_sum (f 1e-30)))
                             (f 0.0)))
         (decl float prev (?: (!= reset_rho (u 0)) (f 0.0) (ref rho_accum b)))
         (set! (ref rho_accum b) (+ prev rho_l)))))))

(def (emit-moe-router-mass-tiles-ast (lowering MetalTileLowering.))
  (list (%emit-router-sel-mass-b lowering)))
