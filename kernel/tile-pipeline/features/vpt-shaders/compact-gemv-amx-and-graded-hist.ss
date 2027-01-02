;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure Homoiconic c-ast S-exprs: VPT Metal Shader Bundle (compact-gemv-amx-and-graded-hist) (ZERO raw MSL strings).

(export emit-vpt-compact-gemv-amx-and-graded-hist-ast)

(def (emit-vpt-compact-gemv-amx-and-graded-hist-ast)
  '(
    (kernel kont_msl_vpt_gemv_compact_gu_small (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
  ((const device half *) x_in_h (buffer 1))
  ((const device kont_vpt_group_desc_t *) groups (buffer 2))
  ((const device uint *) sorted_tok (buffer 3))
  ((const device uint *) sorted_bk (buffer 4))
  ((device half *) mid (buffer 5))
  ((constant kont_vpt_moe_params_t &) p (buffer 6))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg_id simdgroup_index_in_threadgroup)
  (uint lane thread_index_in_simdgroup))
      (decl uint g_idx (field tgid y))
      (if (>= g_idx (field p n_groups)) ((return)))
      (decl kont_vpt_group_desc_t gd (ref groups g_idx))
      (decl uint cnt (?: (> (field gd count) (u 4)) (u 4) (field gd count)))
      (decl uint sub (shr lane (u 3)))
      (decl uint sl (bit-and lane (u 7)))
      (decl uint row (+ (+ (* (field tgid x) (u 16)) (* sg_id (u 4))) sub))
      (tg-array uint tok_sh 4)
      (tg-array uint bk_sh 4)
      (if (< tid cnt)
        ((set! (ref tok_sh tid) (ref sorted_tok (+ (field gd offset) tid)))
          (set! (ref bk_sh tid) (ref sorted_bk (+ (field gd offset) tid)))))
      (tg-barrier)
      (if (>= row (field p ffn_dim)) ((return)))
      (decl
        kont_gpu_expert_pte_t
        pte
        (ref vpt (+ (* (field p layer_idx) (field p n_experts)) (field gd expert_id))))
      (decl
        uint
        dt_g
        (?: (< kVptSpecDtype0 (u 4)) kVptSpecDtype0 (bit-and (field pte dtype_flags) (u 255))))
      (decl
        uint
        dt_u
        (?: (< kVptSpecDtype1 (u 4)) kVptSpecDtype1 (bit-and (shr (field pte dtype_flags) (u 8)) (u 255))))
      (decl uint n_blk (shr (field p hidden_dim) (u 5)))
      (decl
        (const device half *)
        x0
        (+ x_in_h (* (call ulong (ref tok_sh (int 0))) (call ulong (field p hidden_dim)))))
      (decl
        (const device half *)
        x1
        (?:
          (> cnt (u 1))
          (+ x_in_h (* (call ulong (ref tok_sh (int 1))) (call ulong (field p hidden_dim))))
          x0))
      (decl
        (const device half *)
        x2
        (?:
          (> cnt (u 2))
          (+ x_in_h (* (call ulong (ref tok_sh (int 2))) (call ulong (field p hidden_dim))))
          x0))
      (decl
        (const device half *)
        x3
        (?:
          (> cnt (u 3))
          (+ x_in_h (* (call ulong (ref tok_sh (int 3))) (call ulong (field p hidden_dim))))
          x0))
      (decl float ag0 (f 0.0))
      (decl float ag1 (f 0.0))
      (decl float ag2 (f 0.0))
      (decl float ag3 (f 0.0))
      (decl float au0 (f 0.0))
      (decl float au1 (f 0.0))
      (decl float au2 (f 0.0))
      (decl float au3 (f 0.0))
      (for (decl uint bb (u 0)) (< bb n_blk) (+= bb (u 8))
        (decl uint bk (+ bb sl))
        (if (>= bk n_blk) ((break)))
        (call-stmt
          sw8_blk32_accum_h4x
          (field pte gate_ptr)
          dt_g
          row
          bb
          bk
          n_blk
          sl
          x0
          x1
          x2
          x3
          cnt
          ag0
          ag1
          ag2
          ag3)
        (call-stmt
          sw8_blk32_accum_h4x
          (field pte up_ptr)
          dt_u
          row
          bb
          bk
          n_blk
          sl
          x0
          x1
          x2
          x3
          cnt
          au0
          au1
          au2
          au3))
      (set! ag0 (call sw8_reduce ag0))
      (set! au0 (call sw8_reduce au0))
      (if (== sl (u 0))
        ((set!
  (ref mid (+ (* (call ulong (ref bk_sh (int 0))) (call ulong (field p ffn_dim))) (call ulong row)))
  (call half (call apply_moe_act ag0 au0 (field p act_kind))))
          ))
      (if (> cnt (u 1))
        ((set! ag1 (call sw8_reduce ag1))
          (set! au1 (call sw8_reduce au1))
          (if (== sl (u 0))
            ((set!
  (ref mid (+ (* (call ulong (ref bk_sh (int 1))) (call ulong (field p ffn_dim))) (call ulong row)))
  (call half (call apply_moe_act ag1 au1 (field p act_kind))))
              ))))
      (if (> cnt (u 2))
        ((set! ag2 (call sw8_reduce ag2))
          (set! au2 (call sw8_reduce au2))
          (if (== sl (u 0))
            ((set!
  (ref mid (+ (* (call ulong (ref bk_sh (int 2))) (call ulong (field p ffn_dim))) (call ulong row)))
  (call half (call apply_moe_act ag2 au2 (field p act_kind))))
              ))))
      (if (> cnt (u 3))
        ((set! ag3 (call sw8_reduce ag3))
          (set! au3 (call sw8_reduce au3))
          (if (== sl (u 0))
            ((set!
  (ref mid (+ (* (call ulong (ref bk_sh (int 3))) (call ulong (field p ffn_dim))) (call ulong row)))
  (call half (call apply_moe_act ag3 au3 (field p act_kind))))
              )))))
    (kernel kont_msl_vpt_amx_compact_gu_medium (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
  ((const device half *) X_in_h (buffer 1))
  ((const device kont_vpt_group_desc_t *) groups (buffer 2))
  ((const device uint *) sorted_tok (buffer 3))
  ((const device uint *) sorted_bk (buffer 4))
  ((device half *) mid (buffer 5))
  ((constant kont_vpt_moe_params_t &) p (buffer 6))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg_id simdgroup_index_in_threadgroup))
      (decl uint gidx (field tgid y))
      (decl uint row_base (* (field tgid x) (u 32)))
      (if (or (>= gidx (field p n_groups)) (>= row_base (field p ffn_dim))) ((return)))
      (decl kont_vpt_group_desc_t grp (ref groups gidx))
      (decl uint cnt (field grp count))
      (decl uint base_off (field grp offset))
      (decl
        kont_gpu_expert_pte_t
        pte
        (ref vpt (+ (* (field p layer_idx) (field p n_experts)) (field grp expert_id))))
      (decl
        uint
        dt_g
        (?: (< kVptSpecDtype0 (u 255)) kVptSpecDtype0 (bit-and (field pte dtype_flags) (u 255))))
      (decl
        uint
        dt_u
        (?:
          (< kVptSpecDtype1 (u 255))
          kVptSpecDtype1
          (bit-and (shr (field pte dtype_flags) (u 8)) (u 255))))
      (decl uint n_k64 (shr (field p hidden_dim) (u 6)))
      (tg-array float4 x_raw 72)
      (tg-array float4 wg_raw 288)
      (tg-array float4 wu_raw 288)
      (tg-array uint tok_sh 8)
      (tg-array uint bk_sh 8)
      (decl (threadgroup half *) x_sh (cast (threadgroup half *) x_raw))
      (decl (threadgroup half *) wg_sh (cast (threadgroup half *) wg_raw))
      (decl (threadgroup half *) wu_sh (cast (threadgroup half *) wu_raw))
      (if (< tid (u 8))
        ((set! (ref tok_sh tid) (?: (< tid cnt) (ref sorted_tok (+ base_off tid)) (u 0)))
          (set! (ref bk_sh tid) (?: (< tid cnt) (ref sorted_bk (+ base_off tid)) (u 0)))))
      (tg-barrier)
      (decl simdgroup_float8x8 acc_g0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc_u0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint local_row (shr tid (u 2)))
      (decl uint quarter (bit-and tid (u 3)))
      (decl uint global_row (+ row_base local_row))
      (decl uint xr (shr tid (u 4)))
      (decl uint xc4 (shl (bit-and tid (u 15)) (u 2)))
      (for (decl uint kp (u 0)) (< kp n_k64) (++ kp)
        (decl uint k_off (shl kp (u 6)))
        (set!
          (deref-cast (threadgroup half4 *) (+ (+ x_sh (* xr (u 72))) xc4))
          (?:
            (< xr cnt)
            (deref-cast
              (const device half4 *)
              (+
                (+ (+ X_in_h (* (call ulong (ref tok_sh xr)) (call ulong (field p hidden_dim)))) k_off)
                xc4))
            (call half4 (half 0.0))))
        (call-stmt
          decode_k64_pair_to_half_tg
          (field pte gate_ptr)
          dt_g
          global_row
          (field p ffn_dim)
          kp
          n_k64
          local_row
          quarter
          wg_sh)
        (call-stmt
          decode_k64_pair_to_half_tg
          (field pte up_ptr)
          dt_u
          global_row
          (field p ffn_dim)
          kp
          n_k64
          local_row
          quarter
          wu_sh)
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
          (decl simdgroup_half8x8 a_mat)
          (decl simdgroup_half8x8 bg_mat)
          (decl simdgroup_half8x8 bu_mat)
          (call-stmt simdgroup_load a_mat x_sh (int 72) (call ulong2 kk (u 0)) false)
          (call-stmt simdgroup_load bg_mat wg_sh (int 72) (call ulong2 kk (* sg_id (u 8))) true)
          (call-stmt simdgroup_load bu_mat wu_sh (int 72) (call ulong2 kk (* sg_id (u 8))) true)
          (call-stmt simdgroup_multiply_accumulate acc_g0 a_mat bg_mat acc_g0)
          (call-stmt simdgroup_multiply_accumulate acc_u0 a_mat bu_mat acc_u0))
        (tg-barrier))
      (decl (threadgroup float *) g_out (cast (threadgroup float *) wg_raw))
      (decl (threadgroup float *) u_out (cast (threadgroup float *) wu_raw))
      (call-stmt
        simdgroup_store
        acc_g0
        (+ g_out (* sg_id (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        acc_u0
        (+ u_out (* sg_id (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (tg-barrier)
      (for (decl uint pass (u 0)) (< pass (u 2)) (++ pass)
        (decl uint elem (+ tid (* pass (u 128))))
        (decl uint sg (shr elem (u 6)))
        (decl uint rem (bit-and elem (u 63)))
        (decl uint t_idx (shr rem (u 3)))
        (decl uint r_loc (bit-and rem (u 7)))
        (decl uint out_row (+ (+ row_base (* sg (u 8))) r_loc))
        (if (and (< t_idx cnt) (< out_row (field p ffn_dim)))
          ((set!
  (ref mid (+ (* (call ulong (ref bk_sh t_idx)) (call ulong (field p ffn_dim))) out_row))
  (call half (call apply_moe_act (ref g_out elem) (ref u_out elem) (field p act_kind))))
            ))))
    (struct kont_vpt_graded_coalesce_extra_t
      (uint conv_tau_bps)
      (uint max_skip_streak)
      (uint min_warmup_layers)
      (uint layer_local_idx)
      (uint graded_ceil_bps)
      (uint graded_floor)
      (uint blk_energy_words)
      (uint _pad0))
    (struct kont_vpt_dn_blk_sparse_params_t
      (uint energy_mass_bps)
      (uint min_active_blocks)
      (uint is_audit_mode)
      (uint max_blocks_stride))
    (kernel kont_msl_vpt_par_coalesce_graded_topk_hist (((const device float *) logits (buffer 0))
  ((const device uint *) spine_bits (buffer 1))
  ((const device uint *) orig_tok_idx (buffer 2))
  ((const device float *) epistemic_sc (buffer 3))
  ((const device float *) conv_scores (buffer 4))
  ((device uchar *) conv_streak (buffer 5))
  ((device uint *) out_ids (buffer 6))
  ((device float *) out_wts (buffer 7))
  ((device atomic_uint *) g_counts (buffer 8))
  ((device atomic_uint *) g_prot_cnts (buffer 9))
  ((device atomic_uint *) blk_energy (buffer 10))
  ((constant kont_vpt_epistemic_coalesce_params_t &) p (buffer 11))
  ((constant kont_vpt_graded_coalesce_extra_t &) cx (buffer 12))
  (uint tgid threadgroup_position_in_grid)
  (uint n_tgs threadgroups_per_grid)
  (uint tid thread_index_in_threadgroup))
      (decl uint g_stride (* n_tgs (u 256)))
      (for (decl uint wi (+ (* tgid (u 256)) tid)) (< wi (field cx blk_energy_words)) (+= wi g_stride)
        (call-stmt atomic_store_explicit (addr (ref blk_energy wi)) (u 0) memory_order_relaxed))
      (tg-array atomic_uint l_cnt 512)
      (tg-array atomic_uint l_prot 512)
      (decl uint E (field p n_experts))
      (decl uint B (field p batch_tokens))
      (decl uint K (field p top_k))
      (for (decl uint e tid) (< e E) (+= e (u 256))
        (call-stmt atomic_store_explicit (addr (ref l_cnt e)) (u 0) memory_order_relaxed)
        (call-stmt atomic_store_explicit (addr (ref l_prot e)) (u 0) memory_order_relaxed))
      (tg-barrier)
      (decl uint b (+ (* tgid (u 256)) tid))
      (if (< b B)
        ((decl (const device float *) row (+ logits (* (call ulong b) (call ulong E))))
          (decl uint orig_t (ref orig_tok_idx b))
          (decl
            bool
            is_prot
            (and
              (< orig_t (field p spine_bit_count))
              (!= (bit-and (shr (ref spine_bits (shr orig_t (u 5))) (bit-and orig_t (u 31))) (u 1)) (u 0))))
          (decl bool do_bypass false)
          (decl
            uint
            cur_sk
            (?: (== (field cx layer_local_idx) (u 0)) (u 0) (call uint (ref conv_streak orig_t))))
          (decl uint ratio_bps (u 10000))
          (if (>= (field cx layer_local_idx) (field cx min_warmup_layers))
            ((set! ratio_bps (call uint (* (call clamp (ref conv_scores orig_t) (f 0.0) (f 1.0)) (f 10000.0))))
              ))
          (if (and
  (and
    (and (and (not is_prot) (> (field cx conv_tau_bps) (u 0))) (<= (field cx conv_tau_bps) (u 5000)))
    (>= (field cx layer_local_idx) (field cx min_warmup_layers)))
  (< cur_sk (field cx max_skip_streak)))
            ((if (< ratio_bps (field cx conv_tau_bps)) ((set! do_bypass true)))))
          (if (and
  (and
    (and (and (not do_bypass) (not is_prot)) (> (field p bypass_tau_bps) (u 0)))
    (<= (field p bypass_tau_bps) (u 10000)))
  (!= (field p has_epistemic_scores) (u 0)))
            ((decl uint surp_bps (call uint (* (call clamp (ref epistemic_sc b) (f 0.0) (f 1.0)) (f 10000.0))))
              (if (< surp_bps (field p bypass_tau_bps)) ((set! do_bypass true)))))
          (set!
            (ref conv_streak orig_t)
            (call uchar (?: do_bypass (call min (+ cur_sk (u 1)) (field cx max_skip_streak)) (u 0))))
          (decl ulong ob (* (call ulong b) (call ulong K)))
          (if do_bypass
            ((for (decl uint k (u 0)) (< k K) (++ k)
  (set! (ref out_ids (+ ob k)) (u 4294967295))
  (set! (ref out_wts (+ ob k)) (f 0.0)))
              )
            ((decl uint k_cap K)
              (if (and
  (and
    (and
      (and
        (and
          (and
            (and (not is_prot) (>= (field cx layer_local_idx) (field cx min_warmup_layers)))
            (> (field cx graded_ceil_bps) (u 0)))
          (> (field cx graded_floor) (u 0)))
        (< (field cx graded_floor) K))
      (> (field cx graded_ceil_bps) (field cx conv_tau_bps)))
    (<= (field cx graded_ceil_bps) (u 9500)))
  (< ratio_bps (field cx graded_ceil_bps)))
                ((decl uint num (?: (> ratio_bps (field cx conv_tau_bps)) (- ratio_bps (field cx conv_tau_bps)) (u 0)))
                  (decl uint den (- (field cx graded_ceil_bps) (field cx conv_tau_bps)))
                  (decl uint span (- K (field cx graded_floor)))
                  (set! k_cap (+ (field cx graded_floor) (/ (* num span) den)))
                  (if (< k_cap (field cx graded_floor)) ((set! k_cap (field cx graded_floor))))
                  (if (> k_cap K) ((set! k_cap K)))))
              (array-decl float best_v 16)
              (array-decl uint best_i 16)
              (for (decl uint k (u 0)) (< k K) (++ k)
                (set! (ref best_v k) (neg (f 3.4028234e+38)))
                (set! (ref best_i k) (u 0)))
              (for (decl uint e (u 0)) (< e E) (++ e)
                (decl float v (ref row e))
                (if (> v (ref best_v (- K (u 1))))
                  ((decl uint pos (- K (u 1)))
                    (while (and (> pos (u 0)) (> v (ref best_v (- pos (u 1)))))
                      (set! (ref best_v pos) (ref best_v (- pos (u 1))))
                      (set! (ref best_i pos) (ref best_i (- pos (u 1))))
                      (-- pos))
                    (set! (ref best_v pos) v)
                    (set! (ref best_i pos) e))))
              (decl float mx (ref best_v (int 0)))
              (decl float sum_full (f 0.0))
              (for (decl uint k (u 0)) (< k K) (++ k)
                (set! (ref best_v k) (call exp (- (ref best_v k) mx)))
                (+= sum_full (ref best_v k)))
              (decl float inv_full (?: (> sum_full (f 0.0)) (/ (f 1.0) sum_full) (f 0.0)))
              (for (decl uint k (u 0)) (< k K) (++ k)
                (*= (ref best_v k) inv_full))
              (decl
                uint
                floor_k
                (?:
                  is_prot
                  (call max (u 1) (call min (field p k_min_protected) K))
                  (call max (u 1) (call min (field p k_min) k_cap))))
              (decl float thresh (* (call float (field p mass_threshold_bps)) (f 0.0001)))
              (decl uint keep k_cap)
              (if (< (field p mass_threshold_bps) (u 10000))
                ((decl float cum (f 0.0))
                  (set! keep floor_k)
                  (for (decl uint k (u 0)) (< k k_cap) (++ k)
                    (+= cum (ref best_v k))
                    (if (and (>= (+ k (u 1)) floor_k) (>= cum thresh)) ((set! keep (+ k (u 1))) (break))))))
              (if (> keep k_cap) ((set! keep k_cap)))
              (decl float sum_kept (f 0.0))
              (for (decl uint k (u 0)) (< k keep) (++ k)
                (+= sum_kept (ref best_v k)))
              (decl float inv_kept (?: (> sum_kept (f 0.0)) (/ (f 1.0) sum_kept) (f 0.0)))
              (for (decl uint k (u 0)) (< k keep) (++ k)
                (*= (ref best_v k) inv_kept))
              (for (decl uint k (u 0)) (< k K) (++ k)
                (if (and (< k keep) (< (ref best_i k) E))
                  ((set! (ref out_ids (+ ob k)) (ref best_i k))
                    (set! (ref out_wts (+ ob k)) (ref best_v k))
                    (call-stmt
                      atomic_fetch_add_explicit
                      (addr (ref l_cnt (ref best_i k)))
                      (u 1)
                      memory_order_relaxed)
                    (if is_prot
                      ((call-stmt atomic_fetch_add_explicit (addr (ref l_prot (ref best_i k))) (u 1) memory_order_relaxed)
                        )))
                  ((set! (ref out_ids (+ ob k)) (u 4294967295)) (set! (ref out_wts (+ ob k)) (f 0.0)))))))))
      (tg-barrier)
      (for (decl uint e tid) (< e E) (+= e (u 256))
        (decl uint c (call atomic_load_explicit (addr (ref l_cnt e)) memory_order_relaxed))
        (if (> c (u 0))
          ((call-stmt atomic_fetch_add_explicit (addr (ref g_counts e)) c memory_order_relaxed)))
        (decl uint pc (call atomic_load_explicit (addr (ref l_prot e)) memory_order_relaxed))
        (if (> pc (u 0))
          ((call-stmt atomic_fetch_add_explicit (addr (ref g_prot_cnts e)) pc memory_order_relaxed)))))
    (kernel kont_msl_vpt_par_coalesce_spine_emit (((const device kont_gpu_exfold_entry_t *) exfold_tbl (buffer 0))
  ((device atomic_uint *) g_counts (buffer 1))
  ((device atomic_uint *) g_prot_cnts (buffer 2))
  ((device atomic_uint *) g_cursors (buffer 3))
  ((device atomic_uint *) g_prot_cursors (buffer 4))
  ((device ushort *) g_fold_dst (buffer 5))
  ((device half *) g_fold_scale (buffer 6))
  ((device kont_vpt_group_desc_t *) groups_out (buffer 7))
  ((device uint *) indirect_out (buffer 8))
  ((device kont_vpt_moe_params_t *) params_out (buffer 9))
  ((constant kont_vpt_epistemic_coalesce_params_t &) p (buffer 10))
  ((const device uint *) slc_hot_mask (buffer 11))
  (uint tid thread_index_in_threadgroup)
  (uint sg simdgroup_index_in_threadgroup)
  (uint lane thread_index_in_simdgroup))
      (tg-array atomic_uint counts 512)
      (tg-array uint prot_counts 512)
      (tg-array uint offsets 512)
      (tg-array atomic_uint fold_fanin 512)
      (tg-array uint sg_sums 8)
      (tg-array uint bkt_ng 7)
      (decl uint E (field p n_experts))
      (decl uint B (field p batch_tokens))
      (decl uint K (field p top_k))
      (for (decl uint e tid) (< e E) (+= e (u 256))
        (decl uint c (call atomic_load_explicit (addr (ref g_counts e)) memory_order_relaxed))
        (decl uint pc (call atomic_load_explicit (addr (ref g_prot_cnts e)) memory_order_relaxed))
        (call-stmt atomic_store_explicit (addr (ref counts e)) c memory_order_relaxed)
        (set! (ref prot_counts e) pc)
        (call-stmt atomic_store_explicit (addr (ref fold_fanin e)) (u 0) memory_order_relaxed)
        (call-stmt atomic_store_explicit (addr (ref g_counts e)) (u 0) memory_order_relaxed)
        (call-stmt atomic_store_explicit (addr (ref g_prot_cnts e)) (u 0) memory_order_relaxed)
        (set! (ref g_fold_dst e) (call ushort e))
        (set! (ref g_fold_scale e) (call half (half 1.0))))
      (tg-barrier)
      (if (and
  (and
    (and
      (and
        (and (!= (field p has_exfold) (u 0)) (> (field p tau_fold_bps) (u 0)))
        (<= (field p tau_fold_bps) (u 10000)))
      (> (field p cold_tail_max) (u 0)))
    (> (field p min_hot_tokens) (field p cold_tail_max)))
  (> (field p max_fold_fanin) (u 0)))
        ((for (decl uint e tid) (< e E) (+= e (u 256))
  (decl uint c (call atomic_load_explicit (addr (ref counts e)) memory_order_relaxed))
  (if (and (and (> c (u 0)) (<= c (field p cold_tail_max))) (== (ref prot_counts e) (u 0)))
    ((decl kont_gpu_exfold_entry_t ef (ref exfold_tbl e))
      (decl uint dst (call uint (field ef target_expert)))
      (if (and
  (and (and (!= (bit-and (field ef flags) (u 2)) (u 0)) (< dst E)) (!= dst e))
  (< (call uint (field ef loss_bps)) (field p tau_fold_bps)))
        ((if (>= (call atomic_load_explicit (addr (ref counts dst)) memory_order_relaxed) (field p min_hot_tokens))
  ((if (<
  (call atomic_fetch_add_explicit (addr (ref fold_fanin dst)) (u 1) memory_order_relaxed)
  (field p max_fold_fanin))
  ((set! (ref g_fold_dst e) (call ushort dst))
    (set! (ref g_fold_scale e) (field ef scale_h))
    (call-stmt atomic_store_explicit (addr (ref counts e)) (u 0) memory_order_relaxed)
    (call-stmt atomic_fetch_add_explicit (addr (ref counts dst)) c memory_order_relaxed)))
    ))
          )))))
          (tg-barrier)))
      (decl uint base_acc (u 0))
      (for (decl uint chunk (u 0)) (< chunk E) (+= chunk (u 256))
        (decl uint e (+ chunk tid))
        (decl
          uint
          c
          (?: (< e E) (call atomic_load_explicit (addr (ref counts e)) memory_order_relaxed) (u 0)))
        (decl uint p_lane (call simd_prefix_exclusive_sum c))
        (decl uint sg_tot (call simd_sum c))
        (if (== lane (u 0)) ((set! (ref sg_sums sg) sg_tot)))
        (tg-barrier)
        (decl uint sg_off (u 0))
        (for (decl uint i (u 0)) (< i sg) (++ i)
          (+= sg_off (ref sg_sums i)))
        (if (< e E)
          ((decl uint off (+ (+ base_acc sg_off) p_lane))
            (set! (ref offsets e) off)
            (call-stmt atomic_store_explicit (addr (ref g_prot_cursors e)) off memory_order_relaxed)
            (call-stmt
              atomic_store_explicit
              (addr (ref g_cursors e))
              (+ off (ref prot_counts e))
              memory_order_relaxed)))
        (decl uint chunk_tot (u 0))
        (for (decl uint i (u 0)) (< i (u 8)) (++ i)
          (+= chunk_tot (ref sg_sums i)))
        (+= base_acc chunk_tot)
        (tg-barrier))
      (if (== tid (u 0))
        ((decl
  uint
  nb
  (?: (and (>= (field p n_buckets) (u 5)) (<= (field p n_buckets) (u 7))) (field p n_buckets) (u 6)))
          (for (decl uint b (u 0)) (< b (u 7)) (++ b)
            (set! (ref bkt_ng b) (u 0)))
          (decl uint n_passes (?: (!= (field p use_serpentine_slc) (u 0)) (u 2) (u 1)))
          (decl uint par_bit (bit-and (field p wave_parity) (u 1)))
          (for (decl uint pass (u 0)) (< pass n_passes) (++ pass)
            (for (decl uint e (u 0)) (< e E) (++ e)
              (if (== n_passes (u 2))
                ((decl uint is_hot (bit-and (shr (ref slc_hot_mask (shr e (u 5))) (bit-and e (u 31))) (u 1)))
                  (if (!= (bit-xor is_hot par_bit) pass) ((continue)))))
              (decl uint rem (call atomic_load_explicit (addr (ref counts e)) memory_order_relaxed))
              (decl uint off0 (ref offsets e))
              (decl uint off off0)
              (decl uint pcnt (ref prot_counts e))
              (while (> rem (u 0))
                (decl uint take (?: (> rem (field p group_cap)) (field p group_cap) rem))
                (decl
                  uint
                  bkt
                  (?:
                    (<= take (u 4))
                    (u 0)
                    (?:
                      (<= take (u 8))
                      (u 1)
                      (?:
                        (<= take (u 16))
                        (u 2)
                        (?:
                          (<= take (u 32))
                          (u 3)
                          (?:
                            (or (<= take (u 64)) (<= nb (u 5)))
                            (u 4)
                            (?: (or (<= take (u 128)) (< nb (u 7))) (u 5) (u 6))))))))
                (decl uint gi (ref bkt_ng bkt))
                (decl uint max_gi (?: (and (== bkt (u 4)) (== nb (u 5))) (u 1536) (u 512)))
                (if (< gi max_gi)
                  ((decl uint grp_sp (?: (< (- off off0) pcnt) (u 1) (u 0)))
                    (decl kont_vpt_group_desc_t gd (init-list e off take grp_sp))
                    (set! (ref groups_out (+ (* bkt (u 512)) gi)) gd)
                    (set! (ref bkt_ng bkt) (+ gi (u 1)))))
                (+= off take)
                (-= rem take))))
          (for (decl uint b (u 0)) (< b (u 7)) (++ b)
            (decl uint ng (?: (< b nb) (ref bkt_ng b) (u 0)))
            (set! (ref indirect_out (+ (* b (u 6)) (u 0))) (ref (field p tg_x_gu) b))
            (set! (ref indirect_out (+ (* b (u 6)) (u 1))) ng)
            (set! (ref indirect_out (+ (* b (u 6)) (u 2))) (u 1))
            (set! (ref indirect_out (+ (* b (u 6)) (u 3))) (ref (field p tg_x_dn) b))
            (set! (ref indirect_out (+ (* b (u 6)) (u 4))) ng)
            (set! (ref indirect_out (+ (* b (u 6)) (u 5))) (u 1))
            (decl
              kont_vpt_moe_params_t
              mp
              (init-list
                (field p layer_idx)
                E
                B
                K
                (field p hidden_dim)
                (field p ffn_dim)
                (field p act_kind)
                ng))
            (set! (ref params_out b) mp)))))
    (kernel kont_msl_vpt_par_coalesce_spine_scatter (((device uint *) out_ids (buffer 0))
  ((device float *) out_wts (buffer 1))
  ((device atomic_uint *) g_cursors (buffer 2))
  ((device atomic_uint *) g_prot_cursors (buffer 3))
  ((const device ushort *) g_fold_dst (buffer 4))
  ((const device half *) g_fold_scale (buffer 5))
  ((const device uint *) spine_bits (buffer 6))
  ((const device uint *) orig_tok_idx (buffer 7))
  ((device uint *) sorted_tok (buffer 8))
  ((device uint *) sorted_bk (buffer 9))
  ((constant kont_vpt_epistemic_coalesce_params_t &) p (buffer 10))
  (uint gid thread_position_in_grid))
      (decl uint total_pairs (* (field p batch_tokens) (field p top_k)))
      (if (>= gid total_pairs) ((return)))
      (decl uint e (ref out_ids gid))
      (if (>= e (field p n_experts)) ((return)))
      (decl uint tok (/ gid (field p top_k)))
      (decl uint orig_t (ref orig_tok_idx tok))
      (decl
        bool
        is_prot
        (and
          (< orig_t (field p spine_bit_count))
          (!= (bit-and (shr (ref spine_bits (shr orig_t (u 5))) (bit-and orig_t (u 31))) (u 1)) (u 0))))
      (decl uint dst_e (?: is_prot e (call uint (ref g_fold_dst e))))
      (if (!= dst_e e)
        ((set! (ref out_ids gid) dst_e) (*= (ref out_wts gid) (call float (ref g_fold_scale e)))))
      (decl
        uint
        slot
        (?:
          is_prot
          (call atomic_fetch_add_explicit (addr (ref g_prot_cursors dst_e)) (u 1) memory_order_relaxed)
          (call atomic_fetch_add_explicit (addr (ref g_cursors dst_e)) (u 1) memory_order_relaxed)))
      (set! (ref sorted_tok slot) tok)
      (set! (ref sorted_bk slot) gid))))
