;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure Homoiconic c-ast S-exprs: VPT Metal Shader Bundle (amx-large-and-group-coalesce) (ZERO raw MSL strings).

(export emit-vpt-amx-large-and-group-coalesce-ast)

(def (emit-vpt-amx-large-and-group-coalesce-ast)
  '(
    (kernel kont_msl_vpt_amx_fp16_k64_dn_m64 (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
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
      (tg-array float4 m_raw 576)
      (tg-array float4 wd_raw 288)
      (tg-array uint bk_sh 64)
      (decl (threadgroup half *) m_sh (cast (threadgroup half *) m_raw))
      (decl (threadgroup half *) wd_sh (cast (threadgroup half *) wd_raw))
      (if (< tid (u 64))
        ((set! (ref bk_sh tid) (?: (< tid cnt) (ref sorted_bk (+ base_off tid)) (u 0)))))
      (tg-barrier)
      (decl uint sg_m (shr sg_id (u 1)))
      (decl uint sg_n (bit-and sg_id (u 1)))
      (decl uint m0 (* sg_m (u 16)))
      (decl uint m1 (+ m0 (u 8)))
      (decl uint n0 (* sg_n (u 16)))
      (decl uint n1 (+ n0 (u 8)))
      (decl simdgroup_float8x8 a00 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 a01 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 a10 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 a11 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint local_row (shr tid (u 3)))
      (decl uint oct (bit-and tid (u 7)))
      (decl uint global_row (+ row_base local_row))
      (decl uint mr0 (shr tid (u 4)))
      (decl uint mc4 (shl (bit-and tid (u 15)) (u 2)))
      (for (decl uint kp (u 0)) (< kp n_k64) (++ kp)
        (decl uint k_off (shl kp (u 6)))
        (pragma-unroll)
        (for (decl uint s (u 0)) (< s (u 4)) (++ s)
          (decl uint mr (+ (* s (u 16)) mr0))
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
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
          (decl simdgroup_half8x8 a0)
          (decl simdgroup_half8x8 a1)
          (decl simdgroup_half8x8 b0)
          (decl simdgroup_half8x8 b1)
          (call-stmt simdgroup_load a0 m_sh (int 72) (call ulong2 kk m0) false)
          (call-stmt simdgroup_load a1 m_sh (int 72) (call ulong2 kk m1) false)
          (call-stmt simdgroup_load b0 wd_sh (int 72) (call ulong2 kk n0) true)
          (call-stmt simdgroup_load b1 wd_sh (int 72) (call ulong2 kk n1) true)
          (call-stmt simdgroup_multiply_accumulate a00 a0 b0 a00)
          (call-stmt simdgroup_multiply_accumulate a01 a0 b1 a01)
          (call-stmt simdgroup_multiply_accumulate a10 a1 b0 a10)
          (call-stmt simdgroup_multiply_accumulate a11 a1 b1 a11))
        (tg-barrier))
      (decl (threadgroup float *) d_out (cast (threadgroup float *) m_raw))
      (call-stmt
        simdgroup_store
        a00
        (+ d_out (* (+ (* sg_id (u 4)) (u 0)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        a01
        (+ d_out (* (+ (* sg_id (u 4)) (u 1)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        a10
        (+ d_out (* (+ (* sg_id (u 4)) (u 2)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        a11
        (+ d_out (* (+ (* sg_id (u 4)) (u 3)) (u 64)))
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
        (if (and (< t_idx cnt) (< out_row (field p hidden_dim)))
          ((set!
  (deref-cast (device half4 *) (+ (+ out_bk (* (ref bk_sh t_idx) (field p hidden_dim))) out_row))
  (call half4 (deref-cast (threadgroup float4 *) (+ d_out elem))))
            ))))
    (struct kont_vpt_coalesce_params_t
      (uint layer_start)
      (uint n_experts)
      (uint batch_tokens)
      (uint top_k)
      (uint hidden_dim)
      (uint ffn_dim)
      (uint act_kind)
      (uint group_cap)
      (uint tg_x_gu)
      (uint tg_x_dn))
    (struct kont_vpt_indirect_args_t
      (uint x)
      (uint y)
      (uint z))
    (kernel kont_msl_vpt_gpu_coalesce_groups (((const device uint *) all_ids (buffer 0))
  ((device kont_vpt_group_desc_t *) all_grps (buffer 1))
  ((device uint *) all_stok (buffer 2))
  ((device uint *) all_sbk (buffer 3))
  ((device kont_vpt_indirect_args_t *) out_indirect (buffer 4))
  ((device kont_vpt_moe_params_t *) out_params (buffer 5))
  ((constant kont_vpt_coalesce_params_t &) cp (buffer 6))
  (uint tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup))
      (decl uint li tgid)
      (decl uint pairs (* (field cp batch_tokens) (field cp top_k)))
      (decl (const device uint *) l_ids (+ all_ids (* (call ulong li) (call ulong pairs))))
      (decl (device kont_vpt_group_desc_t *) l_grps (+ all_grps (* (call ulong li) (ul 512))))
      (decl (device uint *) l_stok (+ all_stok (* (call ulong li) (ul 4096))))
      (decl (device uint *) l_sbk (+ all_sbk (* (call ulong li) (ul 4096))))
      (tg-array atomic_uint tg_counts 512)
      (tg-array atomic_uint tg_cur 512)
      (tg-array uint tg_cnt 512)
      (tg-array uint tg_off 512)
      (tg-array uint tg_goff 512)
      (decl (threadgroup uint) tg_total_groups)
      (call-stmt atomic_store_explicit (addr (ref tg_counts tid)) (u 0) memory_order_relaxed)
      (call-stmt atomic_store_explicit (addr (ref tg_counts (+ tid (u 256)))) (u 0) memory_order_relaxed)
      (tg-barrier)
      (for (decl uint s tid) (< s pairs) (+= s (u 256))
        (decl uint e (ref l_ids s))
        (if (< e (field cp n_experts))
          ((call-stmt atomic_fetch_add_explicit (addr (ref tg_counts e)) (u 1) memory_order_relaxed))))
      (tg-barrier)
      (set! (ref tg_cnt tid) (call atomic_load_explicit (addr (ref tg_counts tid)) memory_order_relaxed))
      (set!
        (ref tg_cnt (+ tid (u 256)))
        (call atomic_load_explicit (addr (ref tg_counts (+ tid (u 256)))) memory_order_relaxed))
      (tg-barrier)
      (if (== tid (u 0))
        ((decl uint off (u 0))
          (decl uint goff (u 0))
          (for (decl uint e (u 0)) (< e (field cp n_experts)) (++ e)
            (decl uint c (ref tg_cnt e))
            (set! (ref tg_off e) off)
            (set! (ref tg_goff e) goff)
            (+= off c)
            (if (> c (u 0)) ((+= goff (/ (- (+ c (field cp group_cap)) (u 1)) (field cp group_cap))))))
          (set! tg_total_groups (?: (> goff (u 512)) (u 512) goff))))
      (tg-barrier)
      (call-stmt atomic_store_explicit (addr (ref tg_cur tid)) (ref tg_off tid) memory_order_relaxed)
      (call-stmt
        atomic_store_explicit
        (addr (ref tg_cur (+ tid (u 256))))
        (ref tg_off (+ tid (u 256)))
        memory_order_relaxed)
      (tg-barrier)
      (for (decl uint s tid) (< s pairs) (+= s (u 256))
        (decl uint e (ref l_ids s))
        (if (< e (field cp n_experts))
          ((decl uint dst (call atomic_fetch_add_explicit (addr (ref tg_cur e)) (u 1) memory_order_relaxed))
            (set! (ref l_stok dst) (/ s (field cp top_k)))
            (set! (ref l_sbk dst) s))))
      (for (decl uint e tid) (< e (field cp n_experts)) (+= e (u 256))
        (decl uint rem (ref tg_cnt e))
        (decl uint off (ref tg_off e))
        (decl uint g (ref tg_goff e))
        (while (and (> rem (u 0)) (< g (u 512)))
          (decl uint take (?: (> rem (field cp group_cap)) (field cp group_cap) rem))
          (set! (ref l_grps g) (init-list e off take (u 0)))
          (+= g (u 1))
          (+= off take)
          (-= rem take)))
      (if (== tid (u 0))
        ((set! (ref out_indirect (+ (* li (u 2)) (u 0))) (init-list (field cp tg_x_gu) tg_total_groups (u 1)))
          (set!
            (ref out_indirect (+ (* li (u 2)) (u 1)))
            (init-list (field cp tg_x_dn) tg_total_groups (u 1)))
          (set!
            (ref out_params li)
            (init-list
              (+ (field cp layer_start) li)
              (field cp n_experts)
              (field cp batch_tokens)
              (field cp top_k)
              (field cp hidden_dim)
              (field cp ffn_dim)
              (field cp act_kind)
              tg_total_groups)))))
    (inline-fn half4 sw8_u4_to_q2h ((uint bits))
      (decl
        ushort4
        u
        (call
          ushort4
          (call ushort bits)
          (call ushort (shr bits (u 2)))
          (call ushort (shr bits (u 4)))
          (call ushort (shr bits (u 6)))))
      (return
        (-
          (call-t as_type (half4) (bit-or (bit-and u (call ushort4 (u 3))) (call ushort4 (u 26624))))
          (call half4 (half 2051.0)))))
    (inline-fn half4 sw8_u4_to_q4_lo ((uint q32))
      (decl
        ushort4
        u
        (call
          ushort4
          (call ushort q32)
          (call ushort (shr q32 (u 8)))
          (call ushort (shr q32 (u 16)))
          (call ushort (shr q32 (u 24)))))
      (return
        (-
          (call-t as_type (half4) (bit-or (bit-and u (call ushort4 (u 15))) (call ushort4 (u 25600))))
          (call half4 (half 1032.0)))))
    (inline-fn half4 sw8_u4_to_q4_hi ((uint q32))
      (decl
        ushort4
        u
        (call
          ushort4
          (call ushort (shr q32 (u 4)))
          (call ushort (shr q32 (u 12)))
          (call ushort (shr q32 (u 20)))
          (call ushort (shr q32 (u 28)))))
      (return
        (-
          (call-t as_type (half4) (bit-or (bit-and u (call ushort4 (u 15))) (call ushort4 (u 25600))))
          (call half4 (half 1032.0)))))
    (inline-fn half4 sw8_u4_to_q4k ((uint q32) (uint shf))
      (decl uint s (shr q32 shf))
      (decl
        ushort4
        u
        (call
          ushort4
          (call ushort s)
          (call ushort (shr s (u 8)))
          (call ushort (shr s (u 16)))
          (call ushort (shr s (u 24)))))
      (return
        (-
          (call-t as_type (half4) (bit-or (bit-and u (call ushort4 (u 15))) (call ushort4 (u 25600))))
          (call half4 (half 1024.0)))))))
