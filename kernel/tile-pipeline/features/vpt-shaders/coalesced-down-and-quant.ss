;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure Homoiconic c-ast S-exprs: VPT Metal Shader Bundle (coalesced-down-and-quant) (ZERO raw MSL strings).

(export emit-vpt-coalesced-down-and-quant-ast)

(def (emit-vpt-coalesced-down-and-quant-ast)
  '(
    (kernel kont_msl_vpt_amx_down_mixed (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
  ((const device float *) mid (buffer 1))
  ((const device kont_vpt_group_desc_t *) groups (buffer 2))
  ((const device uint *) sorted_bk (buffer 3))
  ((device float *) out_bk (buffer 4))
  ((constant kont_vpt_moe_params_t &) p (buffer 5))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg_id simdgroup_index_in_threadgroup))
      (decl uint gidx (field tgid y))
      (decl uint row_base (* (field tgid x) (u 32)))
      (if (or (>= gidx (field p n_groups)) (>= row_base (field p hidden_dim))) ((return)))
      (decl kont_vpt_group_desc_t grp (ref groups gidx))
      (decl uint cnt (field grp count))
      (decl uint base_off (field grp offset))
      (decl
        kont_gpu_expert_pte_t
        pte
        (ref vpt (+ (* (field p layer_idx) (field p n_experts)) (field grp expert_id))))
      (decl uint dt_d (bit-and (shr (field pte dtype_flags) (u 16)) (u 255)))
      (decl uint n_blocks (shr (field p ffn_dim) (int 5)))
      (tg-array float m_sh 1024)
      (tg-array float wd_sh 1024)
      (tg-array uint bk_sh 32)
      (if (< tid (u 32))
        ((set! (ref bk_sh tid) (?: (< tid cnt) (ref sorted_bk (+ base_off tid)) (u 0)))))
      (tg-barrier)
      (decl uint n_strips (shr (+ cnt (u 7)) (u 3)))
      (decl simdgroup_float8x8 acc0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc2 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc3 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint local_row (shr tid (u 2)))
      (decl uint quarter (bit-and tid (u 3)))
      (decl uint global_row (+ row_base local_row))
      (for (decl uint blk_k (u 0)) (< blk_k n_blocks) (++ blk_k)
        (decl uint k_off (shl blk_k (u 5)))
        (decl uint m_iters (* n_strips (u 2)))
        (for (decl uint p_it (u 0)) (< p_it m_iters) (++ p_it)
          (decl uint mi (+ tid (* p_it (u 128))))
          (decl uint ti (shr mi (u 5)))
          (decl uint ci (bit-and mi (u 31)))
          (set!
            (ref m_sh mi)
            (?: (< ti cnt) (ref mid (+ (+ (* (ref bk_sh ti) (field p ffn_dim)) k_off) ci)) (f 0.0))))
        (call-stmt
          decode_quarter_block_to_tg
          (field pte down_ptr)
          dt_d
          global_row
          (field p hidden_dim)
          blk_k
          n_blocks
          local_row
          quarter
          wd_sh)
        (tg-barrier)
        (for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
          (decl simdgroup_float8x8 b_mat)
          (decl simdgroup_float8x8 a_mat)
          (call-stmt simdgroup_load b_mat wd_sh (int 32) (call ulong2 kk (* sg_id (u 8))) true)
          (call-stmt simdgroup_load a_mat m_sh (int 32) (call ulong2 kk (u 0)) false)
          (call-stmt simdgroup_multiply_accumulate acc0 a_mat b_mat acc0)
          (if (> n_strips (u 1))
            ((call-stmt simdgroup_load a_mat m_sh (int 32) (call ulong2 kk (u 8)) false)
              (call-stmt simdgroup_multiply_accumulate acc1 a_mat b_mat acc1)))
          (if (> n_strips (u 2))
            ((call-stmt simdgroup_load a_mat m_sh (int 32) (call ulong2 kk (u 16)) false)
              (call-stmt simdgroup_multiply_accumulate acc2 a_mat b_mat acc2)))
          (if (> n_strips (u 3))
            ((call-stmt simdgroup_load a_mat m_sh (int 32) (call ulong2 kk (u 24)) false)
              (call-stmt simdgroup_multiply_accumulate acc3 a_mat b_mat acc3))))
        (tg-barrier))
      (call-stmt
        simdgroup_store
        acc0
        (+ wd_sh (* (+ (* (u 0) (u 4)) sg_id) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (if (> n_strips (u 1))
        ((call-stmt
  simdgroup_store
  acc1
  (+ wd_sh (* (+ (* (u 1) (u 4)) sg_id) (u 64)))
  (int 8)
  (call ulong2 (int 0) (int 0))
  false)
          ))
      (if (> n_strips (u 2))
        ((call-stmt
  simdgroup_store
  acc2
  (+ wd_sh (* (+ (* (u 2) (u 4)) sg_id) (u 64)))
  (int 8)
  (call ulong2 (int 0) (int 0))
  false)
          ))
      (if (> n_strips (u 3))
        ((call-stmt
  simdgroup_store
  acc3
  (+ wd_sh (* (+ (* (u 3) (u 4)) sg_id) (u 64)))
  (int 8)
  (call ulong2 (int 0) (int 0))
  false)
          ))
      (tg-barrier)
      (for (decl uint s (u 0)) (< s n_strips) (++ s)
        (for (decl uint pass (u 0)) (< pass (u 2)) (++ pass)
          (decl uint elem (+ tid (* pass (u 128))))
          (decl uint sg (shr elem (u 6)))
          (decl uint rem (bit-and elem (u 63)))
          (decl uint t_idx (+ (* s (u 8)) (shr rem (u 3))))
          (decl uint r_loc (bit-and rem (u 7)))
          (decl uint out_row (+ (+ row_base (* sg (u 8))) r_loc))
          (if (and (< t_idx cnt) (< out_row (field p hidden_dim)))
            ((set!
  (ref out_bk (+ (* (ref bk_sh t_idx) (field p hidden_dim)) out_row))
  (ref wd_sh (+ (* s (u 256)) elem)))
              )))))
    (kernel kont_msl_vpt_q4_gate_up_coalesced (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
  ((const device float *) X_in (buffer 1))
  ((const device kont_vpt_group_desc_t *) groups (buffer 2))
  ((const device uint *) sorted_tok (buffer 3))
  ((const device uint *) sorted_bk (buffer 4))
  ((device float *) mid (buffer 5))
  ((constant kont_vpt_moe_params_t &) p (buffer 6))
  (uint2 tgid threadgroup_position_in_grid)
  (uint lane thread_index_in_simdgroup)
  (uint sg_id simdgroup_index_in_threadgroup))
      (decl uint gidx (field tgid y))
      (decl uint row (+ (* (field tgid x) (u 4)) sg_id))
      (if (or (>= gidx (field p n_groups)) (>= row (field p ffn_dim))) ((return)))
      (decl kont_vpt_group_desc_t grp (ref groups gidx))
      (decl uint cnt (field grp count))
      (decl uint base_off (field grp offset))
      (decl
        kont_gpu_expert_pte_t
        pte
        (ref vpt (+ (* (field p layer_idx) (field p n_experts)) (field grp expert_id))))
      (decl uint n_blocks (shr (field p hidden_dim) (int 5)))
      (decl uint row_bytes (* n_blocks (u 18)))
      (decl
        (const device uchar *)
        g_row
        (+ (field pte gate_ptr) (* (call ulong row) (call ulong row_bytes))))
      (decl (const device uchar *) u_row (+ (field pte up_ptr) (* (call ulong row) (call ulong row_bytes))))
      (array-decl float acc_g 16)
      (array-decl float acc_u 16)
      (array-decl uint tok_ids 16)
      (array-decl uint bk_ids 16)
      (for (decl uint c (u 0)) (< c cnt) (++ c)
        (set! (ref acc_g c) (f 0.0))
        (set! (ref acc_u c) (f 0.0))
        (set! (ref tok_ids c) (ref sorted_tok (+ base_off c)))
        (set! (ref bk_ids c) (ref sorted_bk (+ base_off c))))
      (for (decl uint b lane) (< b n_blocks) (+= b (u 32))
        (decl (const device uchar *) gb (+ g_row (* b (u 18))))
        (decl (const device uchar *) ub (+ u_row (* b (u 18))))
        (decl
          float
          dg
          (call
            float
            (call-t
              as_type
              (half)
              (call
                ushort
                (bit-or (call ushort (ref gb (int 0))) (shl (call ushort (ref gb (int 1))) (int 8)))))))
        (decl
          float
          du
          (call
            float
            (call-t
              as_type
              (half)
              (call
                ushort
                (bit-or (call ushort (ref ub (int 0))) (shl (call ushort (ref ub (int 1))) (int 8)))))))
        (array-decl uchar gp 16)
        (array-decl uchar up 16)
        (for (decl uint j (u 0)) (< j (u 16)) (++ j)
          (set! (ref gp j) (ref gb (+ (u 2) j)))
          (set! (ref up j) (ref ub (+ (u 2) j))))
        (decl uint x_blk_off (shl b (int 5)))
        (for (decl uint c (u 0)) (< c cnt) (++ c)
          (decl (const device float *) xb (+ (+ X_in (* (ref tok_ids c) (field p hidden_dim))) x_blk_off))
          (decl float sg (f 0.0))
          (decl float su (f 0.0))
          (for (decl uint j (u 0)) (< j (u 16)) (++ j)
            (decl float x0 (ref xb j))
            (decl float x1 (ref xb (+ j (u 16))))
            (set! sg (fma (call float (- (call int (bit-and (ref gp j) (u 15))) (int 8))) x0 sg))
            (set! sg (fma (call float (- (call int (shr (ref gp j) (int 4))) (int 8))) x1 sg))
            (set! su (fma (call float (- (call int (bit-and (ref up j) (u 15))) (int 8))) x0 su))
            (set! su (fma (call float (- (call int (shr (ref up j) (int 4))) (int 8))) x1 su)))
          (set! (ref acc_g c) (fma dg sg (ref acc_g c)))
          (set! (ref acc_u c) (fma du su (ref acc_u c)))))
      (for (decl uint c (u 0)) (< c cnt) (++ c)
        (decl float g (call simd_sum (ref acc_g c)))
        (decl float u (call simd_sum (ref acc_u c)))
        (if (== lane (u 0))
          ((decl
  float
  act
  (?:
    (== (field p act_kind) (u 1))
    (*
      (*
        (* (f 0.5) g)
        (+
          (f 1.0)
          (call
            tanh
            (call clamp (* (f 0.7978845608) (+ g (* (* (* (f 0.044715) g) g) g))) (neg (f 10.0)) (f 10.0)))))
      u)
    (* (/ g (+ (f 1.0) (call exp (neg g)))) u)))
            (set! (ref mid (+ (* (ref bk_ids c) (field p ffn_dim)) row)) act)))))
    (kernel kont_msl_vpt_q4_down_coalesced (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
  ((const device float *) mid (buffer 1))
  ((const device kont_vpt_group_desc_t *) groups (buffer 2))
  ((const device uint *) sorted_bk (buffer 3))
  ((device float *) out_bk (buffer 4))
  ((constant kont_vpt_moe_params_t &) p (buffer 5))
  (uint2 tgid threadgroup_position_in_grid)
  (uint lane thread_index_in_simdgroup)
  (uint sg_id simdgroup_index_in_threadgroup))
      (decl uint gidx (field tgid y))
      (decl uint row (+ (* (field tgid x) (u 4)) sg_id))
      (if (or (>= gidx (field p n_groups)) (>= row (field p hidden_dim))) ((return)))
      (decl kont_vpt_group_desc_t grp (ref groups gidx))
      (decl uint cnt (field grp count))
      (decl uint base_off (field grp offset))
      (decl
        kont_gpu_expert_pte_t
        pte
        (ref vpt (+ (* (field p layer_idx) (field p n_experts)) (field grp expert_id))))
      (decl uint n_blocks (shr (field p ffn_dim) (int 5)))
      (decl uint row_bytes (* n_blocks (u 18)))
      (decl
        (const device uchar *)
        d_row
        (+ (field pte down_ptr) (* (call ulong row) (call ulong row_bytes))))
      (array-decl float acc 16)
      (array-decl uint bk_ids 16)
      (for (decl uint c (u 0)) (< c cnt) (++ c)
        (set! (ref acc c) (f 0.0))
        (set! (ref bk_ids c) (ref sorted_bk (+ base_off c))))
      (for (decl uint b lane) (< b n_blocks) (+= b (u 32))
        (decl (const device uchar *) db (+ d_row (* b (u 18))))
        (decl
          float
          dd
          (call
            float
            (call-t
              as_type
              (half)
              (call
                ushort
                (bit-or (call ushort (ref db (int 0))) (shl (call ushort (ref db (int 1))) (int 8)))))))
        (array-decl uchar dp 16)
        (for (decl uint j (u 0)) (< j (u 16)) (++ j)
          (set! (ref dp j) (ref db (+ (u 2) j))))
        (decl uint m_blk_off (shl b (int 5)))
        (for (decl uint c (u 0)) (< c cnt) (++ c)
          (decl (const device float *) mb (+ (+ mid (* (ref bk_ids c) (field p ffn_dim))) m_blk_off))
          (decl float sd (f 0.0))
          (for (decl uint j (u 0)) (< j (u 16)) (++ j)
            (set! sd (fma (call float (- (call int (bit-and (ref dp j) (u 15))) (int 8))) (ref mb j) sd))
            (set!
              sd
              (fma (call float (- (call int (shr (ref dp j) (int 4))) (int 8))) (ref mb (+ j (u 16))) sd)))
          (set! (ref acc c) (fma dd sd (ref acc c)))))
      (for (decl uint c (u 0)) (< c cnt) (++ c)
        (decl float val (call simd_sum (ref acc c)))
        (if (== lane (u 0)) ((set! (ref out_bk (+ (* (ref bk_ids c) (field p hidden_dim)) row)) val)))))
    (kernel kont_msl_vpt_amx_fp16_k64_gu_m8 (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
  ((const device float *) X_in (buffer 1))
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
        (decl
          float4
          xv
          (?:
            (< xr cnt)
            (deref-cast
              (const device float4 *)
              (+ (+ (+ X_in (* (ref tok_sh xr) (field p hidden_dim))) k_off) xc4))
            (call float4 (f 0.0))))
        (set! (deref-cast (threadgroup half4 *) (+ (+ x_sh (* xr (u 72))) xc4)) (call half4 xv))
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
  (ref mid (+ (* (ref bk_sh t_idx) (field p ffn_dim)) out_row))
  (call half (call apply_moe_act (ref g_out elem) (ref u_out elem) (field p act_kind))))
            ))))
    (kernel kont_msl_vpt_amx_fp16_k64_dn_m8 (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
  ((const device half *) mid (buffer 1))
  ((const device kont_vpt_group_desc_t *) groups (buffer 2))
  ((const device uint *) sorted_bk (buffer 3))
  ((device half *) out_bk (buffer 4))
  ((constant kont_vpt_moe_params_t &) p (buffer 5))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg_id simdgroup_index_in_threadgroup))
      (decl uint gidx (field tgid y))
      (decl uint row_base (* (field tgid x) (u 32)))
      (if (or (>= gidx (field p n_groups)) (>= row_base (field p hidden_dim))) ((return)))
      (decl kont_vpt_group_desc_t grp (ref groups gidx))
      (decl uint cnt (field grp count))
      (decl uint base_off (field grp offset))
      (decl
        kont_gpu_expert_pte_t
        pte
        (ref vpt (+ (* (field p layer_idx) (field p n_experts)) (field grp expert_id))))
      (decl
        uint
        dt_d
        (?:
          (< kVptSpecDtype0 (u 255))
          kVptSpecDtype0
          (bit-and (shr (field pte dtype_flags) (u 16)) (u 255))))
      (decl uint n_k64 (shr (field p ffn_dim) (u 6)))
      (tg-array float4 m_raw 72)
      (tg-array float4 wd_raw 288)
      (tg-array uint bk_sh 8)
      (decl (threadgroup half *) m_sh (cast (threadgroup half *) m_raw))
      (decl (threadgroup half *) wd_sh (cast (threadgroup half *) wd_raw))
      (if (< tid (u 8))
        ((set! (ref bk_sh tid) (?: (< tid cnt) (ref sorted_bk (+ base_off tid)) (u 0)))))
      (tg-barrier)
      (decl simdgroup_float8x8 acc0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint local_row (shr tid (u 2)))
      (decl uint quarter (bit-and tid (u 3)))
      (decl uint global_row (+ row_base local_row))
      (decl uint mr (shr tid (u 4)))
      (decl uint mc4 (shl (bit-and tid (u 15)) (u 2)))
      (for (decl uint kp (u 0)) (< kp n_k64) (++ kp)
        (decl uint k_off (shl kp (u 6)))
        (set!
          (deref-cast (threadgroup half4 *) (+ (+ m_sh (* mr (u 72))) mc4))
          (?:
            (< mr cnt)
            (deref-cast
              (const device half4 *)
              (+ (+ (+ mid (* (ref bk_sh mr) (field p ffn_dim))) k_off) mc4))
            (call half4 (half 0.0))))
        (call-stmt
          decode_k64_pair_to_half_tg
          (field pte down_ptr)
          dt_d
          global_row
          (field p hidden_dim)
          kp
          n_k64
          local_row
          quarter
          wd_sh)
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
          (decl simdgroup_half8x8 a_mat)
          (decl simdgroup_half8x8 b_mat)
          (call-stmt simdgroup_load a_mat m_sh (int 72) (call ulong2 kk (u 0)) false)
          (call-stmt simdgroup_load b_mat wd_sh (int 72) (call ulong2 kk (* sg_id (u 8))) true)
          (call-stmt simdgroup_multiply_accumulate acc0 a_mat b_mat acc0))
        (tg-barrier))
      (decl (threadgroup float *) d_out (cast (threadgroup float *) wd_raw))
      (call-stmt
        simdgroup_store
        acc0
        (+ d_out (* sg_id (u 64)))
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
        (if (and (< t_idx cnt) (< out_row (field p hidden_dim)))
          ((set! (ref out_bk (+ (* (ref bk_sh t_idx) (field p hidden_dim)) out_row)) (call half (ref d_out elem)))
            ))))
    (kernel kont_msl_vpt_amx_fp16_k64_gu_m16 (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
  ((const device float *) X_in (buffer 1))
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
      (tg-array float4 x_raw 144)
      (tg-array float4 wg_raw 288)
      (tg-array float4 wu_raw 288)
      (tg-array uint tok_sh 16)
      (tg-array uint bk_sh 16)
      (decl (threadgroup half *) x_sh (cast (threadgroup half *) x_raw))
      (decl (threadgroup half *) wg_sh (cast (threadgroup half *) wg_raw))
      (decl (threadgroup half *) wu_sh (cast (threadgroup half *) wu_raw))
      (if (< tid (u 16))
        ((set! (ref tok_sh tid) (?: (< tid cnt) (ref sorted_tok (+ base_off tid)) (u 0)))
          (set! (ref bk_sh tid) (?: (< tid cnt) (ref sorted_bk (+ base_off tid)) (u 0)))))
      (tg-barrier)
      (decl uint n_strips (shr (+ cnt (u 7)) (u 3)))
      (decl simdgroup_float8x8 acc_g0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc_g1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc_u0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc_u1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint local_row (shr tid (u 2)))
      (decl uint quarter (bit-and tid (u 3)))
      (decl uint global_row (+ row_base local_row))
      (decl uint xr0 (shr tid (u 4)))
      (decl uint xc4 (shl (bit-and tid (u 15)) (u 2)))
      (for (decl uint kp (u 0)) (< kp n_k64) (++ kp)
        (decl uint k_off (shl kp (u 6)))
        (decl
          float4
          xv0
          (?:
            (< xr0 cnt)
            (deref-cast
              (const device float4 *)
              (+ (+ (+ X_in (* (ref tok_sh xr0) (field p hidden_dim))) k_off) xc4))
            (call float4 (f 0.0))))
        (set! (deref-cast (threadgroup half4 *) (+ (+ x_sh (* xr0 (u 72))) xc4)) (call half4 xv0))
        (if (> n_strips (u 1))
          ((decl uint xr1 (+ xr0 (u 8)))
            (decl
              float4
              xv1
              (?:
                (< xr1 cnt)
                (deref-cast
                  (const device float4 *)
                  (+ (+ (+ X_in (* (ref tok_sh xr1) (field p hidden_dim))) k_off) xc4))
                (call float4 (f 0.0))))
            (set! (deref-cast (threadgroup half4 *) (+ (+ x_sh (* xr1 (u 72))) xc4)) (call half4 xv1))))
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
          (decl simdgroup_half8x8 bg_mat)
          (decl simdgroup_half8x8 bu_mat)
          (decl simdgroup_half8x8 a_mat)
          (call-stmt simdgroup_load bg_mat wg_sh (int 72) (call ulong2 kk (* sg_id (u 8))) true)
          (call-stmt simdgroup_load bu_mat wu_sh (int 72) (call ulong2 kk (* sg_id (u 8))) true)
          (call-stmt simdgroup_load a_mat x_sh (int 72) (call ulong2 kk (u 0)) false)
          (call-stmt simdgroup_multiply_accumulate acc_g0 a_mat bg_mat acc_g0)
          (call-stmt simdgroup_multiply_accumulate acc_u0 a_mat bu_mat acc_u0)
          (if (> n_strips (u 1))
            ((call-stmt simdgroup_load a_mat x_sh (int 72) (call ulong2 kk (u 8)) false)
              (call-stmt simdgroup_multiply_accumulate acc_g1 a_mat bg_mat acc_g1)
              (call-stmt simdgroup_multiply_accumulate acc_u1 a_mat bu_mat acc_u1))))
        (tg-barrier))
      (decl (threadgroup float *) g_out (cast (threadgroup float *) wg_raw))
      (decl (threadgroup float *) u_out (cast (threadgroup float *) wu_raw))
      (call-stmt
        simdgroup_store
        acc_g0
        (+ g_out (* (+ (* (u 0) (u 4)) sg_id) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        acc_u0
        (+ u_out (* (+ (* (u 0) (u 4)) sg_id) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (if (> n_strips (u 1))
        ((call-stmt
  simdgroup_store
  acc_g1
  (+ g_out (* (+ (* (u 1) (u 4)) sg_id) (u 64)))
  (int 8)
  (call ulong2 (int 0) (int 0))
  false)
          (call-stmt
            simdgroup_store
            acc_u1
            (+ u_out (* (+ (* (u 1) (u 4)) sg_id) (u 64)))
            (int 8)
            (call ulong2 (int 0) (int 0))
            false)))
      (tg-barrier)
      (for (decl uint s (u 0)) (< s n_strips) (++ s)
        (for (decl uint pass (u 0)) (< pass (u 2)) (++ pass)
          (decl uint elem (+ tid (* pass (u 128))))
          (decl uint sg (shr elem (u 6)))
          (decl uint rem (bit-and elem (u 63)))
          (decl uint t_idx (+ (* s (u 8)) (shr rem (u 3))))
          (decl uint r_loc (bit-and rem (u 7)))
          (decl uint out_row (+ (+ row_base (* sg (u 8))) r_loc))
          (if (and (< t_idx cnt) (< out_row (field p ffn_dim)))
            ((decl uint idx (+ (* s (u 256)) elem))
              (set!
                (ref mid (+ (* (ref bk_sh t_idx) (field p ffn_dim)) out_row))
                (call half (call apply_moe_act (ref g_out idx) (ref u_out idx) (field p act_kind)))))))))))
