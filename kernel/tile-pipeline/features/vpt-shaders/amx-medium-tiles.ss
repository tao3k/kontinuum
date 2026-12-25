;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure Homoiconic c-ast S-exprs: VPT Metal Shader Bundle (amx-medium-tiles) (ZERO raw MSL strings).

(export emit-vpt-amx-medium-tiles-ast)

(def (emit-vpt-amx-medium-tiles-ast)
  '(
    (kernel kont_msl_vpt_amx_fp16_k64_dn_m16 (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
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
      (tg-array float4 m_raw 144)
      (tg-array float4 wd_raw 288)
      (tg-array uint bk_sh 16)
      (decl (threadgroup half *) m_sh (cast (threadgroup half *) m_raw))
      (decl (threadgroup half *) wd_sh (cast (threadgroup half *) wd_raw))
      (if (< tid (u 16))
        ((set! (ref bk_sh tid) (?: (< tid cnt) (ref sorted_bk (+ base_off tid)) (u 0)))))
      (tg-barrier)
      (decl uint n_strips (shr (+ cnt (u 7)) (u 3)))
      (decl simdgroup_float8x8 acc0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint local_row (shr tid (u 2)))
      (decl uint quarter (bit-and tid (u 3)))
      (decl uint global_row (+ row_base local_row))
      (decl uint mr0 (shr tid (u 4)))
      (decl uint mc4 (shl (bit-and tid (u 15)) (u 2)))
      (for (decl uint kp (u 0)) (< kp n_k64) (++ kp)
        (decl uint k_off (shl kp (u 6)))
        (set!
          (deref-cast (threadgroup half4 *) (+ (+ m_sh (* mr0 (u 72))) mc4))
          (?:
            (< mr0 cnt)
            (deref-cast
              (const device half4 *)
              (+ (+ (+ mid (* (ref bk_sh mr0) (field p ffn_dim))) k_off) mc4))
            (call half4 (half 0.0))))
        (if (> n_strips (u 1))
          ((decl uint mr1 (+ mr0 (u 8)))
            (set!
              (deref-cast (threadgroup half4 *) (+ (+ m_sh (* mr1 (u 72))) mc4))
              (?:
                (< mr1 cnt)
                (deref-cast
                  (const device half4 *)
                  (+ (+ (+ mid (* (ref bk_sh mr1) (field p ffn_dim))) k_off) mc4))
                (call half4 (half 0.0))))))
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
          (decl simdgroup_half8x8 b_mat)
          (decl simdgroup_half8x8 a_mat)
          (call-stmt simdgroup_load b_mat wd_sh (int 72) (call ulong2 kk (* sg_id (u 8))) true)
          (call-stmt simdgroup_load a_mat m_sh (int 72) (call ulong2 kk (u 0)) false)
          (call-stmt simdgroup_multiply_accumulate acc0 a_mat b_mat acc0)
          (if (> n_strips (u 1))
            ((call-stmt simdgroup_load a_mat m_sh (int 72) (call ulong2 kk (u 8)) false)
              (call-stmt simdgroup_multiply_accumulate acc1 a_mat b_mat acc1))))
        (tg-barrier))
      (decl (threadgroup float *) d_out (cast (threadgroup float *) wd_raw))
      (call-stmt
        simdgroup_store
        acc0
        (+ d_out (* (+ (* (u 0) (u 4)) sg_id) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (if (> n_strips (u 1))
        ((call-stmt
  simdgroup_store
  acc1
  (+ d_out (* (+ (* (u 1) (u 4)) sg_id) (u 64)))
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
  (call half (ref d_out (+ (* s (u 256)) elem))))
              )))))
    (kernel kont_msl_vpt_amx_fp16_k64_gu_m32 (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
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
      (decl uint row_base (* (field tgid x) (u 16)))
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
      (tg-array float4 x_raw 288)
      (tg-array float4 wg_raw 144)
      (tg-array float4 wu_raw 144)
      (tg-array uint tok_sh 32)
      (tg-array uint bk_sh 32)
      (decl (threadgroup half *) x_sh (cast (threadgroup half *) x_raw))
      (decl (threadgroup half *) wg_sh (cast (threadgroup half *) wg_raw))
      (decl (threadgroup half *) wu_sh (cast (threadgroup half *) wu_raw))
      (if (< tid (u 32))
        ((set! (ref tok_sh tid) (?: (< tid cnt) (* (ref sorted_tok (+ base_off tid)) (field p hidden_dim)) (u 0)))
          (set! (ref bk_sh tid) (?: (< tid cnt) (ref sorted_bk (+ base_off tid)) (u 0)))))
      (tg-barrier)
      (decl uint n_strips (shr (+ cnt (u 7)) (u 3)))
      (decl uint m_off (* sg_id (u 8)))
      (decl bool sg_active (< m_off cnt))
      (decl simdgroup_float8x8 ag0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 ag1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 au0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 au1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint local_row (shr tid (u 3)))
      (decl uint oct (bit-and tid (u 7)))
      (decl uint global_row (+ row_base local_row))
      (decl uint xr0 (shr tid (u 4)))
      (decl uint xc4 (shl (bit-and tid (u 15)) (u 2)))
      (for (decl uint kp (u 0)) (< kp n_k64) (++ kp)
        (decl uint k_off (shl kp (u 6)))
        (for (decl uint s (u 0)) (< s n_strips) (++ s)
          (decl uint xr (+ (* s (u 8)) xr0))
          (decl
            float4
            xv
            (?:
              (< xr cnt)
              (deref-cast (const device float4 *) (+ (+ (+ X_in (ref tok_sh xr)) k_off) xc4))
              (call float4 (f 0.0))))
          (set! (deref-cast (threadgroup half4 *) (+ (+ x_sh (* xr (u 72))) xc4)) (call half4 xv)))
        (call-stmt
          decode_k64_octant_to_half_tg
          (field pte gate_ptr)
          dt_g
          global_row
          (field p ffn_dim)
          kp
          n_k64
          local_row
          oct
          wg_sh)
        (call-stmt
          decode_k64_octant_to_half_tg
          (field pte up_ptr)
          dt_u
          global_row
          (field p ffn_dim)
          kp
          n_k64
          local_row
          oct
          wu_sh)
        (tg-barrier)
        (if sg_active
          ((pragma-unroll)
            (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
              (decl simdgroup_half8x8 a)
              (decl simdgroup_half8x8 bg0)
              (decl simdgroup_half8x8 bg1)
              (decl simdgroup_half8x8 bu0)
              (decl simdgroup_half8x8 bu1)
              (call-stmt simdgroup_load a x_sh (int 72) (call ulong2 kk m_off) false)
              (call-stmt simdgroup_load bg0 wg_sh (int 72) (call ulong2 kk (u 0)) true)
              (call-stmt simdgroup_load bg1 wg_sh (int 72) (call ulong2 kk (u 8)) true)
              (call-stmt simdgroup_load bu0 wu_sh (int 72) (call ulong2 kk (u 0)) true)
              (call-stmt simdgroup_load bu1 wu_sh (int 72) (call ulong2 kk (u 8)) true)
              (call-stmt simdgroup_multiply_accumulate ag0 a bg0 ag0)
              (call-stmt simdgroup_multiply_accumulate ag1 a bg1 ag1)
              (call-stmt simdgroup_multiply_accumulate au0 a bu0 au0)
              (call-stmt simdgroup_multiply_accumulate au1 a bu1 au1))))
        (tg-barrier))
      (decl (threadgroup float *) g_out (cast (threadgroup float *) x_raw))
      (decl (threadgroup float *) u_out (+ g_out (u 512)))
      (if sg_active
        ((call-stmt
  simdgroup_store
  ag0
  (+ g_out (* (+ (* sg_id (u 2)) (u 0)) (u 64)))
  (int 8)
  (call ulong2 (int 0) (int 0))
  false)
          (call-stmt
            simdgroup_store
            ag1
            (+ g_out (* (+ (* sg_id (u 2)) (u 1)) (u 64)))
            (int 8)
            (call ulong2 (int 0) (int 0))
            false)
          (call-stmt
            simdgroup_store
            au0
            (+ u_out (* (+ (* sg_id (u 2)) (u 0)) (u 64)))
            (int 8)
            (call ulong2 (int 0) (int 0))
            false)
          (call-stmt
            simdgroup_store
            au1
            (+ u_out (* (+ (* sg_id (u 2)) (u 1)) (u 64)))
            (int 8)
            (call ulong2 (int 0) (int 0))
            false)))
      (tg-barrier)
      (scope
        (decl uint elem (shl tid (u 2)))
        (decl uint sgi (shr elem (u 7)))
        (decl uint tile (bit-and (shr elem (u 6)) (u 1)))
        (decl uint rem (bit-and elem (u 63)))
        (decl uint t_idx (+ (* sgi (u 8)) (shr rem (u 3))))
        (decl uint out_row (+ (+ row_base (* tile (u 8))) (bit-and rem (u 7))))
        (if (and (< t_idx cnt) (< out_row (field p ffn_dim)))
          ((set!
  (deref-cast (device half4 *) (+ (+ mid (* (ref bk_sh t_idx) (field p ffn_dim))) out_row))
  (call
    half4
    (call
      apply_moe_act4
      (deref-cast (threadgroup float4 *) (+ g_out elem))
      (deref-cast (threadgroup float4 *) (+ u_out elem))
      (field p act_kind))))
            ))))
    (kernel kont_msl_vpt_amx_fp16_k64_dn_m32 (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
  ((const device half *) mid (buffer 1))
  ((const device kont_vpt_group_desc_t *) groups (buffer 2))
  ((const device uint *) sorted_bk (buffer 3))
  ((device half *) out_bk (buffer 4))
  ((constant kont_vpt_moe_params_t &) p (buffer 5))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg_id simdgroup_index_in_threadgroup))
      (decl uint gidx (field tgid y))
      (decl uint row_base (* (field tgid x) (u 16)))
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
      (tg-array float4 m_raw 288)
      (tg-array float4 wd_raw 144)
      (tg-array uint bk_sh 32)
      (decl (threadgroup half *) m_sh (cast (threadgroup half *) m_raw))
      (decl (threadgroup half *) wd_sh (cast (threadgroup half *) wd_raw))
      (if (< tid (u 32))
        ((set! (ref bk_sh tid) (?: (< tid cnt) (ref sorted_bk (+ base_off tid)) (u 0)))))
      (tg-barrier)
      (decl uint n_strips (shr (+ cnt (u 7)) (u 3)))
      (decl uint m_off (* sg_id (u 8)))
      (decl bool sg_active (< m_off cnt))
      (decl simdgroup_float8x8 a0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 a1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint local_row (shr tid (u 3)))
      (decl uint oct (bit-and tid (u 7)))
      (decl uint global_row (+ row_base local_row))
      (decl uint mr0 (shr tid (u 4)))
      (decl uint mc4 (shl (bit-and tid (u 15)) (u 2)))
      (for (decl uint kp (u 0)) (< kp n_k64) (++ kp)
        (decl uint k_off (shl kp (u 6)))
        (for (decl uint s (u 0)) (< s n_strips) (++ s)
          (decl uint mr (+ (* s (u 8)) mr0))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ m_sh (* mr (u 72))) mc4))
            (?:
              (< mr cnt)
              (deref-cast
                (const device half4 *)
                (+ (+ (+ mid (* (ref bk_sh mr) (field p ffn_dim))) k_off) mc4))
              (call half4 (half 0.0)))))
        (call-stmt
          decode_k64_octant_to_half_tg
          (field pte down_ptr)
          dt_d
          global_row
          (field p hidden_dim)
          kp
          n_k64
          local_row
          oct
          wd_sh)
        (tg-barrier)
        (if sg_active
          ((pragma-unroll)
            (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
              (decl simdgroup_half8x8 a)
              (decl simdgroup_half8x8 b0)
              (decl simdgroup_half8x8 b1)
              (call-stmt simdgroup_load a m_sh (int 72) (call ulong2 kk m_off) false)
              (call-stmt simdgroup_load b0 wd_sh (int 72) (call ulong2 kk (u 0)) true)
              (call-stmt simdgroup_load b1 wd_sh (int 72) (call ulong2 kk (u 8)) true)
              (call-stmt simdgroup_multiply_accumulate a0 a b0 a0)
              (call-stmt simdgroup_multiply_accumulate a1 a b1 a1))))
        (tg-barrier))
      (decl (threadgroup float *) d_out (cast (threadgroup float *) m_raw))
      (if sg_active
        ((call-stmt
  simdgroup_store
  a0
  (+ d_out (* (+ (* sg_id (u 2)) (u 0)) (u 64)))
  (int 8)
  (call ulong2 (int 0) (int 0))
  false)
          (call-stmt
            simdgroup_store
            a1
            (+ d_out (* (+ (* sg_id (u 2)) (u 1)) (u 64)))
            (int 8)
            (call ulong2 (int 0) (int 0))
            false)))
      (tg-barrier)
      (scope
        (decl uint elem (shl tid (u 2)))
        (decl uint sgi (shr elem (u 7)))
        (decl uint tile (bit-and (shr elem (u 6)) (u 1)))
        (decl uint rem (bit-and elem (u 63)))
        (decl uint t_idx (+ (* sgi (u 8)) (shr rem (u 3))))
        (decl uint out_row (+ (+ row_base (* tile (u 8))) (bit-and rem (u 7))))
        (if (and (< t_idx cnt) (< out_row (field p hidden_dim)))
          ((set!
  (deref-cast (device half4 *) (+ (+ out_bk (* (ref bk_sh t_idx) (field p hidden_dim))) out_row))
  (call half4 (deref-cast (threadgroup float4 *) (+ d_out elem))))
            ))))
    (kernel kont_msl_vpt_amx_fp16_k64_gu_m64 (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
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
      (tg-array float4 x_raw 576)
      (tg-array float4 wg_raw 288)
      (tg-array float4 wu_raw 288)
      (tg-array uint tok_sh 64)
      (tg-array uint bk_sh 64)
      (decl (threadgroup half *) x_sh (cast (threadgroup half *) x_raw))
      (decl (threadgroup half *) wg_sh (cast (threadgroup half *) wg_raw))
      (decl (threadgroup half *) wu_sh (cast (threadgroup half *) wu_raw))
      (if (< tid (u 64))
        ((set! (ref tok_sh tid) (?: (< tid cnt) (* (ref sorted_tok (+ base_off tid)) (field p hidden_dim)) (u 0)))
          (set! (ref bk_sh tid) (?: (< tid cnt) (ref sorted_bk (+ base_off tid)) (u 0)))))
      (tg-barrier)
      (decl uint sg_m (shr sg_id (u 1)))
      (decl uint sg_n (bit-and sg_id (u 1)))
      (decl uint m0 (* sg_m (u 16)))
      (decl uint m1 (+ m0 (u 8)))
      (decl uint n0 (* sg_n (u 16)))
      (decl uint n1 (+ n0 (u 8)))
      (decl simdgroup_float8x8 ag00 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 ag01 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 ag10 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 ag11 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 au00 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 au01 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 au10 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 au11 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint local_row (shr tid (u 3)))
      (decl uint oct (bit-and tid (u 7)))
      (decl uint global_row (+ row_base local_row))
      (decl uint xr0 (shr tid (u 4)))
      (decl uint xc4 (shl (bit-and tid (u 15)) (u 2)))
      (for (decl uint kp (u 0)) (< kp n_k64) (++ kp)
        (decl uint k_off (shl kp (u 6)))
        (pragma-unroll)
        (for (decl uint s (u 0)) (< s (u 4)) (++ s)
          (decl uint xr (+ (* s (u 16)) xr0))
          (decl
            float4
            xv
            (?:
              (< xr cnt)
              (deref-cast (const device float4 *) (+ (+ (+ X_in (ref tok_sh xr)) k_off) xc4))
              (call float4 (f 0.0))))
          (set! (deref-cast (threadgroup half4 *) (+ (+ x_sh (* xr (u 72))) xc4)) (call half4 xv)))
        (call-stmt
          decode_k64_octant_to_half_tg
          (field pte gate_ptr)
          dt_g
          global_row
          (field p ffn_dim)
          kp
          n_k64
          local_row
          oct
          wg_sh)
        (call-stmt
          decode_k64_octant_to_half_tg
          (field pte up_ptr)
          dt_u
          global_row
          (field p ffn_dim)
          kp
          n_k64
          local_row
          oct
          wu_sh)
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
          (decl simdgroup_half8x8 a0)
          (decl simdgroup_half8x8 a1)
          (decl simdgroup_half8x8 bg0)
          (decl simdgroup_half8x8 bg1)
          (decl simdgroup_half8x8 bu0)
          (decl simdgroup_half8x8 bu1)
          (call-stmt simdgroup_load a0 x_sh (int 72) (call ulong2 kk m0) false)
          (call-stmt simdgroup_load a1 x_sh (int 72) (call ulong2 kk m1) false)
          (call-stmt simdgroup_load bg0 wg_sh (int 72) (call ulong2 kk n0) true)
          (call-stmt simdgroup_load bg1 wg_sh (int 72) (call ulong2 kk n1) true)
          (call-stmt simdgroup_load bu0 wu_sh (int 72) (call ulong2 kk n0) true)
          (call-stmt simdgroup_load bu1 wu_sh (int 72) (call ulong2 kk n1) true)
          (call-stmt simdgroup_multiply_accumulate ag00 a0 bg0 ag00)
          (call-stmt simdgroup_multiply_accumulate ag01 a0 bg1 ag01)
          (call-stmt simdgroup_multiply_accumulate ag10 a1 bg0 ag10)
          (call-stmt simdgroup_multiply_accumulate ag11 a1 bg1 ag11)
          (call-stmt simdgroup_multiply_accumulate au00 a0 bu0 au00)
          (call-stmt simdgroup_multiply_accumulate au01 a0 bu1 au01)
          (call-stmt simdgroup_multiply_accumulate au10 a1 bu0 au10)
          (call-stmt simdgroup_multiply_accumulate au11 a1 bu1 au11))
        (tg-barrier))
      (decl (threadgroup float *) g_out (cast (threadgroup float *) x_raw))
      (decl
        (threadgroup float *)
        u_half
        (?: (== sg_n (u 0)) (cast (threadgroup float *) wg_raw) (cast (threadgroup float *) wu_raw)))
      (call-stmt
        simdgroup_store
        ag00
        (+ g_out (* (+ (* sg_id (u 4)) (u 0)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        ag01
        (+ g_out (* (+ (* sg_id (u 4)) (u 1)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        ag10
        (+ g_out (* (+ (* sg_id (u 4)) (u 2)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        ag11
        (+ g_out (* (+ (* sg_id (u 4)) (u 3)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        au00
        (+ u_half (* (+ (* sg_m (u 4)) (u 0)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        au01
        (+ u_half (* (+ (* sg_m (u 4)) (u 1)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        au10
        (+ u_half (* (+ (* sg_m (u 4)) (u 2)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        au11
        (+ u_half (* (+ (* sg_m (u 4)) (u 3)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (tg-barrier)
      (for (decl uint pass (u 0)) (< pass (u 2)) (++ pass)
        (decl uint elem (shl (+ tid (* pass (u 256))) (u 2)))
        (decl uint sgi (shr elem (u 8)))
        (decl uint blk (bit-and (shr elem (u 6)) (u 3)))
        (decl uint rem (bit-and elem (u 63)))
        (decl uint sm (shr sgi (u 1)))
        (decl uint sn (bit-and sgi (u 1)))
        (decl uint t_idx (+ (+ (* sm (u 16)) (* (shr blk (u 1)) (u 8))) (shr rem (u 3))))
        (decl
          uint
          out_row
          (+ (+ (+ row_base (* sn (u 16))) (* (bit-and blk (u 1)) (u 8))) (bit-and rem (u 7))))
        (if (and (< t_idx cnt) (< out_row (field p ffn_dim)))
          ((decl float4 gv (deref-cast (threadgroup float4 *) (+ g_out elem)))
            (decl uint uoff (+ (* (+ (* sm (u 4)) blk) (u 64)) rem))
            (decl
              float4
              uv
              (?:
                (== sn (u 0))
                (deref-cast (threadgroup float4 *) (+ (cast (threadgroup float *) wg_raw) uoff))
                (deref-cast (threadgroup float4 *) (+ (cast (threadgroup float *) wu_raw) uoff))))
            (set!
              (deref-cast (device half4 *) (+ (+ mid (* (ref bk_sh t_idx) (field p ffn_dim))) out_row))
              (call half4 (call apply_moe_act4 gv uv (field p act_kind))))))))))
