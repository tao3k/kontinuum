;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Law 7 × Law 8 Portable 5-Backend Tile-Lang AST for Root-Exact Per-Layer
;;; Holographic MoE Co-Routing (`holographic-moe-corouter-ast.ss`).
;;;
;;; Formal Proofs:
;;;   - `HolographicMoeCoRoutingSafety.lean` (Theorems HM-0..HM-6 & `[RED-NEG-HM-1..5]`)
;;;   - `IcsHolographicMoeCoRoutingSpec.lean` (`LeanPoo.Quint` dual `Protocol` + 4 delta mutants).
;;;
;;; Kernel `kont_holo_moe_coroute_b` (`grid = (1, 1, 1)`, `tg = (32, 1, 1)`):
;;;   - Runs inside the SAME decode Command Buffer immediately after `+mg-op-router-topk+`
;;;     (via `post-op-hook`) and BEFORE `mg_moe_coalesce_buckets`, physically eliminating
;;;     dropped off-spine experts from both Gate-Up and Down indirect MoE dispatches!
;;;   - Fail-Closed Prefill Guard (`HM-4`): returns on instruction 1 when
;;;     `allow_linear == 0 && emmu_plan->is_tree == 0` (ZERO prompt KV corruption!).
;;;   - Exact Spine `0-ULP` & Bucket-Multiplicity Invariance (`HM-2`): locks ALL
;;;     experts of spine rows `b < spine_rows` (`keep[e] = 2u`), NEVER writes to
;;;     `top_w[0..spine_rows*K-1]`, and preserves `cnt_after[e] == cnt_before[e]`
;;;     for every spine expert (`c1`/`amx` bucket invariance + Free-Ride!).
;;;   - Law 8 Per-Layer Holographic Affinity Priority (`HM-5`): indexes
;;;     `holo_layer_masks[moe_layer_idx * 8 + (e >> 6)]` (`64 B/layer`, `1920 B` on
;;;     30-layer MoE; ZERO cross-layer aliasing!), strictly prioritizing warm Tier-1
;;;     SLC-resident holographic experts for off-spine union slots.
;;;   - Law 7 Axiom II Certified Surviving-Mass Floor Rescue (`HM-3`): guarantees
;;;     every non-zero off-spine row `b >= spine_rows` retains at least
;;;     `min_surv_mass_q16 / 65536` of its routing probability mass (with Free-Ride
;;;     visibility to subsequent rows) and exact total-mass renormalization.
;;;   - TG SRAM: `3 * 512 * 4 = 6,144 B` (`<< 32 KiB`), `0` DRAM stack spill.
;;;   - Strictly pure Gerbil Scheme + `:tao3k/kontinuum/kernel/tile-lang/objects`.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/tile-lang/objects)

(export
  emit-holographic-moe-corouter-kernels)

