;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure Homoiconic c-ast S-exprs: VPT Metal Shader Bundle (amx-ultra-wide-down-and-gram) (ZERO raw MSL strings).

(export emit-vpt-amx-ultra-wide-down-and-gram-ast)

(def (emit-vpt-amx-ultra-wide-down-and-gram-ast)
  '(
    (kernel kont_msl_vpt_amx_ws256_2bar_dn (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
  ((const device half *) mid (buffer 1))
  ((const device kont_vpt_group_desc_t *) groups (buffer 2))
  ((const device uint *) sorted_bk (buffer 3))
  ((device half *) out_bk (buffer 4))
  ((constant kont_vpt_moe_params_t &) p (buffer 5))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg simdgroup_index_in_threadgroup)
  (uint lane thread_index_in_simdgroup))
      (decl uint gidx (field tgid y))
      (decl uint rb (* (field tgid x) (u 64)))
      (if (or (>= gidx (field p n_groups)) (>= rb (field p hidden_dim))) ((return)))
      (decl kont_vpt_group_desc_t grp (ref groups gidx))
      (decl uint cnt (field grp count))
      (decl uint boff (field grp offset))
      (decl bool has_b (> cnt (u 128)))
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
      (decl uint n_k32 (shr (field p ffn_dim) (u 5)))
      (decl half iq4_lut (ref kKontIq4NlHalf (bit-and lane (u 15))))
      (tg-array float4 m_raw 640)
      (tg-array float4 wd_raw 320)
      (decl (threadgroup half *) m_sh (cast (threadgroup half *) m_raw))
      (decl (threadgroup half *) wd_sh (cast (threadgroup half *) wd_raw))
      (decl uint sm (shr sg (u 1)))
      (decl uint sn (bit-and sg (u 1)))
      (decl uint m0 (* sm (u 32)))
      (decl uint n0 (* sn (u 32)))
      (decl simdgroup_half8x8 c00 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 c01 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 c02 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 c03 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 c10 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 c11 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 c12 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 c13 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 c20 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 c21 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 c22 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 c23 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 c30 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 c31 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 c32 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 c33 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 d00 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 d01 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 d02 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 d03 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 d10 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 d11 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 d12 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 d13 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 d20 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 d21 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 d22 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 d23 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 d30 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 d31 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 d32 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 d33 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl uint lr (shr tid (u 2)))
      (decl uint q (bit-and tid (u 3)))
      (decl uint mr0 (shr tid (u 3)))
      (decl uint mc4 (shl (bit-and tid (u 7)) (u 2)))
      (for (decl uint kb (u 0)) (< kb n_k32) (++ kb)
        (decl uint ko (shl kb (u 5)))
        (call-stmt
          ws128_dec_k32_shuf
          (field pte down_ptr)
          dt_d
          (+ rb lr)
          (field p hidden_dim)
          kb
          n_k32
          lr
          q
          iq4_lut
          wd_sh)
        (pragma-unroll)
        (for (decl uint s (u 0)) (< s (u 4)) (++ s)
          (decl uint mr (+ (* s (u 32)) mr0))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ m_sh (* mr (u 40))) mc4))
            (?:
              (< mr cnt)
              (deref-cast
                (const device half4 *)
                (+
                  (+ (+ mid (* (call ulong (ref sorted_bk (+ boff mr))) (call ulong (field p ffn_dim)))) ko)
                  mc4))
              (call half4 (half 0.0)))))
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
          (decl simdgroup_half8x8 a0)
          (decl simdgroup_half8x8 a1)
          (decl simdgroup_half8x8 a2)
          (decl simdgroup_half8x8 a3)
          (decl simdgroup_half8x8 b0)
          (decl simdgroup_half8x8 b1)
          (decl simdgroup_half8x8 b2)
          (decl simdgroup_half8x8 b3)
          (call-stmt simdgroup_load a0 m_sh (int 40) (call ulong2 kk (+ m0 (int 0))) false)
          (call-stmt simdgroup_load a1 m_sh (int 40) (call ulong2 kk (+ m0 (int 8))) false)
          (call-stmt simdgroup_load a2 m_sh (int 40) (call ulong2 kk (+ m0 (int 16))) false)
          (call-stmt simdgroup_load a3 m_sh (int 40) (call ulong2 kk (+ m0 (int 24))) false)
          (call-stmt simdgroup_load b0 wd_sh (int 40) (call ulong2 kk (+ n0 (int 0))) true)
          (call-stmt simdgroup_load b1 wd_sh (int 40) (call ulong2 kk (+ n0 (int 8))) true)
          (call-stmt simdgroup_load b2 wd_sh (int 40) (call ulong2 kk (+ n0 (int 16))) true)
          (call-stmt simdgroup_load b3 wd_sh (int 40) (call ulong2 kk (+ n0 (int 24))) true)
          (call-stmt simdgroup_multiply_accumulate c00 a0 b0 c00)
          (call-stmt simdgroup_multiply_accumulate c01 a0 b1 c01)
          (call-stmt simdgroup_multiply_accumulate c02 a0 b2 c02)
          (call-stmt simdgroup_multiply_accumulate c03 a0 b3 c03)
          (call-stmt simdgroup_multiply_accumulate c10 a1 b0 c10)
          (call-stmt simdgroup_multiply_accumulate c11 a1 b1 c11)
          (call-stmt simdgroup_multiply_accumulate c12 a1 b2 c12)
          (call-stmt simdgroup_multiply_accumulate c13 a1 b3 c13)
          (call-stmt simdgroup_multiply_accumulate c20 a2 b0 c20)
          (call-stmt simdgroup_multiply_accumulate c21 a2 b1 c21)
          (call-stmt simdgroup_multiply_accumulate c22 a2 b2 c22)
          (call-stmt simdgroup_multiply_accumulate c23 a2 b3 c23)
          (call-stmt simdgroup_multiply_accumulate c30 a3 b0 c30)
          (call-stmt simdgroup_multiply_accumulate c31 a3 b1 c31)
          (call-stmt simdgroup_multiply_accumulate c32 a3 b2 c32)
          (call-stmt simdgroup_multiply_accumulate c33 a3 b3 c33))
        (tg-barrier)
        (if has_b
          ((pragma-unroll)
            (for (decl uint s (u 0)) (< s (u 4)) (++ s)
              (decl uint mr (+ (* s (u 32)) mr0))
              (decl uint gi (+ (u 128) mr))
              (set!
                (deref-cast (threadgroup half4 *) (+ (+ m_sh (* mr (u 40))) mc4))
                (?:
                  (< gi cnt)
                  (deref-cast
                    (const device half4 *)
                    (+
                      (+
                        (+ mid (* (call ulong (ref sorted_bk (+ boff gi))) (call ulong (field p ffn_dim))))
                        ko)
                      mc4))
                  (call half4 (half 0.0)))))
            (tg-barrier)
            (pragma-unroll)
            (for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
              (decl simdgroup_half8x8 a0)
              (decl simdgroup_half8x8 a1)
              (decl simdgroup_half8x8 a2)
              (decl simdgroup_half8x8 a3)
              (decl simdgroup_half8x8 b0)
              (decl simdgroup_half8x8 b1)
              (decl simdgroup_half8x8 b2)
              (decl simdgroup_half8x8 b3)
              (call-stmt simdgroup_load a0 m_sh (int 40) (call ulong2 kk (+ m0 (int 0))) false)
              (call-stmt simdgroup_load a1 m_sh (int 40) (call ulong2 kk (+ m0 (int 8))) false)
              (call-stmt simdgroup_load a2 m_sh (int 40) (call ulong2 kk (+ m0 (int 16))) false)
              (call-stmt simdgroup_load a3 m_sh (int 40) (call ulong2 kk (+ m0 (int 24))) false)
              (call-stmt simdgroup_load b0 wd_sh (int 40) (call ulong2 kk (+ n0 (int 0))) true)
              (call-stmt simdgroup_load b1 wd_sh (int 40) (call ulong2 kk (+ n0 (int 8))) true)
              (call-stmt simdgroup_load b2 wd_sh (int 40) (call ulong2 kk (+ n0 (int 16))) true)
              (call-stmt simdgroup_load b3 wd_sh (int 40) (call ulong2 kk (+ n0 (int 24))) true)
              (call-stmt simdgroup_multiply_accumulate d00 a0 b0 d00)
              (call-stmt simdgroup_multiply_accumulate d01 a0 b1 d01)
              (call-stmt simdgroup_multiply_accumulate d02 a0 b2 d02)
              (call-stmt simdgroup_multiply_accumulate d03 a0 b3 d03)
              (call-stmt simdgroup_multiply_accumulate d10 a1 b0 d10)
              (call-stmt simdgroup_multiply_accumulate d11 a1 b1 d11)
              (call-stmt simdgroup_multiply_accumulate d12 a1 b2 d12)
              (call-stmt simdgroup_multiply_accumulate d13 a1 b3 d13)
              (call-stmt simdgroup_multiply_accumulate d20 a2 b0 d20)
              (call-stmt simdgroup_multiply_accumulate d21 a2 b1 d21)
              (call-stmt simdgroup_multiply_accumulate d22 a2 b2 d22)
              (call-stmt simdgroup_multiply_accumulate d23 a2 b3 d23)
              (call-stmt simdgroup_multiply_accumulate d30 a3 b0 d30)
              (call-stmt simdgroup_multiply_accumulate d31 a3 b1 d31)
              (call-stmt simdgroup_multiply_accumulate d32 a3 b2 d32)
              (call-stmt simdgroup_multiply_accumulate d33 a3 b3 d33))
            (tg-barrier))))
      (for (decl uint half_m (u 0)) (< half_m (u 2)) (++ half_m)
        (if (== half_m (u 0))
          ((call-stmt simdgroup_store c00 (+ m_sh (* (+ (* sg (u 8)) (int 0)) (int 64))) (int 8) (int 0) false)
            (call-stmt
              simdgroup_store
              c01
              (+ m_sh (* (+ (* sg (u 8)) (int 1)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              c02
              (+ m_sh (* (+ (* sg (u 8)) (int 2)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              c03
              (+ m_sh (* (+ (* sg (u 8)) (int 3)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              c10
              (+ m_sh (* (+ (* sg (u 8)) (int 4)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              c11
              (+ m_sh (* (+ (* sg (u 8)) (int 5)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              c12
              (+ m_sh (* (+ (* sg (u 8)) (int 6)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              c13
              (+ m_sh (* (+ (* sg (u 8)) (int 7)) (int 64)))
              (int 8)
              (int 0)
              false))
          ((call-stmt simdgroup_store c20 (+ m_sh (* (+ (* sg (u 8)) (int 0)) (int 64))) (int 8) (int 0) false)
            (call-stmt
              simdgroup_store
              c21
              (+ m_sh (* (+ (* sg (u 8)) (int 1)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              c22
              (+ m_sh (* (+ (* sg (u 8)) (int 2)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              c23
              (+ m_sh (* (+ (* sg (u 8)) (int 3)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              c30
              (+ m_sh (* (+ (* sg (u 8)) (int 4)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              c31
              (+ m_sh (* (+ (* sg (u 8)) (int 5)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              c32
              (+ m_sh (* (+ (* sg (u 8)) (int 6)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              c33
              (+ m_sh (* (+ (* sg (u 8)) (int 7)) (int 64)))
              (int 8)
              (int 0)
              false)))
        (tg-barrier)
        (for (decl uint pass (u 0)) (< pass (u 4)) (++ pass)
          (decl uint elem (shl (+ tid (* pass (u 256))) (u 2)))
          (decl uint sgi (shr elem (u 9)))
          (decl uint rem9 (bit-and elem (u 511)))
          (decl uint ii (shr rem9 (u 8)))
          (decl uint jj (bit-and (shr rem9 (u 6)) (u 3)))
          (decl uint rem6 (bit-and rem9 (u 63)))
          (decl uint smi (shr sgi (u 1)))
          (decl uint sni (bit-and sgi (u 1)))
          (decl uint ti (+ (+ (+ (* smi (u 32)) (* half_m (u 16))) (* ii (u 8))) (shr rem6 (u 3))))
          (decl uint orow (+ (+ (+ rb (* sni (u 32))) (* jj (u 8))) (bit-and rem6 (u 7))))
          (if (and (< ti cnt) (< orow (field p hidden_dim)))
            ((set!
  (deref-cast
    (device half4 *)
    (+ (+ out_bk (* (call ulong (ref sorted_bk (+ boff ti))) (call ulong (field p hidden_dim)))) orow))
  (deref-cast (threadgroup half4 *) (+ m_sh elem)))
              )))
        (tg-barrier))
      (if (not has_b) ((return)))
      (for (decl uint half_m (u 0)) (< half_m (u 2)) (++ half_m)
        (if (== half_m (u 0))
          ((call-stmt simdgroup_store d00 (+ m_sh (* (+ (* sg (u 8)) (int 0)) (int 64))) (int 8) (int 0) false)
            (call-stmt
              simdgroup_store
              d01
              (+ m_sh (* (+ (* sg (u 8)) (int 1)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              d02
              (+ m_sh (* (+ (* sg (u 8)) (int 2)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              d03
              (+ m_sh (* (+ (* sg (u 8)) (int 3)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              d10
              (+ m_sh (* (+ (* sg (u 8)) (int 4)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              d11
              (+ m_sh (* (+ (* sg (u 8)) (int 5)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              d12
              (+ m_sh (* (+ (* sg (u 8)) (int 6)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              d13
              (+ m_sh (* (+ (* sg (u 8)) (int 7)) (int 64)))
              (int 8)
              (int 0)
              false))
          ((call-stmt simdgroup_store d20 (+ m_sh (* (+ (* sg (u 8)) (int 0)) (int 64))) (int 8) (int 0) false)
            (call-stmt
              simdgroup_store
              d21
              (+ m_sh (* (+ (* sg (u 8)) (int 1)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              d22
              (+ m_sh (* (+ (* sg (u 8)) (int 2)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              d23
              (+ m_sh (* (+ (* sg (u 8)) (int 3)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              d30
              (+ m_sh (* (+ (* sg (u 8)) (int 4)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              d31
              (+ m_sh (* (+ (* sg (u 8)) (int 5)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              d32
              (+ m_sh (* (+ (* sg (u 8)) (int 6)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              d33
              (+ m_sh (* (+ (* sg (u 8)) (int 7)) (int 64)))
              (int 8)
              (int 0)
              false)))
        (tg-barrier)
        (for (decl uint pass (u 0)) (< pass (u 4)) (++ pass)
          (decl uint elem (shl (+ tid (* pass (u 256))) (u 2)))
          (decl uint sgi (shr elem (u 9)))
          (decl uint rem9 (bit-and elem (u 511)))
          (decl uint ii (shr rem9 (u 8)))
          (decl uint jj (bit-and (shr rem9 (u 6)) (u 3)))
          (decl uint rem6 (bit-and rem9 (u 63)))
          (decl uint smi (shr sgi (u 1)))
          (decl uint sni (bit-and sgi (u 1)))
          (decl
            uint
            ti
            (+ (+ (+ (+ (u 128) (* smi (u 32))) (* half_m (u 16))) (* ii (u 8))) (shr rem6 (u 3))))
          (decl uint orow (+ (+ (+ rb (* sni (u 32))) (* jj (u 8))) (bit-and rem6 (u 7))))
          (if (and (< ti cnt) (< orow (field p hidden_dim)))
            ((set!
  (deref-cast
    (device half4 *)
    (+ (+ out_bk (* (call ulong (ref sorted_bk (+ boff ti))) (call ulong (field p hidden_dim)))) orow))
  (deref-cast (threadgroup half4 *) (+ m_sh elem)))
              )))
        (tg-barrier)))
    (kernel kont_msl_vpt_gdn_wy_gram_amx_f32 (((const device float *) Q_in (buffer 0))
  ((const device float *) K_in (buffer 1))
  ((const device float *) alpha (buffer 2))
  ((device float *) gram (buffer 3))
  ((constant kont_gpu_gdn_wy_params_t &) p (buffer 4))
  (uint tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg simdgroup_index_in_threadgroup)
  (uint lane thread_index_in_simdgroup))
      (decl uint h tgid)
      (if (>= h (field p n_heads)) ((return)))
      (decl uint T (field p chunk_tokens))
      (decl uint DK (field p d_k))
      (decl
        uint
        eff_commit
        (?: (!= (bit-and (field p flags) (u 1)) (u 0)) (u 0) (call min (field p commit_len) T)))
      (decl (const device float *) Qh (+ Q_in (* (* (call ulong h) (call ulong T)) (call ulong DK))))
      (decl (const device float *) Kh (+ K_in (* (* (call ulong h) (call ulong T)) (call ulong DK))))
      (decl (const device float *) ah (+ alpha (* (call ulong h) (call ulong T))))
      (decl (device float *) gh (+ gram (* (call ulong h) (ul 2116))))
      (decl (device float *) A_g gh)
      (decl (device float *) B_g (+ gh (u 1024)))
      (decl (device float *) cum_g (+ gh (u 2048)))
      (decl (device float *) wdec_g (+ gh (u 2080)))
      (decl (device float *) meta_g (+ gh (u 2112)))
      (tg-array float G_sh 1024)
      (tg-array float Q_sh 1024)
      (tg-array float K_sh 1024)
      (if (== tid (u 0))
        ((decl float acc (f 1.0))
          (for (decl uint t (u 0)) (< t T) (++ t)
            (*= acc (ref ah t))
            (set! (ref cum_g t) acc)
            (set! (ref G_sh (+ (* t (u 32)) t)) (f 1.0))
            (for (decl uint s t) (> s (u 0)) (-- s)
              (set! (ref G_sh (+ (* t (u 32)) (- s (u 1)))) (* (ref G_sh (+ (* t (u 32)) s)) (ref ah s)))))
          (if (> eff_commit (u 0))
            ((decl uint last (- eff_commit (u 1)))
              (set! (ref wdec_g last) (f 1.0))
              (for (decl uint s last) (> s (u 0)) (-- s)
                (set! (ref wdec_g (- s (u 1))) (* (ref wdec_g s) (ref ah s))))
              (set! (ref meta_g (int 0)) (* (ref wdec_g (int 0)) (ref ah (int 0)))))
            ((set! (ref meta_g (int 0)) (f 1.0))))))
      (decl simdgroup_float8x8 kk0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 kk1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 kk2 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 kk3 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 qk0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 qk1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 qk2 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 qk3 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint lr (shr tid (u 2)))
      (decl uint lc8 (shl (bit-and tid (u 3)) (u 3)))
      (for (decl uint ik (u 0)) (< ik DK) (+= ik (u 32))
        (decl
          (const device float4 *)
          qp
          (cast (const device float4 *) (+ (+ (+ Qh (* (call ulong lr) (call ulong DK))) ik) lc8)))
        (decl
          (const device float4 *)
          kp
          (cast (const device float4 *) (+ (+ (+ Kh (* (call ulong lr) (call ulong DK))) ik) lc8)))
        (set!
          (deref-cast (threadgroup float4 *) (+ (+ Q_sh (* lr (u 32))) lc8))
          (?: (< lr T) (ref qp (int 0)) (call float4 (f 0.0))))
        (set!
          (deref-cast (threadgroup float4 *) (+ (+ (+ Q_sh (* lr (u 32))) lc8) (u 4)))
          (?: (< lr T) (ref qp (int 1)) (call float4 (f 0.0))))
        (set!
          (deref-cast (threadgroup float4 *) (+ (+ K_sh (* lr (u 32))) lc8))
          (?: (< lr T) (ref kp (int 0)) (call float4 (f 0.0))))
        (set!
          (deref-cast (threadgroup float4 *) (+ (+ (+ K_sh (* lr (u 32))) lc8) (u 4)))
          (?: (< lr T) (ref kp (int 1)) (call float4 (f 0.0))))
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint d (u 0)) (< d (u 32)) (+= d (u 8))
          (decl simdgroup_float8x8 aq)
          (decl simdgroup_float8x8 ak)
          (decl simdgroup_float8x8 bt0)
          (decl simdgroup_float8x8 bt1)
          (decl simdgroup_float8x8 bt2)
          (decl simdgroup_float8x8 bt3)
          (call-stmt simdgroup_load aq Q_sh (int 32) (call ulong2 d (* sg (u 8))) false)
          (call-stmt simdgroup_load ak K_sh (int 32) (call ulong2 d (* sg (u 8))) false)
          (call-stmt simdgroup_load bt0 K_sh (int 32) (call ulong2 d (u 0)) true)
          (call-stmt simdgroup_load bt1 K_sh (int 32) (call ulong2 d (u 8)) true)
          (call-stmt simdgroup_load bt2 K_sh (int 32) (call ulong2 d (u 16)) true)
          (call-stmt simdgroup_load bt3 K_sh (int 32) (call ulong2 d (u 24)) true)
          (call-stmt simdgroup_multiply_accumulate kk0 ak bt0 kk0)
          (call-stmt simdgroup_multiply_accumulate kk1 ak bt1 kk1)
          (call-stmt simdgroup_multiply_accumulate kk2 ak bt2 kk2)
          (call-stmt simdgroup_multiply_accumulate kk3 ak bt3 kk3)
          (call-stmt simdgroup_multiply_accumulate qk0 aq bt0 qk0)
          (call-stmt simdgroup_multiply_accumulate qk1 aq bt1 qk1)
          (call-stmt simdgroup_multiply_accumulate qk2 aq bt2 qk2)
          (call-stmt simdgroup_multiply_accumulate qk3 aq bt3 qk3))
        (tg-barrier))
      (call-stmt
        simdgroup_store
        kk0
        (+ K_sh (* (* sg (u 8)) (u 32)))
        (int 32)
        (call ulong2 (u 0) (u 0))
        false)
      (call-stmt
        simdgroup_store
        kk1
        (+ K_sh (* (* sg (u 8)) (u 32)))
        (int 32)
        (call ulong2 (u 8) (u 0))
        false)
      (call-stmt
        simdgroup_store
        kk2
        (+ K_sh (* (* sg (u 8)) (u 32)))
        (int 32)
        (call ulong2 (u 16) (u 0))
        false)
      (call-stmt
        simdgroup_store
        kk3
        (+ K_sh (* (* sg (u 8)) (u 32)))
        (int 32)
        (call ulong2 (u 24) (u 0))
        false)
      (call-stmt
        simdgroup_store
        qk0
        (+ Q_sh (* (* sg (u 8)) (u 32)))
        (int 32)
        (call ulong2 (u 0) (u 0))
        false)
      (call-stmt
        simdgroup_store
        qk1
        (+ Q_sh (* (* sg (u 8)) (u 32)))
        (int 32)
        (call ulong2 (u 8) (u 0))
        false)
      (call-stmt
        simdgroup_store
        qk2
        (+ Q_sh (* (* sg (u 8)) (u 32)))
        (int 32)
        (call ulong2 (u 16) (u 0))
        false)
      (call-stmt
        simdgroup_store
        qk3
        (+ Q_sh (* (* sg (u 8)) (u 32)))
        (int 32)
        (call ulong2 (u 24) (u 0))
        false)
      (tg-barrier)
      (for (decl uint t sg) (< t T) (+= t (u 4))
        (decl uint s lane)
        (if (< s T)
          ((decl float gts (?: (<= s t) (ref G_sh (+ (* t (u 32)) s)) (f 0.0)))
            (set!
              (ref B_g (+ (* t (u 32)) s))
              (?: (<= s t) (* gts (ref Q_sh (+ (* t (u 32)) s))) (f 0.0)))
            (set! (ref A_g (+ (* t (u 32)) s)) (?: (< s t) (* gts (ref K_sh (+ (* t (u 32)) s))) (f 0.0)))))))))
