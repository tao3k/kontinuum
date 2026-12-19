;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure Homoiconic c-ast S-exprs: VPT Metal Shader Bundle (amx-small-and-mixed) (ZERO raw MSL strings).

(export emit-vpt-amx-small-and-mixed-ast)

(def (emit-vpt-amx-small-and-mixed-ast)
  '(
    (inline-fn void decode_k64_octant_to_half_tg (((const device uchar *) mat_base)
  (uint dtype)
  (uint global_row)
  (uint max_rows)
  (uint kpair)
  (uint n_k64)
  (uint local_row)
  (uint oct)
  ((threadgroup half *) dst_sh))
      (decl uint half_sel (shr oct (u 2)))
      (decl uint q (bit-and oct (u 3)))
      (decl uint d_lo (+ (+ (* local_row (u 72)) (* half_sel (u 32))) (* q (u 4))))
      (decl uint d_hi (+ d_lo (u 16)))
      (if (>= global_row max_rows)
        ((set! (deref-cast (threadgroup half4 *) (+ dst_sh d_lo)) (call half4 (half 0.0)))
          (set! (deref-cast (threadgroup half4 *) (+ dst_sh d_hi)) (call half4 (half 0.0)))
          (return)))
      (if (== dtype (u 2))
        ((decl uint sb (shr kpair (u 2)))
          (decl uint pis (bit-and kpair (u 3)))
          (decl uint ib (+ (shl pis (u 1)) half_sel))
          (decl uint n_sb (shr n_k64 (u 2)))
          (decl
            (const device uchar *)
            p
            (+ mat_base (* (+ (* (call ulong global_row) (call ulong n_sb)) (call ulong sb)) (ul 136))))
          (decl uint hdr (deref-cast (const device uint *) p))
          (decl float df (call float (call-t as_type (half) (call ushort (bit-and hdr (u 65535))))))
          (decl ushort sh (call ushort (shr hdr (u 16))))
          (decl uchar sl (ref p (+ (u 4) pis)))
          (decl
            int
            ls
            (call
              int
              (bit-or
                (bit-and (shr sl (* half_sel (u 4))) (u 15))
                (shl (bit-and (shr sh (* ib (u 2))) (u 3)) (u 4)))))
          (decl half dl (call half (* df (call float (- ls (int 32))))))
          (decl uint w4 (deref-cast (const device uint *) (+ (+ (+ p (u 8)) (* ib (u 16))) (* q (u 4)))))
          (set!
            (deref-cast (threadgroup half4 *) (+ dst_sh d_lo))
            (*
              dl
              (call
                half4
                (ref kKontIq4NlHalf (bit-and w4 (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w4 (u 8)) (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w4 (u 16)) (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w4 (u 24)) (u 15))))))
          (set!
            (deref-cast (threadgroup half4 *) (+ dst_sh d_hi))
            (*
              dl
              (call
                half4
                (ref kKontIq4NlHalf (bit-and (shr w4 (u 4)) (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w4 (u 12)) (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w4 (u 20)) (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w4 (u 28)) (u 15)))))))
        ((if (== dtype (u 3))
  ((decl uint sb (shr kpair (u 2)))
    (decl uint pis (bit-and kpair (u 3)))
    (decl uint ib (+ (shl pis (u 1)) half_sel))
    (decl uint n_sb (shr n_k64 (u 2)))
    (decl
      (const device uchar *)
      p
      (+ mat_base (* (+ (* (call ulong global_row) (call ulong n_sb)) (call ulong sb)) (ul 144))))
    (decl uint hdr (deref-cast (const device uint *) p))
    (decl float df (call float (call-t as_type (half) (call ushort (bit-and hdr (u 65535))))))
    (decl float dm (call float (call-t as_type (half) (call ushort (shr hdr (u 16))))))
    (decl (const device uchar *) sc (+ p (u 4)))
    (decl
      uint
      scv
      (?:
        (< ib (u 4))
        (bit-and (ref sc ib) (u 63))
        (bit-or (bit-and (ref sc (+ ib (u 4))) (u 15)) (shl (shr (ref sc (- ib (u 4))) (u 6)) (u 4)))))
    (decl
      uint
      mv
      (?:
        (< ib (u 4))
        (bit-and (ref sc (+ ib (u 4))) (u 63))
        (bit-or (shr (ref sc (+ ib (u 4))) (u 4)) (shl (shr (ref sc ib) (u 6)) (u 4)))))
    (decl half dl (call half (* df (call float scv))))
    (decl half nml (call half (* (neg dm) (call float mv))))
    (decl uint wlo (deref-cast (const device uint *) (+ (+ (+ p (u 16)) (* pis (u 32))) (* q (u 4)))))
    (decl
      uint
      whi
      (deref-cast (const device uint *) (+ (+ (+ (+ p (u 16)) (* pis (u 32))) (u 16)) (* q (u 4)))))
    (decl uint sh (* half_sel (u 4)))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d_lo))
      (fma
        (call half4 dl)
        (call
          half4
          (bit-and (shr wlo sh) (u 15))
          (bit-and (shr wlo (+ sh (u 8))) (u 15))
          (bit-and (shr wlo (+ sh (u 16))) (u 15))
          (bit-and (shr wlo (+ sh (u 24))) (u 15)))
        (call half4 nml)))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d_hi))
      (fma
        (call half4 dl)
        (call
          half4
          (bit-and (shr whi sh) (u 15))
          (bit-and (shr whi (+ sh (u 8))) (u 15))
          (bit-and (shr whi (+ sh (u 16))) (u 15))
          (bit-and (shr whi (+ sh (u 24))) (u 15)))
        (call half4 nml))))
  ((if (== dtype (u 1))
  ((decl uint blk (+ (shl kpair (u 1)) half_sel))
    (decl uint n_blocks (shl n_k64 (u 1)))
    (decl
      (const device uchar *)
      p
      (+ mat_base (* (+ (* (call ulong global_row) (call ulong n_blocks)) (call ulong blk)) (ul 10))))
    (decl
      half
      d
      (call-t
        as_type
        (half)
        (call ushort (bit-or (call ushort (ref p (int 0))) (shl (call ushort (ref p (int 1))) (int 8))))))
    (decl uchar pl (ref p (+ (u 2) q)))
    (decl uchar ph (ref p (+ (u 6) q)))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d_lo))
      (*
        d
        (call
          half4
          (- (call int (shl (bit-and pl (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr pl (u 2)) (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr pl (u 4)) (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr pl (u 6)) (u 3)) (int 1))) (int 3)))))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d_hi))
      (*
        d
        (call
          half4
          (- (call int (shl (bit-and ph (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr ph (u 2)) (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr ph (u 4)) (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr ph (u 6)) (u 3)) (int 1))) (int 3))))))
  ((decl uint blk (+ (shl kpair (u 1)) half_sel))
    (decl uint n_blocks (shl n_k64 (u 1)))
    (decl
      (const device uchar *)
      p
      (+ mat_base (* (+ (* (call ulong global_row) (call ulong n_blocks)) (call ulong blk)) (ul 18))))
    (decl half d (call-t as_type (half) (deref-cast (const device ushort *) p)))
    (decl ushort s0 (deref-cast (const device ushort *) (+ (+ p (u 2)) (* q (u 4)))))
    (decl ushort s1 (deref-cast (const device ushort *) (+ (+ p (u 4)) (* q (u 4)))))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d_lo))
      (*
        d
        (call
          half4
          (- (call int (bit-and s0 (u 15))) (int 8))
          (- (call int (bit-and (shr s0 (u 8)) (u 15))) (int 8))
          (- (call int (bit-and s1 (u 15))) (int 8))
          (- (call int (bit-and (shr s1 (u 8)) (u 15))) (int 8)))))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d_hi))
      (*
        d
        (call
          half4
          (- (call int (bit-and (shr s0 (u 4)) (u 15))) (int 8))
          (- (call int (shr s0 (u 12))) (int 8))
          (- (call int (bit-and (shr s1 (u 4)) (u 15))) (int 8))
          (- (call int (shr s1 (u 12))) (int 8)))))))
    ))
          )))
    (kernel kont_msl_vpt_amx_gate_up_m8 (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
  ((const device float *) X_in (buffer 1))
  ((const device kont_vpt_group_desc_t *) groups (buffer 2))
  ((const device uint *) sorted_tok (buffer 3))
  ((const device uint *) sorted_bk (buffer 4))
  ((device float *) mid (buffer 5))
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
      (decl uint dt_g (bit-and (field pte dtype_flags) (u 255)))
      (decl uint dt_u (bit-and (shr (field pte dtype_flags) (u 8)) (u 255)))
      (decl uint n_blocks (shr (field p hidden_dim) (int 5)))
      (tg-array float x_sh 256)
      (tg-array float wg_sh 1024)
      (tg-array float wu_sh 1024)
      (tg-array float g_out_sh 256)
      (tg-array float u_out_sh 256)
      (tg-array uint tok_sh 8)
      (tg-array uint bk_sh 8)
      (if (< tid (u 8))
        ((set! (ref tok_sh tid) (?: (< tid cnt) (ref sorted_tok (+ base_off tid)) (u 0)))
          (set! (ref bk_sh tid) (?: (< tid cnt) (ref sorted_bk (+ base_off tid)) (u 0)))))
      (tg-barrier)
      (decl simdgroup_float8x8 acc_g (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc_u (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint local_row (shr tid (u 2)))
      (decl uint quarter (bit-and tid (u 3)))
      (decl uint global_row (+ row_base local_row))
      (for (decl uint blk_k (u 0)) (< blk_k n_blocks) (++ blk_k)
        (decl uint x0 tid)
        (decl uint x1 (+ tid (u 128)))
        (decl uint k_off (shl blk_k (u 5)))
        (decl uint t0 (shr x0 (u 5)))
        (decl uint c0 (bit-and x0 (u 31)))
        (decl uint t1 (shr x1 (u 5)))
        (decl uint c1 (bit-and x1 (u 31)))
        (set!
          (ref x_sh x0)
          (?: (< t0 cnt) (ref X_in (+ (+ (* (ref tok_sh t0) (field p hidden_dim)) k_off) c0)) (f 0.0)))
        (set!
          (ref x_sh x1)
          (?: (< t1 cnt) (ref X_in (+ (+ (* (ref tok_sh t1) (field p hidden_dim)) k_off) c1)) (f 0.0)))
        (call-stmt
          decode_quarter_block_to_tg
          (field pte gate_ptr)
          dt_g
          global_row
          (field p ffn_dim)
          blk_k
          n_blocks
          local_row
          quarter
          wg_sh)
        (call-stmt
          decode_quarter_block_to_tg
          (field pte up_ptr)
          dt_u
          global_row
          (field p ffn_dim)
          blk_k
          n_blocks
          local_row
          quarter
          wu_sh)
        (tg-barrier)
        (for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
          (decl simdgroup_float8x8 a_mat)
          (decl simdgroup_float8x8 bg_mat)
          (decl simdgroup_float8x8 bu_mat)
          (call-stmt simdgroup_load a_mat x_sh (int 32) (call ulong2 kk (int 0)) false)
          (call-stmt simdgroup_load bg_mat wg_sh (int 32) (call ulong2 kk (* sg_id (u 8))) true)
          (call-stmt simdgroup_load bu_mat wu_sh (int 32) (call ulong2 kk (* sg_id (u 8))) true)
          (call-stmt simdgroup_multiply_accumulate acc_g a_mat bg_mat acc_g)
          (call-stmt simdgroup_multiply_accumulate acc_u a_mat bu_mat acc_u))
        (tg-barrier))
      (call-stmt
        simdgroup_store
        acc_g
        (+ g_out_sh (* sg_id (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        acc_u
        (+ u_out_sh (* sg_id (u 64)))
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
          ((decl float g (ref g_out_sh elem))
            (decl float u (ref u_out_sh elem))
            (decl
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
                        (call
                          clamp
                          (* (f 0.7978845608) (+ g (* (* (* (f 0.044715) g) g) g)))
                          (neg (f 10.0))
                          (f 10.0)))))
                  u)
                (* (/ g (+ (f 1.0) (call exp (neg g)))) u)))
            (set! (ref mid (+ (* (ref bk_sh t_idx) (field p ffn_dim)) out_row)) act)))))
    (kernel kont_msl_vpt_amx_down_m8 (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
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
      (tg-array float m_sh 256)
      (tg-array float wd_sh 1024)
      (tg-array float d_out_sh 256)
      (tg-array uint bk_sh 8)
      (if (< tid (u 8))
        ((set! (ref bk_sh tid) (?: (< tid cnt) (ref sorted_bk (+ base_off tid)) (u 0)))))
      (tg-barrier)
      (decl simdgroup_float8x8 acc (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint local_row (shr tid (u 2)))
      (decl uint quarter (bit-and tid (u 3)))
      (decl uint global_row (+ row_base local_row))
      (for (decl uint blk_k (u 0)) (< blk_k n_blocks) (++ blk_k)
        (decl uint m0 tid)
        (decl uint m1 (+ tid (u 128)))
        (decl uint k_off (shl blk_k (u 5)))
        (decl uint t0 (shr m0 (u 5)))
        (decl uint c0 (bit-and m0 (u 31)))
        (decl uint t1 (shr m1 (u 5)))
        (decl uint c1 (bit-and m1 (u 31)))
        (set!
          (ref m_sh m0)
          (?: (< t0 cnt) (ref mid (+ (+ (* (ref bk_sh t0) (field p ffn_dim)) k_off) c0)) (f 0.0)))
        (set!
          (ref m_sh m1)
          (?: (< t1 cnt) (ref mid (+ (+ (* (ref bk_sh t1) (field p ffn_dim)) k_off) c1)) (f 0.0)))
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
          (decl simdgroup_float8x8 a_mat)
          (decl simdgroup_float8x8 b_mat)
          (call-stmt simdgroup_load a_mat m_sh (int 32) (call ulong2 kk (int 0)) false)
          (call-stmt simdgroup_load b_mat wd_sh (int 32) (call ulong2 kk (* sg_id (u 8))) true)
          (call-stmt simdgroup_multiply_accumulate acc a_mat b_mat acc))
        (tg-barrier))
      (call-stmt
        simdgroup_store
        acc
        (+ d_out_sh (* sg_id (u 64)))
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
          ((set! (ref out_bk (+ (* (ref bk_sh t_idx) (field p hidden_dim)) out_row)) (ref d_out_sh elem))))))
    (kernel kont_msl_vpt_amx_gate_up_mixed (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
  ((const device float *) X_in (buffer 1))
  ((const device kont_vpt_group_desc_t *) groups (buffer 2))
  ((const device uint *) sorted_tok (buffer 3))
  ((const device uint *) sorted_bk (buffer 4))
  ((device float *) mid (buffer 5))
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
      (decl uint dt_g (bit-and (field pte dtype_flags) (u 255)))
      (decl uint dt_u (bit-and (shr (field pte dtype_flags) (u 8)) (u 255)))
      (decl uint n_blocks (shr (field p hidden_dim) (int 5)))
      (tg-array float x_sh 1024)
      (tg-array float wg_sh 1024)
      (tg-array float wu_sh 1024)
      (tg-array uint tok_sh 32)
      (tg-array uint bk_sh 32)
      (if (< tid (u 32))
        ((set! (ref tok_sh tid) (?: (< tid cnt) (ref sorted_tok (+ base_off tid)) (u 0)))
          (set! (ref bk_sh tid) (?: (< tid cnt) (ref sorted_bk (+ base_off tid)) (u 0)))))
      (tg-barrier)
      (decl uint n_strips (shr (+ cnt (u 7)) (u 3)))
      (decl simdgroup_float8x8 acc_g0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc_g1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc_g2 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc_g3 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc_u0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc_u1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc_u2 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc_u3 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint local_row (shr tid (u 2)))
      (decl uint quarter (bit-and tid (u 3)))
      (decl uint global_row (+ row_base local_row))
      (for (decl uint blk_k (u 0)) (< blk_k n_blocks) (++ blk_k)
        (decl uint k_off (shl blk_k (u 5)))
        (decl uint x_iters (* n_strips (u 2)))
        (for (decl uint p_it (u 0)) (< p_it x_iters) (++ p_it)
          (decl uint xi (+ tid (* p_it (u 128))))
          (decl uint ti (shr xi (u 5)))
          (decl uint ci (bit-and xi (u 31)))
          (set!
            (ref x_sh xi)
            (?: (< ti cnt) (ref X_in (+ (+ (* (ref tok_sh ti) (field p hidden_dim)) k_off) ci)) (f 0.0))))
        (call-stmt
          decode_quarter_block_to_tg
          (field pte gate_ptr)
          dt_g
          global_row
          (field p ffn_dim)
          blk_k
          n_blocks
          local_row
          quarter
          wg_sh)
        (call-stmt
          decode_quarter_block_to_tg
          (field pte up_ptr)
          dt_u
          global_row
          (field p ffn_dim)
          blk_k
          n_blocks
          local_row
          quarter
          wu_sh)
        (tg-barrier)
        (for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
          (decl simdgroup_float8x8 bg_mat)
          (decl simdgroup_float8x8 bu_mat)
          (decl simdgroup_float8x8 a_mat)
          (call-stmt simdgroup_load bg_mat wg_sh (int 32) (call ulong2 kk (* sg_id (u 8))) true)
          (call-stmt simdgroup_load bu_mat wu_sh (int 32) (call ulong2 kk (* sg_id (u 8))) true)
          (call-stmt simdgroup_load a_mat x_sh (int 32) (call ulong2 kk (u 0)) false)
          (call-stmt simdgroup_multiply_accumulate acc_g0 a_mat bg_mat acc_g0)
          (call-stmt simdgroup_multiply_accumulate acc_u0 a_mat bu_mat acc_u0)
          (if (> n_strips (u 1))
            ((call-stmt simdgroup_load a_mat x_sh (int 32) (call ulong2 kk (u 8)) false)
              (call-stmt simdgroup_multiply_accumulate acc_g1 a_mat bg_mat acc_g1)
              (call-stmt simdgroup_multiply_accumulate acc_u1 a_mat bu_mat acc_u1)))
          (if (> n_strips (u 2))
            ((call-stmt simdgroup_load a_mat x_sh (int 32) (call ulong2 kk (u 16)) false)
              (call-stmt simdgroup_multiply_accumulate acc_g2 a_mat bg_mat acc_g2)
              (call-stmt simdgroup_multiply_accumulate acc_u2 a_mat bu_mat acc_u2)))
          (if (> n_strips (u 3))
            ((call-stmt simdgroup_load a_mat x_sh (int 32) (call ulong2 kk (u 24)) false)
              (call-stmt simdgroup_multiply_accumulate acc_g3 a_mat bg_mat acc_g3)
              (call-stmt simdgroup_multiply_accumulate acc_u3 a_mat bu_mat acc_u3))))
        (tg-barrier))
      (call-stmt
        simdgroup_store
        acc_g0
        (+ wg_sh (* (+ (* (u 0) (u 4)) sg_id) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        acc_u0
        (+ wu_sh (* (+ (* (u 0) (u 4)) sg_id) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (if (> n_strips (u 1))
        ((call-stmt
  simdgroup_store
  acc_g1
  (+ wg_sh (* (+ (* (u 1) (u 4)) sg_id) (u 64)))
  (int 8)
  (call ulong2 (int 0) (int 0))
  false)
          (call-stmt
            simdgroup_store
            acc_u1
            (+ wu_sh (* (+ (* (u 1) (u 4)) sg_id) (u 64)))
            (int 8)
            (call ulong2 (int 0) (int 0))
            false)))
      (if (> n_strips (u 2))
        ((call-stmt
  simdgroup_store
  acc_g2
  (+ wg_sh (* (+ (* (u 2) (u 4)) sg_id) (u 64)))
  (int 8)
  (call ulong2 (int 0) (int 0))
  false)
          (call-stmt
            simdgroup_store
            acc_u2
            (+ wu_sh (* (+ (* (u 2) (u 4)) sg_id) (u 64)))
            (int 8)
            (call ulong2 (int 0) (int 0))
            false)))
      (if (> n_strips (u 3))
        ((call-stmt
  simdgroup_store
  acc_g3
  (+ wg_sh (* (+ (* (u 3) (u 4)) sg_id) (u 64)))
  (int 8)
  (call ulong2 (int 0) (int 0))
  false)
          (call-stmt
            simdgroup_store
            acc_u3
            (+ wu_sh (* (+ (* (u 3) (u 4)) sg_id) (u 64)))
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
              (decl float g (ref wg_sh idx))
              (decl float u (ref wu_sh idx))
              (decl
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
                          (call
                            clamp
                            (* (f 0.7978845608) (+ g (* (* (* (f 0.044715) g) g) g)))
                            (neg (f 10.0))
                            (f 10.0)))))
                    u)
                  (* (/ g (+ (f 1.0) (call exp (neg g)))) u)))
              (set! (ref mid (+ (* (ref bk_sh t_idx) (field p ffn_dim)) out_row)) act))))))))
