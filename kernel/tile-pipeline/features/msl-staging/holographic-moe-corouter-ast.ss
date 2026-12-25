;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Law 1 × Law 7 × Law 8 Portable 5-Backend Tile-Lang AST for Root-Exact
;;; Per-Layer Holographic + Self-Healing 2-Wave Rolling SLC MoE Co-Routing
;;; (`holographic-moe-corouter-ast.ss`).
;;;
;;; Formal Proofs:
;;;   - `HolographicMoeCoRoutingSafety.lean` (Theorems HM-0..HM-6 & `[RED-NEG-HM-1..5]`)
;;;   - `EntropyCertifiedSlcCoRoutingSafety.lean` (Theorems EC-0..EC-5 & `[RED-NEG-EC-1..5]`)
;;;   - `IcsHolographicMoeCoRoutingSpec.lean` & `IcsEntropyCertifiedSlcCoRoutingSpec.lean`
;;;     (`LeanPoo.Quint` unbounded `Protocol` trace soundness + 8 kernel-checked mutants).
;;;
;;; Kernel `kont_holo_moe_coroute_b` (`grid = (1, 1, 1)`, `tg = (32, 1, 1)`):
;;;   - Runs inside the SAME decode Command Buffer immediately after `+mg-op-router-topk+`
;;;     (via `post-op-hook`) and BEFORE `mg_moe_coalesce_buckets`, physically eliminating
;;;     dropped off-spine experts from both Gate-Up and Down indirect MoE dispatches!
;;;   - Dyadic Tape-Cache Invariant (`Theorem EC-2a`): takes certificate-only `alpha_q16`
;;;     and reads live batch `B = (is_tree != 0 && n_nodes > 0) ? n_nodes : B_imm` (with
;;;     `B_imm` patched in-place via `tape-patch-record-batch-mul!`), computing the EXACT
;;;     bit-identical Scheme budget on GPU with ZERO tape recompiles across `M-Cone`
;;;     trailing compaction (`B = 8 -> 7 -> 6 -> 5` and `B = 16 -> ... -> 9`)!
;;;   - Fail-Closed Prefill Guard (`HM-4`): returns on instruction 1 when
;;;     `allow_linear == 0 && emmu_plan->is_tree == 0` (ZERO prompt KV corruption!).
;;;   - Exact Spine `0-ULP` & Bucket-Multiplicity Invariance (`HM-2`): locks ALL
;;;     experts of spine rows `b < spine_rows` (`keep[e] = 2u`), NEVER writes to
;;;     `top_w[0..spine_rows*K-1]`, and preserves `cnt_after[e] == cnt_before[e]`.
;;;   - 3-Plane Non-Aliased Mask Layout (`Theorem EC-3a/3b` & `EC-4a/4b`, `LE-4a..LE-4d`):
;;;       Plane 0 `[0 .. L*8)`:     Law 8 `OrgContext / ISO GQL` Semantic Hologram (RO, `2.0x`)
;;;       Plane 1 `[L*8 .. 2*L*8)`: In-Silicon Rolling SLC Ring Bank 0 (RW, `1.35x`)
;;;       Plane 2 `[2*L*8..3*L*8)`: In-Silicon Rolling SLC Ring Bank 1 (RW, `1.35x`)
;;;     Per-layer atomic `stats[8 + ml]` flips `write_plane = 1 + (w_seq & 1)` so Plane 0
;;;     is 100% GPU-immutable and any unconfirmed expert auto-evicts within 2 waves!
;;;     Value-Per-Byte Multiplicative 3-Tier Affinity (`2.0x / 1.35x / 1.0x`) guarantees
;;;     strict equal-mass tier dominance while eliminating low-mass zombie Axiom II rescues!
;;;   - Law 7 Axiom II Certified Surviving-Mass Floor Rescue (`HM-3`): guarantees
;;;     every non-zero off-spine row `b >= spine_rows` retains at least
;;;     `min_surv_mass_q16 / 65536` of its routing probability mass.
;;;   - TG SRAM: `3 * 512 * 4 + 4 = 6,148 B` (`<< 32 KiB`), `0` DRAM stack spill.
;;;   - Strictly pure Gerbil Scheme + `:tao3k/kontinuum/kernel/s-tile-lang/objects`.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export
  emit-holographic-moe-corouter-kernels)

