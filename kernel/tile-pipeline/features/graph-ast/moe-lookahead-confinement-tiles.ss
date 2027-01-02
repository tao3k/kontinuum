;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; 5-Backend Portable Tile IR: Zero-Extra-Expert-DRAM MoE Lookahead Expert
;;; Confinement (`kernel/tile-pipeline/features/graph-ast/moe-lookahead-confinement-tiles.ss`).
;;;
;;; Formal Feature Name:        `decode-disjoint-parallel-jacobi-lookahead`
;;; Formal Implementation Name: `portable-warp-moe-lookahead-expert-confinement`
;;;
;;; Formal Grounding (ADR-0243 Campaign 4, Gap G4, Lean Theorem `bt2b_zero_extra_dram_lookahead_expert_reuse`):
;;;   Given a single coalesced wave carrying committable verification slots
;;;   `V = [0, verify_count)` and non-committable parallel Jacobi lookahead slots
;;;   `J = [verify_count, B)`:
;;;     1. Verification slots `b < verify_count` remain 100% bit-for-bit untouched (`0-ULP`).
;;;     2. Lookahead slots `b >= verify_count` are strictly confined to `V`'s
;;;        already-selected expert union (`J_experts ⊆ V_experts`): surviving
;;;        weights are renormalized, dropped slots are round-robin mapped onto
;;;        `V`'s first `K` experts with weight `0.0` (balancing `csmall` counts
;;;        and guaranteeing `|V_experts ∪ J_experts| == |V_experts|` -> `0 B`
;;;        extra MoE expert weight DRAM!).
;;;     3. Zero atomics, zero vendor-specific syntax; lowers identically across
;;;        Metal, CUDA, ROCm, Ascend CANN, and Vulkan via `TileLoweringBase.`.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export emit-moe-lookahead-confinement-tiles-ast)

(def (%emit-moe-confine-lookahead-b L)
  (.call L .kernel-1d 'mg_moe_confine_lookahead_b
    (list (.call L .buf-arg (.call L .gptr-rw 'uint)  'top_ids 0)
          (.call L .buf-arg (.call L .gptr-rw 'float) 'top_w 1)
          (.call L .buf-arg (.call L .gptr-rw 'uint)  'drops_u32 2)
          (.call L .const-arg 'uint 'B 3)
          (.call L .const-arg 'uint 'K 4)
          (.call L .const-arg 'uint 'E 5)
          (.call L .const-arg 'uint 'verify_count 6)
          (.call L .const-arg 'uint 'reset_drops 7))
    `(,(.call L .local-arr 'uint 'v_mask 16)
      ,(.call L .local-arr 'uint 'v_fb 16)
      (decl uint Ee (call min E (u 512)))
      (decl uint Ke (call min K (u 16)))
      (decl uint vc (call min verify_count B))
      (if (< lane (u 16))
        ((set! (ref v_mask lane) (u 0))
         (set! (ref v_fb lane) (u 0))))
      ,(.call L .local-sync)
      (if (== lane (u 0))
        ((for (decl uint b (u 0)) (< b vc) (++ b)
           (for (decl uint k (u 0)) (< k Ke) (++ k)
             (decl uint e (call min (ref top_ids (+ (* b K) k)) (- Ee (u 1))))
             (decl uint widx (shr e (u 5)))
             (decl uint bbit (shl (u 1) (bit-and e (u 31))))
             (set! (ref v_mask widx) (bit-or (ref v_mask widx) bbit))
             (if (== b (u 0))
               ((set! (ref v_fb k) e)))))))
      ,(.call L .local-sync)
      (decl uint loc_drops (u 0))
      (if (!= reset_drops (u 0))
        ((for (decl uint bi lane) (< bi (call min B (u 64))) (+= bi (u 32))
           (set! (ref drops_u32 (+ (u 1) bi)) (u 0))
           (set! (ref drops_u32 (+ (u 65) bi)) (u 0)))))
      ,(.call L .local-sync)
      (if (and (> vc (u 0)) (< vc B))
        ((for (decl uint b (+ vc lane)) (< b B) (+= b (u 32))
           (decl float orig_s (f 0.0))
           (decl float surv_s (f 0.0))
           (decl uint  row_dr (u 0))
           (for (decl uint k (u 0)) (< k Ke) (++ k)
             (decl uint idx (+ (* b K) k))
             (decl uint e (call min (ref top_ids idx) (- Ee (u 1))))
             (decl float w (ref top_w idx))
             (+= orig_s w)
             (if (!= (bit-and (ref v_mask (shr e (u 5))) (shl (u 1) (bit-and e (u 31)))) (u 0))
               ((+= surv_s w))
               ((++ loc_drops)
                (++ row_dr))))
           (if (< b (u 64))
             ((decl float dropped_w (call max (f 0.0) (- orig_s surv_s)))
              (decl uint  rho_u (call uint (* dropped_w (f 1000000.0))))
              (set! (ref drops_u32 (+ (u 1) b)) (+ (ref drops_u32 (+ (u 1) b)) row_dr))
              (set! (ref drops_u32 (+ (u 65) b)) (+ (ref drops_u32 (+ (u 65) b)) rho_u))))
           (if (> surv_s (f 1e-12))
             ((decl float scale (/ orig_s surv_s))
              (for (decl uint k (u 0)) (< k Ke) (++ k)
                (decl uint idx (+ (* b K) k))
                (decl uint e (call min (ref top_ids idx) (- Ee (u 1))))
                (if (!= (bit-and (ref v_mask (shr e (u 5))) (shl (u 1) (bit-and e (u 31)))) (u 0))
                  ((*= (ref top_w idx) scale))
                  ((set! (ref top_ids idx) (ref v_fb k))
                   (set! (ref top_w idx) (f 0.0))))))
             ((decl uint fb_slot (?: (> Ke (u 0)) (% b Ke) (u 0)))
              (for (decl uint k (u 0)) (< k Ke) (++ k)
                (decl uint idx (+ (* b K) k))
                (set! (ref top_ids idx) (ref v_fb k))
                (set! (ref top_w idx) (?: (== k fb_slot) orig_s (f 0.0)))))))))
      (decl uint tot_drops ,(.call L .warp-sum 'loc_drops))
      (if (== lane (u 0))
        ((decl uint prev (?: (!= reset_drops (u 0)) (u 0) (ref drops_u32 (int 0))))
         (set! (ref drops_u32 (int 0)) (+ prev tot_drops)))))))

(def (emit-moe-lookahead-confinement-tiles-ast (lowering MetalTileLowering.))
  (list (%emit-moe-confine-lookahead-b lowering)))