(def (%emit-holo-mask-helper L)
  (let ((ro-u64 (.call L .gptr-ro 'ulong)))
    `(inline-fn bool kont_holo_layer_has
       ((,ro-u64 masks) (uint ml) (uint e))
       (decl uint wi (+ (* ml (u 8)) (shr e (u 6))))
       (return (!= (bit-and (shr (ref masks wi) (bit-and e (u 63))) (ul 1)) (ul 0))))))

(def (%emit-holo-moe-coroute-kernel L)
  (let ((ro-u32  (.call L .gptr-ro 'uint))
        (rw-f32  (.call L .gptr-rw 'float))
        (ro-u64  (.call L .gptr-ro 'ulong))
        (ro-plan (.call L .gptr-ro 'MgCertifiedPlan))
        (at-u32  (.call L .atomic-u32-ptr)))
    `(kernel kont_holo_moe_coroute_b
       (,(.call L .buf-arg ro-u32  'top_ids          0)
        ,(.call L .buf-arg rw-f32  'top_w            1)
        ,(.call L .buf-arg ro-u64  'holo_layer_masks 2)
        ,(.call L .buf-arg ro-plan 'emmu_plan        3)
        ,(.call L .buf-arg at-u32  'stats            4)
        ,(.call L .const-arg 'uint4 'p0              5)
        ,(.call L .const-arg 'uint4 'p1              6)
        (uint tid thread_index_in_threadgroup))
       ;; 6 KiB TG SRAM (zero DRAM stack spill; supports up to E = 512 experts/layer).
       (tg-array uint  cnt  512)
       (tg-array float wsum 512)
       (tg-array uint  keep 512)
       (decl uint B          (field p0 x))
       (decl uint K          (field p0 y))
       (decl uint E          (field p0 z))
       (decl uint ml         (field p0 w))
       (decl uint budget     (field p1 x))
       (decl uint spine_rows (field p1 y))
       (decl uint flags      (field p1 z))
       (decl uint min_q16    (field p1 w))
       (decl uint holo_on    (bit-and flags (u 1)))
       (decl uint allow_lin  (bit-and (shr flags (u 1)) (u 1)))
       ;; Stage 0: Fail-Closed Prefill (`is_tree == 0`) & Budget / Spine Gate (Theorem HM-4).
       (if (or (== budget (u 0)) (<= B spine_rows) (== K (u 0)) (== E (u 0)))
         ((return)))
       (if (and (== allow_lin (u 0)) (== (ptr-field emmu_plan is_tree) (u 0)))
         ((return)))
       (decl uint Ee (call min E (u 512)))
       ;; Stage 1: Parallel SRAM Clear + Histogram + Unconditional Spine Lock (Theorem HM-2).
       (for (decl uint e tid) (< e Ee) (+= e (u 32))
         (set! (ref cnt e)  (u 0))
         (set! (ref wsum e) (f 0.0))
         (set! (ref keep e) (u 0)))
       (tg-barrier)
       (if (== tid (u 0))
         ((for (decl uint b (u 0)) (< b B) (++ b)
            (decl uint bk (* b K))
            (for (decl uint k (u 0)) (< k K) (++ k)
              (decl float w (ref top_w (+ bk k)))
              (if (> w (f 0.0))
                ((decl uint e (call min (ref top_ids (+ bk k)) (- Ee (u 1))))
                 (++ (ref cnt e))
                 (+= (ref wsum e) w)
                 (if (< b spine_rows)
                   ((set! (ref keep e) (u 2))))))))))
       (tg-barrier)
       (decl uint l_raw    (u 0))
       (decl uint l_locked (u 0))
       (decl uint l_hraw   (u 0))
       (for (decl uint e tid) (< e Ee) (+= e (u 32))
         (if (> (ref cnt e) (u 0))
           ((++ l_raw)
            (if (and (!= holo_on (u 0)) (call kont_holo_layer_has holo_layer_masks ml e))
              ((++ l_hraw)))))
         (if (== (ref keep e) (u 2))
           ((++ l_locked))))
       (decl uint n_raw    (call simd_sum l_raw))
       (decl uint n_locked (call simd_sum l_locked))
       (decl uint n_hraw   (call simd_sum l_hraw))
       (decl uint eff_bud  (call max budget n_locked))
       ;; Fast Exact Exit when active unique experts already fit within union budget!
       (if (<= n_raw eff_bud)
         ((if (== tid (u 0))
            ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 0))) 'n_raw))
             (expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 1))) 'n_raw))
             (expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 2))) 'n_hraw))))
          (return)))
       ;; Stage 2: Law 8 Per-Layer Holographic Affinity Priority Selection (Theorem HM-5).
       (decl uint rem_slots (- eff_bud n_locked))
       (for (decl uint pick (u 0)) (< pick rem_slots) (++ pick)
         (decl float lbest_s (neg (f 1e+30)))
         (decl uint  lbest_e (u 4294967295))
         (for (decl uint e tid) (< e Ee) (+= e (u 32))
           (if (and (> (ref cnt e) (u 0)) (== (ref keep e) (u 0)))
             ((decl float h_boost
                (?: (and (!= holo_on (u 0)) (call kont_holo_layer_has holo_layer_masks ml e))
                    (f 100.0) (f 0.0)))
              (decl float s (+ (+ h_boost (ref wsum e)) (* (f 0.02) (call float (ref cnt e)))))
              (if (or (== lbest_e (u 4294967295)) (> s lbest_s))
                ((set! lbest_s s) (set! lbest_e e))))))
         (decl float gmax  (call simd_max lbest_s))
         (decl uint  cand  (?: (and (!= lbest_e (u 4294967295)) (== lbest_s gmax)) lbest_e (u 4294967295)))
         (decl uint  beste (call simd_min cand))
         (if (== beste (u 4294967295)) ((break)))
         (if (== tid (u 0)) ((set! (ref keep beste) (u 1))))
         (tg-barrier))
       ;; Stage 3: Law 7 Axiom II Certified Per-Row Surviving-Mass Floor Rescue (Theorem HM-3).
       ;; Executed cleanly on Lane 0 (`<= 15` off-spine rows × `<= 16` slots) with Free-Ride
       ;; visibility so any rescued expert immediately benefits subsequent off-spine rows!
       (decl uint n_rescues (u 0))
       (if (== tid (u 0))
         ((decl float min_ratio (* (call float min_q16) (f 1.52587890625e-5)))
          (for (decl uint b spine_rows) (< b B) (++ b)
            (decl uint bk (* b K))
            (decl float orig_s (f 0.0))
            (decl float surv_s (f 0.0))
            (for (decl uint k (u 0)) (< k K) (++ k)
              (decl float w (ref top_w (+ bk k)))
              (if (> w (f 0.0))
                ((decl uint e (call min (ref top_ids (+ bk k)) (- Ee (u 1))))
                 (+= orig_s w)
                 (if (!= (ref keep e) (u 0)) ((+= surv_s w))))))
            (if (> orig_s (f 1e-12))
              ((decl float target_s (* min_ratio orig_s))
               (for (decl uint iter (u 0)) (< iter K) (++ iter)
                 (if (and (> surv_s (f 1e-12)) (>= surv_s target_s)) ((break)))
                 (decl float best_w (f -1.0))
                 (decl uint  best_e (u 4294967295))
                 (for (decl uint k (u 0)) (< k K) (++ k)
                   (decl float w (ref top_w (+ bk k)))
                   (if (> w (f 0.0))
                     ((decl uint e (call min (ref top_ids (+ bk k)) (- Ee (u 1))))
                      (if (and (== (ref keep e) (u 0)) (> w best_w))
                        ((set! best_w w) (set! best_e e))))))
                 (if (== best_e (u 4294967295)) ((break)))
                 (set! (ref keep best_e) (u 1))
                 (++ n_rescues)
                 (set! surv_s (f 0.0))
                 (for (decl uint k (u 0)) (< k K) (++ k)
                   (decl float w (ref top_w (+ bk k)))
                   (if (> w (f 0.0))
                     ((decl uint e (call min (ref top_ids (+ bk k)) (- Ee (u 1))))
                      (if (!= (ref keep e) (u 0)) ((+= surv_s w))))))))))))
       (tg-barrier)
       ;; Stage 4: Spine-Immutable Parallel Off-Spine Weight Renormalization (Theorem HM-2).
       ;; Strictly starts at `b = spine_rows + tid`: spine rows `0..spine_rows-1` are READ-ONLY!
       (for (decl uint b (+ spine_rows tid)) (< b B) (+= b (u 32))
         (decl uint bk (* b K))
         (decl float orig_s (f 0.0))
         (decl float surv_s (f 0.0))
         (decl uint all_kept (u 1))
         (for (decl uint k (u 0)) (< k K) (++ k)
           (decl float w (ref top_w (+ bk k)))
           (if (> w (f 0.0))
             ((decl uint e (call min (ref top_ids (+ bk k)) (- Ee (u 1))))
              (+= orig_s w)
              (if (!= (ref keep e) (u 0))
                ((+= surv_s w))
                ((set! all_kept (u 0)))))))
         ;; Zero-Perturbation Free-Ride: if all active experts of row b survived, touch ZERO floats!
         (if (== all_kept (u 0))
           ((if (<= orig_s (f 1e-12))
              ((for (decl uint k (u 0)) (< k K) (++ k)
                 (set! (ref top_w (+ bk k)) (f 0.0))))
              ((decl float scale (/ orig_s surv_s))
               (for (decl uint k (u 0)) (< k K) (++ k)
                 (decl uint idx (+ bk k))
                 (decl float w (ref top_w idx))
                 (if (> w (f 0.0))
                   ((decl uint e (call min (ref top_ids idx) (- Ee (u 1))))
                    (if (!= (ref keep e) (u 0))
                      ((*= (ref top_w idx) scale))
                      ((set! (ref top_w idx) (f 0.0))))))))))))
       (tg-barrier)
       ;; Stage 5: Exact Hardware Silicon Telemetry (`raw_unique`, `kept_unique`, `holo_kept`, `rescues`).
       (decl uint l_kept  (u 0))
       (decl uint l_hkept (u 0))
       (for (decl uint e tid) (< e Ee) (+= e (u 32))
         (if (!= (ref keep e) (u 0))
           ((++ l_kept)
            (if (and (!= holo_on (u 0)) (call kont_holo_layer_has holo_layer_masks ml e))
              ((++ l_hkept))))))
       (decl uint n_kept  (call simd_sum l_kept))
       (decl uint n_hkept (call simd_sum l_hkept))
       (if (== tid (u 0))
         ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 0))) 'n_raw))
          (expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 1))) 'n_kept))
          (expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 2))) 'n_hkept))
          (if (> n_rescues (u 0))
            ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 3))) 'n_rescues)))))))))

(def (emit-holographic-moe-corouter-kernels (L MetalTileLowering.)) => :list
  (list (%emit-holo-mask-helper L)
        (%emit-holo-moe-coroute-kernel L)))
