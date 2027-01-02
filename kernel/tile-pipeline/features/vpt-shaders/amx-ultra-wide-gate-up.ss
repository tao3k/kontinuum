;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure Homoiconic c-ast S-exprs: VPT Metal Shader Bundle (amx-ultra-wide-gate-up) (ZERO raw MSL strings).

(export emit-vpt-amx-ultra-wide-gate-up-ast)

(def (emit-vpt-amx-ultra-wide-gate-up-ast)
  '(
    (kernel kont_msl_vpt_amx_ws256_2bar_gu_h (((const device kont_gpu_expert_pte_t *) vpt (buffer 0))
  ((const device half *) x_h (buffer 1))
  ((const device kont_vpt_group_desc_t *) groups (buffer 2))
  ((const device uint *) sorted_tok (buffer 3))
  ((const device uint *) sorted_bk (buffer 4))
  ((device half *) mid (buffer 5))
  ((constant kont_vpt_moe_params_t &) p (buffer 6))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg simdgroup_index_in_threadgroup)
  (uint lane thread_index_in_simdgroup))
      (decl uint gidx (field tgid y))
      (decl uint rb (* (field tgid x) (u 32)))
      (if (or (>= gidx (field p n_groups)) (>= rb (field p ffn_dim))) ((return)))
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
        dt_g
        (?: (< kVptSpecDtype0 (u 255)) kVptSpecDtype0 (bit-and (field pte dtype_flags) (u 255))))
      (decl
        uint
        dt_u
        (?:
          (< kVptSpecDtype1 (u 255))
          kVptSpecDtype1
          (bit-and (shr (field pte dtype_flags) (u 8)) (u 255))))
      (decl uint n_k32 (shr (field p hidden_dim) (u 5)))
      (decl half iq4_lut (ref kKontIq4NlHalf (bit-and lane (u 15))))
      (tg-array float4 x_raw 640)
      (tg-array float4 wg_raw 160)
      (tg-array float4 wu_raw 160)
      (decl (threadgroup half *) x_sh (cast (threadgroup half *) x_raw))
      (decl (threadgroup half *) wg_sh (cast (threadgroup half *) wg_raw))
      (decl (threadgroup half *) wu_sh (cast (threadgroup half *) wu_raw))
      (decl uint sm (shr sg (u 1)))
      (decl uint sn (bit-and sg (u 1)))
      (decl uint m0 (* sm (u 32)))
      (decl uint n0 (* sn (u 16)))
      (decl uint n1 (+ n0 (u 8)))
      (decl simdgroup_half8x8 g00 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 g01 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 g10 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 g11 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 g20 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 g21 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 g30 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 g31 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 u00 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 u01 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 u10 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 u11 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 u20 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 u21 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 u30 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 u31 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 gb00 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 gb01 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 gb10 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 gb11 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 gb20 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 gb21 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 gb30 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 gb31 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 ub00 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 ub01 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 ub10 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 ub11 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 ub20 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 ub21 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 ub30 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl simdgroup_half8x8 ub31 (call-t make_filled_simdgroup_matrix (half 8 8) (half 0.0)))
      (decl uint is_up (shr tid (u 7)))
      (decl uint t128 (bit-and tid (u 127)))
      (decl uint lr (shr t128 (u 2)))
      (decl uint q (bit-and t128 (u 3)))
      (decl uint xr0 (shr tid (u 3)))
      (decl uint xc4 (shl (bit-and tid (u 7)) (u 2)))
      (decl (const device uchar *) wptr (?: (== is_up (u 0)) (field pte gate_ptr) (field pte up_ptr)))
      (decl uint wdt (?: (== is_up (u 0)) dt_g dt_u))
      (decl (threadgroup half *) wdst (?: (== is_up (u 0)) wg_sh wu_sh))
      (for (decl uint kb (u 0)) (< kb n_k32) (++ kb)
        (decl uint ko (shl kb (u 5)))
        (call-stmt ws128_dec_k32_shuf wptr wdt (+ rb lr) (field p ffn_dim) kb n_k32 lr q iq4_lut wdst)
        (pragma-unroll)
        (for (decl uint s (u 0)) (< s (u 4)) (++ s)
          (decl uint xr (+ (* s (u 32)) xr0))
          (set!
            (deref-cast (threadgroup half4 *) (+ (+ x_sh (* xr (u 40))) xc4))
            (?:
              (< xr cnt)
              (deref-cast
                (const device half4 *)
                (+
                  (+
                    (+ x_h (* (call ulong (ref sorted_tok (+ boff xr))) (call ulong (field p hidden_dim))))
                    ko)
                  xc4))
              (call half4 (half 0.0)))))
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
          (decl simdgroup_half8x8 a0)
          (decl simdgroup_half8x8 a1)
          (decl simdgroup_half8x8 a2)
          (decl simdgroup_half8x8 a3)
          (decl simdgroup_half8x8 bg0)
          (decl simdgroup_half8x8 bg1)
          (decl simdgroup_half8x8 bu0)
          (decl simdgroup_half8x8 bu1)
          (call-stmt simdgroup_load a0 x_sh (int 40) (call ulong2 kk (+ m0 (int 0))) false)
          (call-stmt simdgroup_load a1 x_sh (int 40) (call ulong2 kk (+ m0 (int 8))) false)
          (call-stmt simdgroup_load a2 x_sh (int 40) (call ulong2 kk (+ m0 (int 16))) false)
          (call-stmt simdgroup_load a3 x_sh (int 40) (call ulong2 kk (+ m0 (int 24))) false)
          (call-stmt simdgroup_load bg0 wg_sh (int 40) (call ulong2 kk n0) true)
          (call-stmt simdgroup_load bg1 wg_sh (int 40) (call ulong2 kk n1) true)
          (call-stmt simdgroup_multiply_accumulate g00 a0 bg0 g00)
          (call-stmt simdgroup_multiply_accumulate g01 a0 bg1 g01)
          (call-stmt simdgroup_multiply_accumulate g10 a1 bg0 g10)
          (call-stmt simdgroup_multiply_accumulate g11 a1 bg1 g11)
          (call-stmt simdgroup_multiply_accumulate g20 a2 bg0 g20)
          (call-stmt simdgroup_multiply_accumulate g21 a2 bg1 g21)
          (call-stmt simdgroup_multiply_accumulate g30 a3 bg0 g30)
          (call-stmt simdgroup_multiply_accumulate g31 a3 bg1 g31)
          (call-stmt simdgroup_load bu0 wu_sh (int 40) (call ulong2 kk n0) true)
          (call-stmt simdgroup_load bu1 wu_sh (int 40) (call ulong2 kk n1) true)
          (call-stmt simdgroup_multiply_accumulate u00 a0 bu0 u00)
          (call-stmt simdgroup_multiply_accumulate u01 a0 bu1 u01)
          (call-stmt simdgroup_multiply_accumulate u10 a1 bu0 u10)
          (call-stmt simdgroup_multiply_accumulate u11 a1 bu1 u11)
          (call-stmt simdgroup_multiply_accumulate u20 a2 bu0 u20)
          (call-stmt simdgroup_multiply_accumulate u21 a2 bu1 u21)
          (call-stmt simdgroup_multiply_accumulate u30 a3 bu0 u30)
          (call-stmt simdgroup_multiply_accumulate u31 a3 bu1 u31))
        (tg-barrier)
        (if has_b
          ((pragma-unroll)
            (for (decl uint s (u 0)) (< s (u 4)) (++ s)
              (decl uint xr (+ (* s (u 32)) xr0))
              (decl uint gi (+ (u 128) xr))
              (set!
                (deref-cast (threadgroup half4 *) (+ (+ x_sh (* xr (u 40))) xc4))
                (?:
                  (< gi cnt)
                  (deref-cast
                    (const device half4 *)
                    (+
                      (+
                        (+
                          x_h
                          (* (call ulong (ref sorted_tok (+ boff gi))) (call ulong (field p hidden_dim))))
                        ko)
                      xc4))
                  (call half4 (half 0.0)))))
            (tg-barrier)
            (pragma-unroll)
            (for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
              (decl simdgroup_half8x8 a0)
              (decl simdgroup_half8x8 a1)
              (decl simdgroup_half8x8 a2)
              (decl simdgroup_half8x8 a3)
              (decl simdgroup_half8x8 bg0)
              (decl simdgroup_half8x8 bg1)
              (decl simdgroup_half8x8 bu0)
              (decl simdgroup_half8x8 bu1)
              (call-stmt simdgroup_load a0 x_sh (int 40) (call ulong2 kk (+ m0 (int 0))) false)
              (call-stmt simdgroup_load a1 x_sh (int 40) (call ulong2 kk (+ m0 (int 8))) false)
              (call-stmt simdgroup_load a2 x_sh (int 40) (call ulong2 kk (+ m0 (int 16))) false)
              (call-stmt simdgroup_load a3 x_sh (int 40) (call ulong2 kk (+ m0 (int 24))) false)
              (call-stmt simdgroup_load bg0 wg_sh (int 40) (call ulong2 kk n0) true)
              (call-stmt simdgroup_load bg1 wg_sh (int 40) (call ulong2 kk n1) true)
              (call-stmt simdgroup_multiply_accumulate gb00 a0 bg0 gb00)
              (call-stmt simdgroup_multiply_accumulate gb01 a0 bg1 gb01)
              (call-stmt simdgroup_multiply_accumulate gb10 a1 bg0 gb10)
              (call-stmt simdgroup_multiply_accumulate gb11 a1 bg1 gb11)
              (call-stmt simdgroup_multiply_accumulate gb20 a2 bg0 gb20)
              (call-stmt simdgroup_multiply_accumulate gb21 a2 bg1 gb21)
              (call-stmt simdgroup_multiply_accumulate gb30 a3 bg0 gb30)
              (call-stmt simdgroup_multiply_accumulate gb31 a3 bg1 gb31)
              (call-stmt simdgroup_load bu0 wu_sh (int 40) (call ulong2 kk n0) true)
              (call-stmt simdgroup_load bu1 wu_sh (int 40) (call ulong2 kk n1) true)
              (call-stmt simdgroup_multiply_accumulate ub00 a0 bu0 ub00)
              (call-stmt simdgroup_multiply_accumulate ub01 a0 bu1 ub01)
              (call-stmt simdgroup_multiply_accumulate ub10 a1 bu0 ub10)
              (call-stmt simdgroup_multiply_accumulate ub11 a1 bu1 ub11)
              (call-stmt simdgroup_multiply_accumulate ub20 a2 bu0 ub20)
              (call-stmt simdgroup_multiply_accumulate ub21 a2 bu1 ub21)
              (call-stmt simdgroup_multiply_accumulate ub30 a3 bu0 ub30)
              (call-stmt simdgroup_multiply_accumulate ub31 a3 bu1 ub31))
            (tg-barrier))))
      (decl (threadgroup half *) uh (?: (== sn (u 0)) wg_sh wu_sh))
      (for (decl uint half_m (u 0)) (< half_m (u 2)) (++ half_m)
        (if (== half_m (u 0))
          ((call-stmt simdgroup_store g00 (+ x_sh (* (+ (* sg (u 4)) (int 0)) (int 64))) (int 8) (int 0) false)
            (call-stmt
              simdgroup_store
              g01
              (+ x_sh (* (+ (* sg (u 4)) (int 1)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              g10
              (+ x_sh (* (+ (* sg (u 4)) (int 2)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              g11
              (+ x_sh (* (+ (* sg (u 4)) (int 3)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              u00
              (+ uh (* (+ (* sm (u 4)) (int 0)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              u01
              (+ uh (* (+ (* sm (u 4)) (int 1)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              u10
              (+ uh (* (+ (* sm (u 4)) (int 2)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              u11
              (+ uh (* (+ (* sm (u 4)) (int 3)) (int 64)))
              (int 8)
              (int 0)
              false))
          ((call-stmt simdgroup_store g20 (+ x_sh (* (+ (* sg (u 4)) (int 0)) (int 64))) (int 8) (int 0) false)
            (call-stmt
              simdgroup_store
              g21
              (+ x_sh (* (+ (* sg (u 4)) (int 1)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              g30
              (+ x_sh (* (+ (* sg (u 4)) (int 2)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              g31
              (+ x_sh (* (+ (* sg (u 4)) (int 3)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              u20
              (+ uh (* (+ (* sm (u 4)) (int 0)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              u21
              (+ uh (* (+ (* sm (u 4)) (int 1)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              u30
              (+ uh (* (+ (* sm (u 4)) (int 2)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              u31
              (+ uh (* (+ (* sm (u 4)) (int 3)) (int 64)))
              (int 8)
              (int 0)
              false)))
        (tg-barrier)
        (for (decl uint pass (u 0)) (< pass (u 2)) (++ pass)
          (decl uint elem (shl (+ tid (* pass (u 256))) (u 2)))
          (decl uint sgi (shr elem (u 8)))
          (decl uint blk (bit-and (shr elem (u 6)) (u 3)))
          (decl uint rem (bit-and elem (u 63)))
          (decl uint smi (shr sgi (u 1)))
          (decl uint sni (bit-and sgi (u 1)))
          (decl
            uint
            ti
            (+ (+ (+ (* smi (u 32)) (* half_m (u 16))) (* (shr blk (u 1)) (u 8))) (shr rem (u 3))))
          (decl uint orow (+ (+ (+ rb (* sni (u 16))) (* (bit-and blk (u 1)) (u 8))) (bit-and rem (u 7))))
          (if (and (< ti cnt) (< orow (field p ffn_dim)))
            ((decl float4 gv (call float4 (deref-cast (threadgroup half4 *) (+ x_sh elem))))
              (decl uint uoff (+ (* (+ (* smi (u 4)) blk) (u 64)) rem))
              (decl
                float4
                uv
                (call
                  float4
                  (?:
                    (== sni (u 0))
                    (deref-cast (threadgroup half4 *) (+ wg_sh uoff))
                    (deref-cast (threadgroup half4 *) (+ wu_sh uoff)))))
              (set!
                (deref-cast
                  (device half4 *)
                  (+
                    (+ mid (* (call ulong (ref sorted_bk (+ boff ti))) (call ulong (field p ffn_dim))))
                    orow))
                (call half4 (call apply_moe_act4 gv uv (field p act_kind)))))))
        (tg-barrier))
      (if (not has_b) ((return)))
      (for (decl uint half_m (u 0)) (< half_m (u 2)) (++ half_m)
        (if (== half_m (u 0))
          ((call-stmt simdgroup_store gb00 (+ x_sh (* (+ (* sg (u 4)) (int 0)) (int 64))) (int 8) (int 0) false)
            (call-stmt
              simdgroup_store
              gb01
              (+ x_sh (* (+ (* sg (u 4)) (int 1)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              gb10
              (+ x_sh (* (+ (* sg (u 4)) (int 2)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              gb11
              (+ x_sh (* (+ (* sg (u 4)) (int 3)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              ub00
              (+ uh (* (+ (* sm (u 4)) (int 0)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              ub01
              (+ uh (* (+ (* sm (u 4)) (int 1)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              ub10
              (+ uh (* (+ (* sm (u 4)) (int 2)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              ub11
              (+ uh (* (+ (* sm (u 4)) (int 3)) (int 64)))
              (int 8)
              (int 0)
              false))
          ((call-stmt simdgroup_store gb20 (+ x_sh (* (+ (* sg (u 4)) (int 0)) (int 64))) (int 8) (int 0) false)
            (call-stmt
              simdgroup_store
              gb21
              (+ x_sh (* (+ (* sg (u 4)) (int 1)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              gb30
              (+ x_sh (* (+ (* sg (u 4)) (int 2)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              gb31
              (+ x_sh (* (+ (* sg (u 4)) (int 3)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              ub20
              (+ uh (* (+ (* sm (u 4)) (int 0)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              ub21
              (+ uh (* (+ (* sm (u 4)) (int 1)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              ub30
              (+ uh (* (+ (* sm (u 4)) (int 2)) (int 64)))
              (int 8)
              (int 0)
              false)
            (call-stmt
              simdgroup_store
              ub31
              (+ uh (* (+ (* sm (u 4)) (int 3)) (int 64)))
              (int 8)
              (int 0)
              false)))
        (tg-barrier)
        (for (decl uint pass (u 0)) (< pass (u 2)) (++ pass)
          (decl uint elem (shl (+ tid (* pass (u 256))) (u 2)))
          (decl uint sgi (shr elem (u 8)))
          (decl uint blk (bit-and (shr elem (u 6)) (u 3)))
          (decl uint rem (bit-and elem (u 63)))
          (decl uint smi (shr sgi (u 1)))
          (decl uint sni (bit-and sgi (u 1)))
          (decl
            uint
            ti
            (+
              (+ (+ (+ (u 128) (* smi (u 32))) (* half_m (u 16))) (* (shr blk (u 1)) (u 8)))
              (shr rem (u 3))))
          (decl uint orow (+ (+ (+ rb (* sni (u 16))) (* (bit-and blk (u 1)) (u 8))) (bit-and rem (u 7))))
          (if (and (< ti cnt) (< orow (field p ffn_dim)))
            ((decl float4 gv (call float4 (deref-cast (threadgroup half4 *) (+ x_sh elem))))
              (decl uint uoff (+ (* (+ (* smi (u 4)) blk) (u 64)) rem))
              (decl
                float4
                uv
                (call
                  float4
                  (?:
                    (== sni (u 0))
                    (deref-cast (threadgroup half4 *) (+ wg_sh uoff))
                    (deref-cast (threadgroup half4 *) (+ wu_sh uoff)))))
              (set!
                (deref-cast
                  (device half4 *)
                  (+
                    (+ mid (* (call ulong (ref sorted_bk (+ boff ti))) (call ulong (field p ffn_dim))))
                    orow))
                (call half4 (call apply_moe_act4 gv uv (field p act_kind)))))))
        (tg-barrier)))))
