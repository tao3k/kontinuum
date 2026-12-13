;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure Homoiconic c-ast S-exprs: VPT Metal Shader Bundle (canonical-reduce) (ZERO raw MSL strings).

(export emit-vpt-canonical-reduce-ast)

(def (emit-vpt-canonical-reduce-ast)
  '(
    (include "<metal_stdlib>")
    (include "<metal_simdgroup_matrix>")
    (using metal)
    (fn-const (constant uint) kVptSpecDtype0 0)
    (fn-const (constant uint) kVptSpecDtype1 1)
    (struct kont_gpu_expert_pte_t
      ((const device uchar *) gate_ptr)
      ((const device uchar *) up_ptr)
      ((const device uchar *) down_ptr)
      (uint gate_bytes)
      (uint up_bytes)
      (uint down_bytes)
      (uint stratum_id)
      (uint dtype_flags)
      (uint generation)
      (uint _pad0)
      (uint _pad1)
      (uint _pad2)
      (uint _pad3))
    (struct kont_vpt_group_desc_t
      (uint expert_id)
      (uint offset)
      (uint count)
      (uint _pad))
    (struct kont_vpt_moe_params_t
      (uint layer_idx)
      (uint n_experts)
      (uint batch_tokens)
      (uint top_k)
      (uint hidden_dim)
      (uint ffn_dim)
      (uint act_kind)
      (uint n_groups))
    (const-static-array
      int8_t
      kKontIq4NlValues
      16
      ((neg (int 127))
        (neg (int 104))
        (neg (int 83))
        (neg (int 65))
        (neg (int 49))
        (neg (int 35))
        (neg (int 22))
        (neg (int 10))
        (int 1)
        (int 13)
        (int 25)
        (int 38)
        (int 53)
        (int 69)
        (int 89)
        (int 113)))
    (inline-fn void decode_quarter_block_to_tg (((const device uchar *) mat_base)
  (uint dtype)
  (uint global_row)
  (uint max_rows)
  (uint blk_k)
  (uint n_blocks)
  (uint local_row)
  (uint quarter)
  ((threadgroup float *) dst_sh))
      (decl uint dst_lo (+ (* local_row (u 32)) (* quarter (u 4))))
      (decl uint dst_hi (+ dst_lo (u 16)))
      (if (>= global_row max_rows)
        ((for (decl uint i (u 0)) (< i (u 4)) (++ i)
  (set! (ref dst_sh (+ dst_lo i)) (f 0.0))
  (set! (ref dst_sh (+ dst_hi i)) (f 0.0)))
          (return)))
      (if (== dtype (u 1))
        ((decl
  (const device uchar *)
  blk
  (+ mat_base (* (+ (* (call ulong global_row) (call ulong n_blocks)) (call ulong blk_k)) (ul 10))))
          (decl
            float
            d
            (call
              float
              (call-t
                as_type
                (half)
                (call
                  ushort
                  (bit-or (call ushort (ref blk (int 0))) (shl (call ushort (ref blk (int 1))) (int 8)))))))
          (decl uchar plo (ref blk (+ (u 2) quarter)))
          (decl uchar phi (ref blk (+ (u 6) quarter)))
          (set!
            (ref dst_sh (+ dst_lo (u 0)))
            (* (call float (- (shl (call int (bit-and plo (u 3))) (int 1)) (int 3))) d))
          (set!
            (ref dst_sh (+ dst_lo (u 1)))
            (* (call float (- (shl (call int (bit-and (shr plo (u 2)) (u 3))) (int 1)) (int 3))) d))
          (set!
            (ref dst_sh (+ dst_lo (u 2)))
            (* (call float (- (shl (call int (bit-and (shr plo (u 4)) (u 3))) (int 1)) (int 3))) d))
          (set!
            (ref dst_sh (+ dst_lo (u 3)))
            (* (call float (- (shl (call int (bit-and (shr plo (u 6)) (u 3))) (int 1)) (int 3))) d))
          (set!
            (ref dst_sh (+ dst_hi (u 0)))
            (* (call float (- (shl (call int (bit-and phi (u 3))) (int 1)) (int 3))) d))
          (set!
            (ref dst_sh (+ dst_hi (u 1)))
            (* (call float (- (shl (call int (bit-and (shr phi (u 2)) (u 3))) (int 1)) (int 3))) d))
          (set!
            (ref dst_sh (+ dst_hi (u 2)))
            (* (call float (- (shl (call int (bit-and (shr phi (u 4)) (u 3))) (int 1)) (int 3))) d))
          (set!
            (ref dst_sh (+ dst_hi (u 3)))
            (* (call float (- (shl (call int (bit-and (shr phi (u 6)) (u 3))) (int 1)) (int 3))) d)))
        ((if (== dtype (u 2))
  ((decl uint sb_idx (shr blk_k (u 3)))
    (decl uint ib (bit-and blk_k (u 7)))
    (decl uint n_sb (shr n_blocks (u 3)))
    (decl
      (const device uchar *)
      sb
      (+ mat_base (* (+ (* (call ulong global_row) (call ulong n_sb)) (call ulong sb_idx)) (ul 136))))
    (decl
      float
      d
      (call
        float
        (call-t
          as_type
          (half)
          (call ushort (bit-or (call ushort (ref sb (int 0))) (shl (call ushort (ref sb (int 1))) (int 8)))))))
    (decl
      ushort
      sh
      (call ushort (bit-or (call ushort (ref sb (int 2))) (shl (call ushort (ref sb (int 3))) (int 8)))))
    (decl uchar sl (ref sb (+ (u 4) (shr ib (u 1)))))
    (decl
      int
      ls
      (call
        int
        (bit-or
          (bit-and (shr sl (* (bit-and ib (u 1)) (u 4))) (u 15))
          (shl (bit-and (shr sh (* (u 2) ib)) (u 3)) (u 4)))))
    (decl float dl (* d (call float (- ls (int 32)))))
    (decl (const device uchar *) qs (+ (+ (+ sb (u 8)) (* ib (u 16))) (* quarter (u 4))))
    (decl uchar b0 (ref qs (int 0)))
    (decl uchar b1 (ref qs (int 1)))
    (decl uchar b2 (ref qs (int 2)))
    (decl uchar b3 (ref qs (int 3)))
    (set! (ref dst_sh (+ dst_lo (u 0))) (* dl (call float (ref kKontIq4NlValues (bit-and b0 (u 15))))))
    (set! (ref dst_sh (+ dst_lo (u 1))) (* dl (call float (ref kKontIq4NlValues (bit-and b1 (u 15))))))
    (set! (ref dst_sh (+ dst_lo (u 2))) (* dl (call float (ref kKontIq4NlValues (bit-and b2 (u 15))))))
    (set! (ref dst_sh (+ dst_lo (u 3))) (* dl (call float (ref kKontIq4NlValues (bit-and b3 (u 15))))))
    (set! (ref dst_sh (+ dst_hi (u 0))) (* dl (call float (ref kKontIq4NlValues (shr b0 (u 4))))))
    (set! (ref dst_sh (+ dst_hi (u 1))) (* dl (call float (ref kKontIq4NlValues (shr b1 (u 4))))))
    (set! (ref dst_sh (+ dst_hi (u 2))) (* dl (call float (ref kKontIq4NlValues (shr b2 (u 4))))))
    (set! (ref dst_sh (+ dst_hi (u 3))) (* dl (call float (ref kKontIq4NlValues (shr b3 (u 4)))))))
  ((if (== dtype (u 3))
  ((decl uint sb_idx (shr blk_k (u 3)))
    (decl uint ib (bit-and blk_k (u 7)))
    (decl uint n_sb (shr n_blocks (u 3)))
    (decl
      (const device uchar *)
      sb
      (+ mat_base (* (+ (* (call ulong global_row) (call ulong n_sb)) (call ulong sb_idx)) (ul 144))))
    (decl
      float
      d
      (call
        float
        (call-t
          as_type
          (half)
          (call ushort (bit-or (call ushort (ref sb (int 0))) (shl (call ushort (ref sb (int 1))) (int 8)))))))
    (decl
      float
      dmin
      (call
        float
        (call-t
          as_type
          (half)
          (call ushort (bit-or (call ushort (ref sb (int 2))) (shl (call ushort (ref sb (int 3))) (int 8)))))))
    (decl (const device uchar *) sc (+ sb (u 4)))
    (decl uint sc_v)
    (decl uint m_v)
    (if (< ib (u 4))
      ((set! sc_v (bit-and (ref sc ib) (u 63))) (set! m_v (bit-and (ref sc (+ ib (u 4))) (u 63))))
      ((set! sc_v (bit-or (bit-and (ref sc (+ ib (u 4))) (u 15)) (shl (shr (ref sc (- ib (u 4))) (u 6)) (u 4))))
        (set! m_v (bit-or (shr (ref sc (+ ib (u 4))) (u 4)) (shl (shr (ref sc ib) (u 6)) (u 4))))))
    (decl float dl (* d (call float sc_v)))
    (decl float ml (* dmin (call float m_v)))
    (decl (const device uchar *) qchunk (+ (+ sb (u 16)) (* (shr ib (u 1)) (u 32))))
    (decl (const device uchar *) qlo (+ qchunk (* quarter (u 4))))
    (decl (const device uchar *) qhi (+ (+ qchunk (u 16)) (* quarter (u 4))))
    (if (== (bit-and ib (u 1)) (u 0))
      ((set! (ref dst_sh (+ dst_lo (u 0))) (fma dl (call float (bit-and (ref qlo (int 0)) (u 15))) (neg ml)))
        (set!
          (ref dst_sh (+ dst_lo (u 1)))
          (fma dl (call float (bit-and (ref qlo (int 1)) (u 15))) (neg ml)))
        (set!
          (ref dst_sh (+ dst_lo (u 2)))
          (fma dl (call float (bit-and (ref qlo (int 2)) (u 15))) (neg ml)))
        (set!
          (ref dst_sh (+ dst_lo (u 3)))
          (fma dl (call float (bit-and (ref qlo (int 3)) (u 15))) (neg ml)))
        (set!
          (ref dst_sh (+ dst_hi (u 0)))
          (fma dl (call float (bit-and (ref qhi (int 0)) (u 15))) (neg ml)))
        (set!
          (ref dst_sh (+ dst_hi (u 1)))
          (fma dl (call float (bit-and (ref qhi (int 1)) (u 15))) (neg ml)))
        (set!
          (ref dst_sh (+ dst_hi (u 2)))
          (fma dl (call float (bit-and (ref qhi (int 2)) (u 15))) (neg ml)))
        (set!
          (ref dst_sh (+ dst_hi (u 3)))
          (fma dl (call float (bit-and (ref qhi (int 3)) (u 15))) (neg ml))))
      ((set! (ref dst_sh (+ dst_lo (u 0))) (fma dl (call float (shr (ref qlo (int 0)) (u 4))) (neg ml)))
        (set! (ref dst_sh (+ dst_lo (u 1))) (fma dl (call float (shr (ref qlo (int 1)) (u 4))) (neg ml)))
        (set! (ref dst_sh (+ dst_lo (u 2))) (fma dl (call float (shr (ref qlo (int 2)) (u 4))) (neg ml)))
        (set! (ref dst_sh (+ dst_lo (u 3))) (fma dl (call float (shr (ref qlo (int 3)) (u 4))) (neg ml)))
        (set! (ref dst_sh (+ dst_hi (u 0))) (fma dl (call float (shr (ref qhi (int 0)) (u 4))) (neg ml)))
        (set! (ref dst_sh (+ dst_hi (u 1))) (fma dl (call float (shr (ref qhi (int 1)) (u 4))) (neg ml)))
        (set! (ref dst_sh (+ dst_hi (u 2))) (fma dl (call float (shr (ref qhi (int 2)) (u 4))) (neg ml)))
        (set! (ref dst_sh (+ dst_hi (u 3))) (fma dl (call float (shr (ref qhi (int 3)) (u 4))) (neg ml))))))
  ((decl
  (const device uchar *)
  blk
  (+ mat_base (* (+ (* (call ulong global_row) (call ulong n_blocks)) (call ulong blk_k)) (ul 18))))
    (decl
      float
      d
      (call
        float
        (call-t
          as_type
          (half)
          (call
            ushort
            (bit-or (call ushort (ref blk (int 0))) (shl (call ushort (ref blk (int 1))) (int 8)))))))
    (decl uint off (+ (u 2) (* quarter (u 4))))
    (decl uchar b0 (ref blk (+ off (u 0))))
    (decl uchar b1 (ref blk (+ off (u 1))))
    (decl uchar b2 (ref blk (+ off (u 2))))
    (decl uchar b3 (ref blk (+ off (u 3))))
    (set! (ref dst_sh (+ dst_lo (u 0))) (* (call float (- (call int (bit-and b0 (u 15))) (int 8))) d))
    (set! (ref dst_sh (+ dst_lo (u 1))) (* (call float (- (call int (bit-and b1 (u 15))) (int 8))) d))
    (set! (ref dst_sh (+ dst_lo (u 2))) (* (call float (- (call int (bit-and b2 (u 15))) (int 8))) d))
    (set! (ref dst_sh (+ dst_lo (u 3))) (* (call float (- (call int (bit-and b3 (u 15))) (int 8))) d))
    (set! (ref dst_sh (+ dst_hi (u 0))) (* (call float (- (call int (shr b0 (u 4))) (int 8))) d))
    (set! (ref dst_sh (+ dst_hi (u 1))) (* (call float (- (call int (shr b1 (u 4))) (int 8))) d))
    (set! (ref dst_sh (+ dst_hi (u 2))) (* (call float (- (call int (shr b2 (u 4))) (int 8))) d))
    (set! (ref dst_sh (+ dst_hi (u 3))) (* (call float (- (call int (shr b3 (u 4))) (int 8))) d))))
    ))
          )))
    (kernel kont_msl_vpt_canonical_reduce (((const device float *) out_bk (buffer 0))
  ((const device float *) ewts (buffer 1))
  ((device float *) Y_out (buffer 2))
  ((constant kont_vpt_moe_params_t &) p (buffer 3))
  (uint2 gid thread_position_in_grid))
      (decl uint row (field gid x))
      (decl uint tok (field gid y))
      (if (or (>= tok (field p batch_tokens)) (>= row (field p hidden_dim))) ((return)))
      (decl float total (f 0.0))
      (for (decl uint k (u 0)) (< k (field p top_k)) (++ k)
        (decl uint bk (+ (* tok (field p top_k)) k))
        (set! total (fma (ref ewts bk) (ref out_bk (+ (* bk (field p hidden_dim)) row)) total)))
      (set! (ref Y_out (+ (* tok (field p hidden_dim)) row)) total))
    (kernel kont_msl_vpt_canonical_reduce_vec4 (((const device half4 *) out_bk (buffer 0))
  ((const device float *) ewts (buffer 1))
  ((device float4 *) Y_out (buffer 2))
  ((constant kont_vpt_moe_params_t &) p (buffer 3))
  (uint2 gid thread_position_in_grid))
      (decl uint h4 (shr (field p hidden_dim) (u 2)))
      (decl uint col4 (field gid x))
      (decl uint tok (field gid y))
      (if (or (>= tok (field p batch_tokens)) (>= col4 h4)) ((return)))
      (decl float4 total (call float4 (f 0.0)))
      (for (decl uint k (u 0)) (< k (field p top_k)) (++ k)
        (decl uint bk (+ (* tok (field p top_k)) k))
        (set! total (fma (call float4 (ref ewts bk)) (call float4 (ref out_bk (+ (* bk h4) col4))) total)))
      (set! (ref Y_out (+ (* tok h4) col4)) total))
    (const-static-array
      half
      kKontIq4NlHalf
      16
      ((call half (neg (int 127)))
        (call half (neg (int 104)))
        (call half (neg (int 83)))
        (call half (neg (int 65)))
        (call half (neg (int 49)))
        (call half (neg (int 35)))
        (call half (neg (int 22)))
        (call half (neg (int 10)))
        (call half (int 1))
        (call half (int 13))
        (call half (int 25))
        (call half (int 38))
        (call half (int 53))
        (call half (int 69))
        (call half (int 89))
        (call half (int 113))))
    (inline-fn void decode_k64_pair_to_half_tg (((const device uchar *) mat_base)
  (uint dtype)
  (uint global_row)
  (uint max_rows)
  (uint kpair)
  (uint n_k64)
  (uint local_row)
  (uint quarter)
  ((threadgroup half *) dst_sh))
      (decl uint row_off (* local_row (u 72)))
      (decl uint d0_lo (+ row_off (* quarter (u 4))))
      (decl uint d0_hi (+ d0_lo (u 16)))
      (decl uint d1_lo (+ d0_lo (u 32)))
      (decl uint d1_hi (+ d0_hi (u 32)))
      (if (>= global_row max_rows)
        ((set! (deref-cast (threadgroup half4 *) (+ dst_sh d0_lo)) (call half4 (half 0.0)))
          (set! (deref-cast (threadgroup half4 *) (+ dst_sh d0_hi)) (call half4 (half 0.0)))
          (set! (deref-cast (threadgroup half4 *) (+ dst_sh d1_lo)) (call half4 (half 0.0)))
          (set! (deref-cast (threadgroup half4 *) (+ dst_sh d1_hi)) (call half4 (half 0.0)))
          (return)))
      (if (== dtype (u 2))
        ((decl uint sb_idx (shr kpair (u 2)))
          (decl uint pair_in_sb (bit-and kpair (u 3)))
          (decl uint ib0 (shl pair_in_sb (u 1)))
          (decl uint n_sb (shr n_k64 (u 2)))
          (decl
            (const device uchar *)
            sb
            (+ mat_base (* (+ (* (call ulong global_row) (call ulong n_sb)) (call ulong sb_idx)) (ul 136))))
          (decl
            float
            d_f
            (call
              float
              (call-t
                as_type
                (half)
                (call
                  ushort
                  (bit-or (call ushort (ref sb (int 0))) (shl (call ushort (ref sb (int 1))) (int 8)))))))
          (decl
            ushort
            sh
            (call
              ushort
              (bit-or (call ushort (ref sb (int 2))) (shl (call ushort (ref sb (int 3))) (int 8)))))
          (decl uchar sl (ref sb (+ (u 4) pair_in_sb)))
          (decl uint sh_shift (shl pair_in_sb (u 2)))
          (decl
            int
            ls0
            (call int (bit-or (bit-and sl (u 15)) (shl (bit-and (shr sh sh_shift) (u 3)) (u 4)))))
          (decl
            int
            ls1
            (call int (bit-or (shr sl (u 4)) (shl (bit-and (shr sh (+ sh_shift (u 2))) (u 3)) (u 4)))))
          (decl half dl0 (call half (* d_f (call float (- ls0 (int 32))))))
          (decl half dl1 (call half (* d_f (call float (- ls1 (int 32))))))
          (decl (const device uchar *) qs0 (+ (+ (+ sb (u 8)) (* ib0 (u 16))) (* quarter (u 4))))
          (decl (const device uchar *) qs1 (+ qs0 (u 16)))
          (decl uint w0 (deref-cast (const device uint *) qs0))
          (decl uint w1 (deref-cast (const device uint *) qs1))
          (set!
            (deref-cast (threadgroup half4 *) (+ dst_sh d0_lo))
            (*
              dl0
              (call
                half4
                (ref kKontIq4NlHalf (bit-and w0 (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w0 (u 8)) (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w0 (u 16)) (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w0 (u 24)) (u 15))))))
          (set!
            (deref-cast (threadgroup half4 *) (+ dst_sh d0_hi))
            (*
              dl0
              (call
                half4
                (ref kKontIq4NlHalf (bit-and (shr w0 (u 4)) (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w0 (u 12)) (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w0 (u 20)) (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w0 (u 28)) (u 15))))))
          (set!
            (deref-cast (threadgroup half4 *) (+ dst_sh d1_lo))
            (*
              dl1
              (call
                half4
                (ref kKontIq4NlHalf (bit-and w1 (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w1 (u 8)) (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w1 (u 16)) (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w1 (u 24)) (u 15))))))
          (set!
            (deref-cast (threadgroup half4 *) (+ dst_sh d1_hi))
            (*
              dl1
              (call
                half4
                (ref kKontIq4NlHalf (bit-and (shr w1 (u 4)) (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w1 (u 12)) (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w1 (u 20)) (u 15)))
                (ref kKontIq4NlHalf (bit-and (shr w1 (u 28)) (u 15)))))))
        ((if (== dtype (u 3))
  ((decl uint sb_idx (shr kpair (u 2)))
    (decl uint pair_in_sb (bit-and kpair (u 3)))
    (decl uint ib0 (shl pair_in_sb (u 1)))
    (decl uint ib1 (+ ib0 (u 1)))
    (decl uint n_sb (shr n_k64 (u 2)))
    (decl
      (const device uchar *)
      sb
      (+ mat_base (* (+ (* (call ulong global_row) (call ulong n_sb)) (call ulong sb_idx)) (ul 144))))
    (decl
      float
      d_f
      (call
        float
        (call-t
          as_type
          (half)
          (call ushort (bit-or (call ushort (ref sb (int 0))) (shl (call ushort (ref sb (int 1))) (int 8)))))))
    (decl
      float
      dmin_f
      (call
        float
        (call-t
          as_type
          (half)
          (call ushort (bit-or (call ushort (ref sb (int 2))) (shl (call ushort (ref sb (int 3))) (int 8)))))))
    (decl (const device uchar *) sc (+ sb (u 4)))
    (decl uint sc0)
    (decl uint m0)
    (decl uint sc1)
    (decl uint m1)
    (if (< pair_in_sb (u 2))
      ((set! sc0 (bit-and (ref sc ib0) (u 63)))
        (set! m0 (bit-and (ref sc (+ ib0 (u 4))) (u 63)))
        (set! sc1 (bit-and (ref sc ib1) (u 63)))
        (set! m1 (bit-and (ref sc (+ ib1 (u 4))) (u 63))))
      ((set! sc0 (bit-or (bit-and (ref sc (+ ib0 (u 4))) (u 15)) (shl (shr (ref sc (- ib0 (u 4))) (u 6)) (u 4))))
        (set! m0 (bit-or (shr (ref sc (+ ib0 (u 4))) (u 4)) (shl (shr (ref sc ib0) (u 6)) (u 4))))
        (set!
          sc1
          (bit-or (bit-and (ref sc (+ ib1 (u 4))) (u 15)) (shl (shr (ref sc (- ib1 (u 4))) (u 6)) (u 4))))
        (set! m1 (bit-or (shr (ref sc (+ ib1 (u 4))) (u 4)) (shl (shr (ref sc ib1) (u 6)) (u 4))))))
    (decl half dl0 (call half (* d_f (call float sc0))))
    (decl half nml0 (call half (* (neg dmin_f) (call float m0))))
    (decl half dl1 (call half (* d_f (call float sc1))))
    (decl half nml1 (call half (* (neg dmin_f) (call float m1))))
    (decl (const device uchar *) qchunk (+ (+ sb (u 16)) (* pair_in_sb (u 32))))
    (decl uint wl (deref-cast (const device uint *) (+ qchunk (* quarter (u 4)))))
    (decl uint wh (deref-cast (const device uint *) (+ (+ qchunk (u 16)) (* quarter (u 4)))))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d0_lo))
      (fma
        (call half4 dl0)
        (call
          half4
          (bit-and wl (u 15))
          (bit-and (shr wl (u 8)) (u 15))
          (bit-and (shr wl (u 16)) (u 15))
          (bit-and (shr wl (u 24)) (u 15)))
        (call half4 nml0)))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d0_hi))
      (fma
        (call half4 dl0)
        (call
          half4
          (bit-and wh (u 15))
          (bit-and (shr wh (u 8)) (u 15))
          (bit-and (shr wh (u 16)) (u 15))
          (bit-and (shr wh (u 24)) (u 15)))
        (call half4 nml0)))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d1_lo))
      (fma
        (call half4 dl1)
        (call
          half4
          (bit-and (shr wl (u 4)) (u 15))
          (bit-and (shr wl (u 12)) (u 15))
          (bit-and (shr wl (u 20)) (u 15))
          (bit-and (shr wl (u 28)) (u 15)))
        (call half4 nml1)))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d1_hi))
      (fma
        (call half4 dl1)
        (call
          half4
          (bit-and (shr wh (u 4)) (u 15))
          (bit-and (shr wh (u 12)) (u 15))
          (bit-and (shr wh (u 20)) (u 15))
          (bit-and (shr wh (u 28)) (u 15)))
        (call half4 nml1))))
  ((if (== dtype (u 1))
  ((decl uint blk0 (shl kpair (u 1)))
    (decl uint n_blocks (shl n_k64 (u 1)))
    (decl
      (const device uchar *)
      b0
      (+ mat_base (* (+ (* (call ulong global_row) (call ulong n_blocks)) (call ulong blk0)) (ul 10))))
    (decl (const device uchar *) b1 (+ b0 (u 10)))
    (decl
      half
      d0
      (call-t
        as_type
        (half)
        (call ushort (bit-or (call ushort (ref b0 (int 0))) (shl (call ushort (ref b0 (int 1))) (int 8))))))
    (decl uchar p0l (ref b0 (+ (u 2) quarter)))
    (decl uchar p0h (ref b0 (+ (u 6) quarter)))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d0_lo))
      (*
        d0
        (call
          half4
          (- (call int (shl (bit-and p0l (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr p0l (u 2)) (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr p0l (u 4)) (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr p0l (u 6)) (u 3)) (int 1))) (int 3)))))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d0_hi))
      (*
        d0
        (call
          half4
          (- (call int (shl (bit-and p0h (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr p0h (u 2)) (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr p0h (u 4)) (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr p0h (u 6)) (u 3)) (int 1))) (int 3)))))
    (decl
      half
      d1
      (call-t
        as_type
        (half)
        (call ushort (bit-or (call ushort (ref b1 (int 0))) (shl (call ushort (ref b1 (int 1))) (int 8))))))
    (decl uchar p1l (ref b1 (+ (u 2) quarter)))
    (decl uchar p1h (ref b1 (+ (u 6) quarter)))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d1_lo))
      (*
        d1
        (call
          half4
          (- (call int (shl (bit-and p1l (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr p1l (u 2)) (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr p1l (u 4)) (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr p1l (u 6)) (u 3)) (int 1))) (int 3)))))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d1_hi))
      (*
        d1
        (call
          half4
          (- (call int (shl (bit-and p1h (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr p1h (u 2)) (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr p1h (u 4)) (u 3)) (int 1))) (int 3))
          (- (call int (shl (bit-and (shr p1h (u 6)) (u 3)) (int 1))) (int 3))))))
  ((decl uint blk0 (shl kpair (u 1)))
    (decl uint n_blocks (shl n_k64 (u 1)))
    (decl
      (const device uchar *)
      b0
      (+ mat_base (* (+ (* (call ulong global_row) (call ulong n_blocks)) (call ulong blk0)) (ul 18))))
    (decl (const device uchar *) b1 (+ b0 (u 18)))
    (decl
      half
      d0
      (call-t
        as_type
        (half)
        (call ushort (bit-or (call ushort (ref b0 (int 0))) (shl (call ushort (ref b0 (int 1))) (int 8))))))
    (decl uint off (+ (u 2) (* quarter (u 4))))
    (decl uchar x0 (ref b0 (+ off (u 0))))
    (decl uchar x1 (ref b0 (+ off (u 1))))
    (decl uchar x2 (ref b0 (+ off (u 2))))
    (decl uchar x3 (ref b0 (+ off (u 3))))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d0_lo))
      (*
        d0
        (call
          half4
          (- (call int (bit-and x0 (u 15))) (int 8))
          (- (call int (bit-and x1 (u 15))) (int 8))
          (- (call int (bit-and x2 (u 15))) (int 8))
          (- (call int (bit-and x3 (u 15))) (int 8)))))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d0_hi))
      (*
        d0
        (call
          half4
          (- (call int (shr x0 (u 4))) (int 8))
          (- (call int (shr x1 (u 4))) (int 8))
          (- (call int (shr x2 (u 4))) (int 8))
          (- (call int (shr x3 (u 4))) (int 8)))))
    (decl
      half
      d1
      (call-t
        as_type
        (half)
        (call ushort (bit-or (call ushort (ref b1 (int 0))) (shl (call ushort (ref b1 (int 1))) (int 8))))))
    (decl uchar y0 (ref b1 (+ off (u 0))))
    (decl uchar y1 (ref b1 (+ off (u 1))))
    (decl uchar y2 (ref b1 (+ off (u 2))))
    (decl uchar y3 (ref b1 (+ off (u 3))))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d1_lo))
      (*
        d1
        (call
          half4
          (- (call int (bit-and y0 (u 15))) (int 8))
          (- (call int (bit-and y1 (u 15))) (int 8))
          (- (call int (bit-and y2 (u 15))) (int 8))
          (- (call int (bit-and y3 (u 15))) (int 8)))))
    (set!
      (deref-cast (threadgroup half4 *) (+ dst_sh d1_hi))
      (*
        d1
        (call
          half4
          (- (call int (shr y0 (u 4))) (int 8))
          (- (call int (shr y1 (u 4))) (int 8))
          (- (call int (shr y2 (u 4))) (int 8))
          (- (call int (shr y3 (u 4))) (int 8)))))))
    ))
          )))
    (inline-fn float4 apply_moe_act4 ((float4 g) (float4 u) (uint act_kind))
      (return
        (?:
          (== act_kind (u 1))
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
          (* (/ g (+ (f 1.0) (call exp (neg g)))) u))))
    (inline-fn float apply_moe_act ((float g) (float u) (uint act_kind))
      (return
        (?:
          (== act_kind (u 1))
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
          (* (/ g (+ (f 1.0) (call exp (neg g)))) u))))))