(def (%emit-holo-mask-helper L)
  (let ((rw-u64 (.call L .gptr-rw 'ulong)))
    `(inline-fn bool kont_holo_plane_has
       ((,rw-u64 masks) (uint base_w) (uint ml) (uint e))
       (decl uint wi (+ (+ base_w (* ml (u 8))) (shr e (u 6))))
       (return (!= (bit-and (shr (ref masks wi) (bit-and e (u 63))) (ul 1)) (ul 0))))))

(def (%emit-holo-moe-coroute-kernel L)
  (let ((ro-u32  (.call L .gptr-ro 'uint))
        (rw-f32  (.call L .gptr-rw 'float))
        (rw-u64  (.call L .gptr-rw 'ulong))
        (ro-plan (.call L .gptr-ro 'MgCertifiedPlan))
        (at-u32  (.call L .atomic-u32-ptr)))
    `(kernel kont_holo_moe_coroute_b
       (,(.call L .buf-arg ro-u32  'top_ids          0)
        ,(.call L .buf-arg rw-f32  'top_w            1)
        ,(.call L .buf-arg rw-u64  'holo_layer_masks 2)
        ,(.call L .buf-arg ro-plan 'emmu_plan        3)
        ,(.call L .buf-arg at-u32  'stats            4)
        ,(.call L .buf-arg ro-u32  'ctrl_buf         5)
        ,(.call L .const-arg 'uint4 'p0              6)
        (uint tid thread_index_in_threadgroup))
       ;; 6,148 B TG SRAM (zero DRAM stack spill; supports up to E = 512 experts/layer).
       (tg-array uint  cnt     512)
       (tg-array float wsum    512)
       (tg-array uint  keep    512)
       (tg-array uint  sh_wseq 1)
       (decl uint B_imm      (field p0 x))
       (decl uint K          (field p0 y))
       (decl uint E          (field p0 z))
       (decl uint ml         (field p0 w))
       ;; Zero-Recompile GPU Morph (`Theorem ZM-1b`): live `16 B` `ctrl_buf`!
       (decl uint alpha_q16  (ref ctrl_buf (u 0)))
       (decl uint spine_rows (ref ctrl_buf (u 1)))
       (decl uint flags_pack (ref ctrl_buf (u 2)))
       (decl uint min_q16    (ref ctrl_buf (u 3)))
       (decl uint holo_on    (bit-and flags_pack (u 1)))
       (decl uint allow_lin  (bit-and (shr flags_pack (u 1)) (u 1)))
       (decl uint slc_on     (bit-and (shr flags_pack (u 2)) (u 1)))
       (decl uint n_layers   (bit-and (shr flags_pack (u 8)) (u 65535)))
       (decl uint l_stride   (* n_layers (u 8)))
       (decl uint slc_en     (?: (and (!= slc_on (u 0)) (> l_stride (u 0))) (u 1) (u 0)))
       ;; Stage 0: Fail-Closed Prefill (`is_tree == 0`) & Dyadic Live `B` + Budget Gate (`EC-2a`, `HM-4`).
       (decl uint is_tree    (ptr-field emmu_plan is_tree))
       (if (and (== allow_lin (u 0)) (== is_tree (u 0)))
         ((return)))
       (decl uint plan_n     (ptr-field emmu_plan n_nodes))
       (decl uint B          (?: (and (!= is_tree (u 0)) (> plan_n (u 0))) plan_n B_imm))
       (if (or (== alpha_q16 (u 0)) (<= B spine_rows) (== K (u 0)) (== E (u 0)))
         ((return)))
       (decl uint Ee         (call min E (u 512)))
       (decl uint sr_eff     (call max (u 1) (call min B spine_rows)))
       (decl uint base_slots (* sr_eff K))
       (decl uint off_slots  (* (- B sr_eff) K))
       (decl uint add_slots  (shr (+ (* off_slots alpha_q16) (u 131071)) (u 17)))
       (decl uint budget     (call min Ee (+ base_slots add_slots)))
       ;; Stage 1: Parallel SRAM Clear + Histogram + Unconditional Spine Lock (`Theorem HM-2`).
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
       (for (decl uint e tid) (< e Ee) (+= e (u 32))
         (if (> (ref cnt e) (u 0)) ((++ l_raw)))
         (if (== (ref keep e) (u 2)) ((++ l_locked))))
       (decl uint n_raw    (call simd_sum l_raw))
       (decl uint n_locked (call simd_sum l_locked))
       (decl uint eff_bud  (call max budget n_locked))
       (decl uint n_rescues (u 0))
       ;; Fast Exact Path (`n_raw <= eff_bud`): touch ZERO weights in `top_w`, keep all active experts!
       ;; Pruned Path (`n_raw > eff_bud`): 3-Tier Affinity Selection + Axiom II Mass Rescue + Off-Spine Renorm.
       (if (<= n_raw eff_bud)
         ((for (decl uint e tid) (< e Ee) (+= e (u 32))
            (if (and (> (ref cnt e) (u 0)) (== (ref keep e) (u 0)))
              ((set! (ref keep e) (u 1)))))
          (tg-barrier))
         (;; Stage 2: Value-Per-Byte Multiplicative 3-Tier Affinity (`Theorems LE-4a..LE-4d`):
          ;;   Tier-1 OrgContext Plane 0 (`2.0x`) > Tier-2 Rolling SLC Ring (`1.35x`) > Cold (`1.0x`).
          ;;   Preserves strict equal-mass tier dominance with bounded `<= 1.35x` Axiom II regret!
          (decl uint rem_slots (- eff_bud n_locked))
          (decl uint p2_base (* (u 2) l_stride))
          (for (decl uint pick (u 0)) (< pick rem_slots) (++ pick)
            (decl float lbest_s (neg (f 1e+30)))
            (decl uint  lbest_e (u 4294967295))
            (for (decl uint e tid) (< e Ee) (+= e (u 32))
              (if (and (> (ref cnt e) (u 0)) (== (ref keep e) (u 0)))
                ((decl bool is_org
                   (and (!= holo_on (u 0)) (call kont_holo_plane_has holo_layer_masks (u 0) ml e)))
                 (decl bool is_slc
                   (and (!= slc_en (u 0))
                        (or (call kont_holo_plane_has holo_layer_masks l_stride ml e)
                            (call kont_holo_plane_has holo_layer_masks p2_base  ml e))))
                 (decl float tier_mul (?: is_org (f 2.0) (?: is_slc (f 1.35) (f 1.0))))
                 (decl float s (+ (* (ref wsum e) tier_mul) (* (f 0.02) (call float (ref cnt e)))))
                 (if (or (== lbest_e (u 4294967295)) (> s lbest_s))
                   ((set! lbest_s s) (set! lbest_e e))))))
            (decl float gmax  (call simd_max lbest_s))
            (decl uint  cand  (?: (and (!= lbest_e (u 4294967295)) (== lbest_s gmax)) lbest_e (u 4294967295)))
            (decl uint  beste (call simd_min cand))
            (if (== beste (u 4294967295)) ((break)))
            (if (== tid (u 0)) ((set! (ref keep beste) (u 1))))
            (tg-barrier))
          ;; Stage 3: Law 7 Axiom II Certified Per-Row Surviving-Mass Floor Rescue (`Theorem HM-3`).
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
          ;; Stage 4: Spine-Immutable Parallel Off-Spine Weight Renormalization (`Theorem HM-2`).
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
          (tg-barrier)))
       ;; Stage 5: Unified Disjoint Telemetry (`Theorem EC-4c`) + In-Silicon 2-Wave Rolling SLC
       ;; Ring Writeback (`Theorems EC-3b & EC-4b`, ZERO host sync, Plane 0 immutable!).
       (decl uint l_kept  (u 0))
       (decl uint l_okpt  (u 0))
       (decl uint l_skpt  (u 0))
       (decl uint p2_b5   (* (u 2) l_stride))
       (for (decl uint e tid) (< e Ee) (+= e (u 32))
         (if (!= (ref keep e) (u 0))
           ((++ l_kept)
            (decl bool in_org
              (and (!= holo_on (u 0)) (call kont_holo_plane_has holo_layer_masks (u 0) ml e)))
            (if in_org
              ((++ l_okpt))
              ((if (and (!= slc_en (u 0))
                        (or (call kont_holo_plane_has holo_layer_masks l_stride ml e)
                            (call kont_holo_plane_has holo_layer_masks p2_b5    ml e)))
                 ((++ l_skpt))))))))
       (decl uint n_kept  (call simd_sum l_kept))
       (decl uint n_okpt  (call simd_sum l_okpt))
       (decl uint n_skpt  (call simd_sum l_skpt))
       (decl uint l_swr   (u 0))
       (if (!= slc_en (u 0))
         ((if (== tid (u 0))
            ((decl uint wseq ,(.call L .atomic-add-u32 '(addr (ref stats (+ (u 8) ml))) '(u 1)))
             (set! (ref sh_wseq (u 0)) (+ (u 1) (bit-and wseq (u 1))))))
          (tg-barrier)
          ;; Parallel 8-lane coalesced `ulong` writeback into `write_plane in {1, 2}` (`!= 0`!):
          ;; Admits ONLY truth-grounded spine experts (`keep == 2`) OR multi-cone consensus (`cnt >= 2`).
          (if (< tid (u 8))
            ((decl uint wplane (ref sh_wseq (u 0)))
             (decl uint e0     (shl tid (u 6)))
             (decl ulong mword (ul 0))
             (for (decl uint bit (u 0)) (< bit (u 64)) (++ bit)
               (decl uint e (+ e0 bit))
               (if (< e Ee)
                 ((if (or (== (ref keep e) (u 2))
                          (and (== (ref keep e) (u 1)) (>= (ref cnt e) (u 2))))
                    ((set! mword (bit-or mword (shl (ul 1) (call ulong bit))))
                     (++ l_swr))))))
             (set! (ref holo_layer_masks (+ (+ (* wplane l_stride) (* ml (u 8))) tid)) mword)))))
       (decl uint n_swr (call simd_sum l_swr))
       (if (== tid (u 0))
         ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 0))) 'n_raw))
          (expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 1))) 'n_kept))
          (if (> n_okpt (u 0))
            ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 2))) 'n_okpt))))
          (if (> n_rescues (u 0))
            ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 3))) 'n_rescues))))
          (if (> n_skpt (u 0))
            ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 4))) 'n_skpt))))
          (if (> n_swr (u 0))
            ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 5))) 'n_swr)))))))))

(def (emit-holographic-moe-corouter-kernels (L MetalTileLowering.)) => :list
  (list (%emit-holo-mask-helper L)
        (%emit-holo-moe-coroute-kernel L)))
