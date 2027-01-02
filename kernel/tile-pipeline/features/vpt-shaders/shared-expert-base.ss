;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; Pure Homoiconic c-ast S-exprs: VPT Metal Shader Bundle (shared-expert-base) (ZERO raw MSL strings).

(export emit-vpt-shared-expert-base-ast)

(def (emit-vpt-shared-expert-base-ast)
  '(
    (inline-fn float sh_sw8_dot_blk32_f32x (((const device uchar *) mat) (uint dt) (uint row) (uint bk) (uint n_blk) ((const device float *) xb))
      (decl uint k0 (shl bk (u 5)))
      (decl (const device float4 *) p (cast (const device float4 *) (+ xb k0)))
      (if (== dt (u 4))
        ((decl
  (const device uchar *)
  blk
  (+ mat (* (+ (* (call ulong row) (call ulong n_blk)) (call ulong bk)) (ul 34))))
          (decl float d (call float (deref-cast (const device half *) blk)))
          (decl (const device char2 *) q (cast (const device char2 *) (+ blk (u 2))))
          (decl
            half
            dp
            (+
              (+
                (+
                  (+
                    (+
                      (+
                        (+
                          (call
                            dot
                            (call half4 (call half2 (ref q (int 0))) (call half2 (ref q (int 1))))
                            (call half4 (ref p (int 0))))
                          (call
                            dot
                            (call half4 (call half2 (ref q (int 2))) (call half2 (ref q (int 3))))
                            (call half4 (ref p (int 1)))))
                        (call
                          dot
                          (call half4 (call half2 (ref q (int 4))) (call half2 (ref q (int 5))))
                          (call half4 (ref p (int 2)))))
                      (call
                        dot
                        (call half4 (call half2 (ref q (int 6))) (call half2 (ref q (int 7))))
                        (call half4 (ref p (int 3)))))
                    (call
                      dot
                      (call half4 (call half2 (ref q (int 8))) (call half2 (ref q (int 9))))
                      (call half4 (ref p (int 4)))))
                  (call
                    dot
                    (call half4 (call half2 (ref q (int 10))) (call half2 (ref q (int 11))))
                    (call half4 (ref p (int 5)))))
                (call
                  dot
                  (call half4 (call half2 (ref q (int 12))) (call half2 (ref q (int 13))))
                  (call half4 (ref p (int 6)))))
              (call
                dot
                (call half4 (call half2 (ref q (int 14))) (call half2 (ref q (int 15))))
                (call half4 (ref p (int 7))))))
          (return (* (call float dp) d))))
      (decl
        (const device ushort *)
        b16
        (cast
          (const device ushort *)
          (+ mat (* (+ (* (call ulong row) (call ulong n_blk)) (call ulong bk)) (ul 18)))))
      (decl float d (call float (call-t as_type (half) (ref b16 (int 0)))))
      (decl uint q0 (bit-or (call uint (ref b16 (int 1))) (shl (call uint (ref b16 (int 2))) (u 16))))
      (decl uint q1 (bit-or (call uint (ref b16 (int 3))) (shl (call uint (ref b16 (int 4))) (u 16))))
      (decl uint q2 (bit-or (call uint (ref b16 (int 5))) (shl (call uint (ref b16 (int 6))) (u 16))))
      (decl uint q3 (bit-or (call uint (ref b16 (int 7))) (shl (call uint (ref b16 (int 8))) (u 16))))
      (decl
        half
        dp
        (+
          (+
            (+
              (+
                (+
                  (+
                    (+
                      (call dot (call sw8_u4_to_q4_lo q0) (call half4 (ref p (int 0))))
                      (call dot (call sw8_u4_to_q4_lo q1) (call half4 (ref p (int 1)))))
                    (call dot (call sw8_u4_to_q4_lo q2) (call half4 (ref p (int 2)))))
                  (call dot (call sw8_u4_to_q4_lo q3) (call half4 (ref p (int 3)))))
                (call dot (call sw8_u4_to_q4_hi q0) (call half4 (ref p (int 4)))))
              (call dot (call sw8_u4_to_q4_hi q1) (call half4 (ref p (int 5)))))
            (call dot (call sw8_u4_to_q4_hi q2) (call half4 (ref p (int 6)))))
          (call dot (call sw8_u4_to_q4_hi q3) (call half4 (ref p (int 7))))))
      (return (* (call float dp) d)))
    (inline-fn float sh_sw8_dot_blk32_h4x (((const device uchar *) mat) (uint dt) (uint row) (uint bk) (uint n_blk) ((const device half *) mb))
      (decl uint k0 (shl bk (u 5)))
      (decl (const device half4 *) p (cast (const device half4 *) (+ mb k0)))
      (if (== dt (u 4))
        ((decl
  (const device uchar *)
  blk
  (+ mat (* (+ (* (call ulong row) (call ulong n_blk)) (call ulong bk)) (ul 34))))
          (decl float d (call float (deref-cast (const device half *) blk)))
          (decl (const device char2 *) q (cast (const device char2 *) (+ blk (u 2))))
          (decl
            half
            dp
            (+
              (+
                (+
                  (+
                    (+
                      (+
                        (+
                          (call
                            dot
                            (call half4 (call half2 (ref q (int 0))) (call half2 (ref q (int 1))))
                            (ref p (int 0)))
                          (call
                            dot
                            (call half4 (call half2 (ref q (int 2))) (call half2 (ref q (int 3))))
                            (ref p (int 1))))
                        (call
                          dot
                          (call half4 (call half2 (ref q (int 4))) (call half2 (ref q (int 5))))
                          (ref p (int 2))))
                      (call
                        dot
                        (call half4 (call half2 (ref q (int 6))) (call half2 (ref q (int 7))))
                        (ref p (int 3))))
                    (call
                      dot
                      (call half4 (call half2 (ref q (int 8))) (call half2 (ref q (int 9))))
                      (ref p (int 4))))
                  (call
                    dot
                    (call half4 (call half2 (ref q (int 10))) (call half2 (ref q (int 11))))
                    (ref p (int 5))))
                (call
                  dot
                  (call half4 (call half2 (ref q (int 12))) (call half2 (ref q (int 13))))
                  (ref p (int 6))))
              (call
                dot
                (call half4 (call half2 (ref q (int 14))) (call half2 (ref q (int 15))))
                (ref p (int 7)))))
          (return (* (call float dp) d))))
      (decl
        (const device ushort *)
        b16
        (cast
          (const device ushort *)
          (+ mat (* (+ (* (call ulong row) (call ulong n_blk)) (call ulong bk)) (ul 18)))))
      (decl float d (call float (call-t as_type (half) (ref b16 (int 0)))))
      (decl uint q0 (bit-or (call uint (ref b16 (int 1))) (shl (call uint (ref b16 (int 2))) (u 16))))
      (decl uint q1 (bit-or (call uint (ref b16 (int 3))) (shl (call uint (ref b16 (int 4))) (u 16))))
      (decl uint q2 (bit-or (call uint (ref b16 (int 5))) (shl (call uint (ref b16 (int 6))) (u 16))))
      (decl uint q3 (bit-or (call uint (ref b16 (int 7))) (shl (call uint (ref b16 (int 8))) (u 16))))
      (decl
        half
        dp
        (+
          (+
            (+
              (+
                (+
                  (+
                    (+
                      (call dot (call sw8_u4_to_q4_lo q0) (ref p (int 0)))
                      (call dot (call sw8_u4_to_q4_lo q1) (ref p (int 1))))
                    (call dot (call sw8_u4_to_q4_lo q2) (ref p (int 2))))
                  (call dot (call sw8_u4_to_q4_lo q3) (ref p (int 3))))
                (call dot (call sw8_u4_to_q4_hi q0) (ref p (int 4))))
              (call dot (call sw8_u4_to_q4_hi q1) (ref p (int 5))))
            (call dot (call sw8_u4_to_q4_hi q2) (ref p (int 6))))
          (call dot (call sw8_u4_to_q4_hi q3) (ref p (int 7)))))
      (return (* (call float dp) d)))
    (kernel kont_msl_vpt_shared_expert_gu_sw8 (((const device float *) x_norm (buffer 0))
  ((const device kont_vpt_full_ffn_layer_t *) layers (buffer 1))
  ((device half *) sh_mid (buffer 2))
  ((constant kont_vpt_full_ffn_params_t &) p (buffer 3))
  (uint2 tgid threadgroup_position_in_grid)
  (uint sg simdgroup_index_in_threadgroup)
  (uint lane thread_index_in_simdgroup))
      (decl uint b (field tgid y))
      (decl uint sub (shr lane (u 3)))
      (decl uint sl (bit-and lane (u 7)))
      (decl uint row (+ (+ (* (field tgid x) (u 16)) (* sg (u 4))) sub))
      (if (or (>= b (field p batch_tokens)) (>= row (field p shared_ffn_dim))) ((return)))
      (decl kont_vpt_full_ffn_layer_t ld (ref layers (field p layer_idx)))
      (decl uint n_blk (shr (field p hidden_dim) (u 5)))
      (decl (const device float *) xb (+ x_norm (* (call ulong b) (call ulong (field p hidden_dim)))))
      (decl float ag (f 0.0))
      (decl float au (f 0.0))
      (for (decl uint bb (u 0)) (< bb n_blk) (+= bb (u 8))
        (decl uint bk (+ bb sl))
        (if (>= bk n_blk) ((break)))
        (+= ag (call sh_sw8_dot_blk32_f32x (field ld sh_gate_w) (field ld shared_dtype) row bk n_blk xb))
        (+= au (call sh_sw8_dot_blk32_f32x (field ld sh_up_w) (field ld shared_dtype) row bk n_blk xb)))
      (set! ag (call sw8_reduce ag))
      (set! au (call sw8_reduce au))
      (if (== sl (u 0))
        ((set!
  (ref sh_mid (+ (* (call ulong b) (call ulong (field p shared_ffn_dim))) (call ulong row)))
  (call half (call apply_moe_act ag au (field p act_kind))))
          )))
    (kernel kont_msl_vpt_shared_expert_dn_sw8 (((const device half *) sh_mid (buffer 0))
  ((const device kont_vpt_full_ffn_layer_t *) layers (buffer 1))
  ((device half *) sh_out (buffer 2))
  ((constant kont_vpt_full_ffn_params_t &) p (buffer 3))
  (uint2 tgid threadgroup_position_in_grid)
  (uint sg simdgroup_index_in_threadgroup)
  (uint lane thread_index_in_simdgroup))
      (decl uint b (field tgid y))
      (decl uint sub (shr lane (u 3)))
      (decl uint sl (bit-and lane (u 7)))
      (decl uint row (+ (+ (* (field tgid x) (u 16)) (* sg (u 4))) sub))
      (if (or (>= b (field p batch_tokens)) (>= row (field p hidden_dim))) ((return)))
      (decl kont_vpt_full_ffn_layer_t ld (ref layers (field p layer_idx)))
      (decl uint n_blk (shr (field p shared_ffn_dim) (u 5)))
      (decl (const device half *) mb (+ sh_mid (* (call ulong b) (call ulong (field p shared_ffn_dim)))))
      (decl float ad (f 0.0))
      (for (decl uint bb (u 0)) (< bb n_blk) (+= bb (u 8))
        (decl uint bk (+ bb sl))
        (if (>= bk n_blk) ((break)))
        (+= ad (call sh_sw8_dot_blk32_h4x (field ld sh_down_w) (field ld shared_dtype) row bk n_blk mb)))
      (set! ad (call sw8_reduce ad))
      (if (== sl (u 0))
        ((set! (ref sh_out (+ (* (call ulong b) (call ulong (field p hidden_dim))) (call ulong row))) (call half ad))
          )))
    (kernel kont_msl_vpt_shared_expert_gu_amx (((const device float *) x_norm (buffer 0))
  ((const device kont_vpt_full_ffn_layer_t *) layers (buffer 1))
  ((device half *) sh_mid (buffer 2))
  ((constant kont_vpt_full_ffn_params_t &) p (buffer 3))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg simdgroup_index_in_threadgroup))
      (decl uint b0 (* (field tgid y) (u 16)))
      (decl uint row_base (* (field tgid x) (u 32)))
      (if (>= b0 (field p batch_tokens)) ((return)))
      (decl kont_vpt_full_ffn_layer_t ld (ref layers (field p layer_idx)))
      (tg-array uint x_raw 576)
      (tg-array uint wg_raw 1152)
      (tg-array uint wu_raw 1152)
      (decl (threadgroup half *) x_sh (cast (threadgroup half *) x_raw))
      (decl (threadgroup half *) wg_sh (cast (threadgroup half *) wg_raw))
      (decl (threadgroup half *) wu_sh (cast (threadgroup half *) wu_raw))
      (decl simdgroup_float8x8 ag0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 ag1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 au0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 au1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint n_k64 (shr (field p hidden_dim) (u 6)))
      (decl uint lrow (shr tid (u 2)))
      (decl uint qtr (bit-and tid (u 3)))
      (decl uint grow (+ row_base lrow))
      (decl uint xr0 (shr tid (u 4)))
      (decl uint xc4 (shl (bit-and tid (u 15)) (u 2)))
      (for (decl uint kp (u 0)) (< kp n_k64) (++ kp)
        (decl uint ko (shl kp (u 6)))
        (set!
          (deref-cast (threadgroup half4 *) (+ (+ x_sh (* xr0 (u 72))) xc4))
          (?:
            (< (+ b0 xr0) (field p batch_tokens))
            (call
              half4
              (deref-cast
                (const device float4 *)
                (+ (+ (+ x_norm (* (call ulong (+ b0 xr0)) (call ulong (field p hidden_dim)))) ko) xc4)))
            (call half4 (half 0.0))))
        (set!
          (deref-cast (threadgroup half4 *) (+ (+ x_sh (* (+ xr0 (u 8)) (u 72))) xc4))
          (?:
            (< (+ (+ b0 xr0) (u 8)) (field p batch_tokens))
            (call
              half4
              (deref-cast
                (const device float4 *)
                (+
                  (+ (+ x_norm (* (call ulong (+ (+ b0 xr0) (u 8))) (call ulong (field p hidden_dim)))) ko)
                  xc4)))
            (call half4 (half 0.0))))
        (call-stmt
          decode_sh_k64_pair_to_half_tg
          (field ld sh_gate_w)
          (field ld shared_dtype)
          grow
          (field p shared_ffn_dim)
          kp
          n_k64
          lrow
          qtr
          wg_sh)
        (call-stmt
          decode_sh_k64_pair_to_half_tg
          (field ld sh_up_w)
          (field ld shared_dtype)
          grow
          (field p shared_ffn_dim)
          kp
          n_k64
          lrow
          qtr
          wu_sh)
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
          (decl simdgroup_half8x8 a0)
          (decl simdgroup_half8x8 a1)
          (decl simdgroup_half8x8 bg)
          (decl simdgroup_half8x8 bu)
          (call-stmt simdgroup_load a0 x_sh (int 72) (call ulong2 kk (int 0)) false)
          (call-stmt simdgroup_load a1 x_sh (int 72) (call ulong2 kk (int 8)) false)
          (call-stmt simdgroup_load bg wg_sh (int 72) (call ulong2 kk (* sg (u 8))) true)
          (call-stmt simdgroup_load bu wu_sh (int 72) (call ulong2 kk (* sg (u 8))) true)
          (call-stmt simdgroup_multiply_accumulate ag0 a0 bg ag0)
          (call-stmt simdgroup_multiply_accumulate ag1 a1 bg ag1)
          (call-stmt simdgroup_multiply_accumulate au0 a0 bu au0)
          (call-stmt simdgroup_multiply_accumulate au1 a1 bu au1))
        (tg-barrier))
      (decl (threadgroup float *) g_out (cast (threadgroup float *) wg_raw))
      (decl (threadgroup float *) u_out (cast (threadgroup float *) wu_raw))
      (call-stmt
        simdgroup_store
        ag0
        (+ g_out (* (+ (* sg (u 2)) (u 0)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        ag1
        (+ g_out (* (+ (* sg (u 2)) (u 1)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        au0
        (+ u_out (* (+ (* sg (u 2)) (u 0)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        au1
        (+ u_out (* (+ (* sg (u 2)) (u 1)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (tg-barrier)
      (decl uint elem (shl tid (u 2)))
      (decl uint sgi (shr elem (u 7)))
      (decl uint hi (bit-and (shr elem (u 6)) (u 1)))
      (decl uint rem (bit-and elem (u 63)))
      (decl uint ti (+ (* hi (u 8)) (shr rem (u 3))))
      (decl uint orow (+ (+ row_base (* sgi (u 8))) (bit-and rem (u 7))))
      (if (and (< (+ b0 ti) (field p batch_tokens)) (< orow (field p shared_ffn_dim)))
        ((decl float4 gv (deref-cast (threadgroup float4 *) (+ g_out elem)))
          (decl float4 uv (deref-cast (threadgroup float4 *) (+ u_out elem)))
          (set!
            (deref-cast
              (device half4 *)
              (+ (+ sh_mid (* (call ulong (+ b0 ti)) (call ulong (field p shared_ffn_dim)))) orow))
            (call
              half4
              (call apply_moe_act (field gv x) (field uv x) (field p act_kind))
              (call apply_moe_act (field gv y) (field uv y) (field p act_kind))
              (call apply_moe_act (field gv z) (field uv z) (field p act_kind))
              (call apply_moe_act (field gv w) (field uv w) (field p act_kind)))))))
    (kernel kont_msl_vpt_shared_expert_dn_amx (((const device half *) sh_mid (buffer 0))
  ((const device kont_vpt_full_ffn_layer_t *) layers (buffer 1))
  ((device half *) sh_out (buffer 2))
  ((constant kont_vpt_full_ffn_params_t &) p (buffer 3))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg simdgroup_index_in_threadgroup))
      (decl uint b0 (* (field tgid y) (u 16)))
      (decl uint row_base (* (field tgid x) (u 32)))
      (if (>= b0 (field p batch_tokens)) ((return)))
      (decl kont_vpt_full_ffn_layer_t ld (ref layers (field p layer_idx)))
      (tg-array uint m_raw 576)
      (tg-array uint wd_raw 1152)
      (decl (threadgroup half *) m_sh (cast (threadgroup half *) m_raw))
      (decl (threadgroup half *) wd_sh (cast (threadgroup half *) wd_raw))
      (decl simdgroup_float8x8 ad0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 ad1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint n_k64 (shr (field p shared_ffn_dim) (u 6)))
      (decl uint lrow (shr tid (u 2)))
      (decl uint qtr (bit-and tid (u 3)))
      (decl uint grow (+ row_base lrow))
      (decl uint mr0 (shr tid (u 4)))
      (decl uint mc4 (shl (bit-and tid (u 15)) (u 2)))
      (for (decl uint kp (u 0)) (< kp n_k64) (++ kp)
        (decl uint ko (shl kp (u 6)))
        (set!
          (deref-cast (threadgroup half4 *) (+ (+ m_sh (* mr0 (u 72))) mc4))
          (?:
            (< (+ b0 mr0) (field p batch_tokens))
            (deref-cast
              (const device half4 *)
              (+ (+ (+ sh_mid (* (call ulong (+ b0 mr0)) (call ulong (field p shared_ffn_dim)))) ko) mc4))
            (call half4 (half 0.0))))
        (set!
          (deref-cast (threadgroup half4 *) (+ (+ m_sh (* (+ mr0 (u 8)) (u 72))) mc4))
          (?:
            (< (+ (+ b0 mr0) (u 8)) (field p batch_tokens))
            (deref-cast
              (const device half4 *)
              (+
                (+
                  (+ sh_mid (* (call ulong (+ (+ b0 mr0) (u 8))) (call ulong (field p shared_ffn_dim))))
                  ko)
                mc4))
            (call half4 (half 0.0))))
        (call-stmt
          decode_sh_k64_pair_to_half_tg
          (field ld sh_down_w)
          (field ld shared_dtype)
          grow
          (field p hidden_dim)
          kp
          n_k64
          lrow
          qtr
          wd_sh)
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 64)) (+= kk (u 8))
          (decl simdgroup_half8x8 a0)
          (decl simdgroup_half8x8 a1)
          (decl simdgroup_half8x8 bd)
          (call-stmt simdgroup_load a0 m_sh (int 72) (call ulong2 kk (int 0)) false)
          (call-stmt simdgroup_load a1 m_sh (int 72) (call ulong2 kk (int 8)) false)
          (call-stmt simdgroup_load bd wd_sh (int 72) (call ulong2 kk (* sg (u 8))) true)
          (call-stmt simdgroup_multiply_accumulate ad0 a0 bd ad0)
          (call-stmt simdgroup_multiply_accumulate ad1 a1 bd ad1))
        (tg-barrier))
      (decl (threadgroup float *) d_out (cast (threadgroup float *) wd_raw))
      (call-stmt
        simdgroup_store
        ad0
        (+ d_out (* (+ (* sg (u 2)) (u 0)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        ad1
        (+ d_out (* (+ (* sg (u 2)) (u 1)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (tg-barrier)
      (decl uint elem (shl tid (u 2)))
      (decl uint sgi (shr elem (u 7)))
      (decl uint hi (bit-and (shr elem (u 6)) (u 1)))
      (decl uint rem (bit-and elem (u 63)))
      (decl uint ti (+ (* hi (u 8)) (shr rem (u 3))))
      (decl uint orow (+ (+ row_base (* sgi (u 8))) (bit-and rem (u 7))))
      (if (and (< (+ b0 ti) (field p batch_tokens)) (< orow (field p hidden_dim)))
        ((set!
  (deref-cast
    (device half4 *)
    (+ (+ sh_out (* (call ulong (+ b0 ti)) (call ulong (field p hidden_dim)))) orow))
  (call half4 (deref-cast (threadgroup float4 *) (+ d_out elem))))
          )))
    (kernel kont_msl_vpt_fused_ffn_reduce_residual (((const device half *) sparse_out_bk (buffer 0))
  ((const device float *) expert_wts (buffer 1))
  ((const device float *) x_residual (buffer 2))
  ((const device half *) sh_out (buffer 3))
  ((const device float *) sh_gate_s (buffer 4))
  ((device float *) y_out (buffer 5))
  ((constant kont_vpt_full_ffn_params_t &) p (buffer 6))
  (uint2 gid thread_position_in_grid))
      (decl uint h4 (field gid x))
      (decl uint b (field gid y))
      (if (or (>= b (field p batch_tokens)) (>= h4 (shr (field p hidden_dim) (u 2)))) ((return)))
      (decl
        ulong
        row_h4
        (+ (* (call ulong b) (call ulong (shr (field p hidden_dim) (u 2)))) (call ulong h4)))
      (decl
        float4
        acc
        (?:
          (!= (bit-and (field p flags) (u 1)) (u 0))
          (ref (cast (const device float4 *) x_residual) row_h4)
          (call float4 (f 0.0))))
      (if (> (field p shared_ffn_dim) (u 0))
        ((decl float sg (ref sh_gate_s b))
          (set!
            acc
            (fma (call float4 (ref (cast (const device half4 *) sh_out) row_h4)) (call float4 sg) acc))))
      (for (decl uint k (u 0)) (< k (field p top_k)) (++ k)
        (decl uint bk (+ (* b (field p top_k)) k))
        (decl float w (ref expert_wts bk))
        (if (!= w (f 0.0))
          ((decl
  float4
  v
  (call
    float4
    (ref
      (cast (const device half4 *) sparse_out_bk)
      (+ (* (call ulong bk) (call ulong (shr (field p hidden_dim) (u 2)))) (call ulong h4)))))
            (set! acc (fma v (call float4 w) acc)))))
      (set! (ref (cast (device float4 *) y_out) row_h4) acc))
    (kernel kont_msl_vpt_router_logits_sw8 (((const device float *) x_in (buffer 0))
  ((const device kont_vpt_full_ffn_layer_t *) layers (buffer 1))
  ((device float *) logits (buffer 2))
  ((constant kont_vpt_router_params_t &) rp (buffer 3))
  ((constant uint &) layer_idx (buffer 4))
  (uint tgid threadgroup_position_in_grid)
  (uint sg simdgroup_index_in_threadgroup)
  (uint lane thread_index_in_simdgroup))
      (decl uint sub (shr lane (u 3)))
      (decl uint sl (bit-and lane (u 7)))
      (decl uint e (+ (+ (* tgid (u 16)) (* sg (u 4))) sub))
      (if (>= e (field rp n_experts)) ((return)))
      (decl (const device float *) w_router (field (ref layers layer_idx) router_w))
      (if (== w_router nullptr) ((return)))
      (decl uint h4 (shr (field rp hidden_dim) (u 2)))
      (decl
        (const device float4 *)
        we
        (cast (const device float4 *) (+ w_router (* (call ulong e) (call ulong (field rp hidden_dim))))))
      (decl (const device float4 *) x0 (cast (const device float4 *) x_in))
      (decl
        (const device float4 *)
        x1
        (?:
          (> (field rp batch_tokens) (u 1))
          (cast (const device float4 *) (+ x_in (call ulong (field rp hidden_dim))))
          x0))
      (decl
        (const device float4 *)
        x2
        (?:
          (> (field rp batch_tokens) (u 2))
          (cast (const device float4 *) (+ x_in (* (ul 2) (call ulong (field rp hidden_dim)))))
          x0))
      (decl
        (const device float4 *)
        x3
        (?:
          (> (field rp batch_tokens) (u 3))
          (cast (const device float4 *) (+ x_in (* (ul 3) (call ulong (field rp hidden_dim)))))
          x0))
      (decl float a0 (f 0.0))
      (decl float a1 (f 0.0))
      (decl float a2 (f 0.0))
      (decl float a3 (f 0.0))
      (for (decl uint j sl) (< j h4) (+= j (u 8))
        (decl float4 wv (ref we j))
        (+= a0 (call dot wv (ref x0 j)))
        (if (> (field rp batch_tokens) (u 1)) ((+= a1 (call dot wv (ref x1 j)))))
        (if (> (field rp batch_tokens) (u 2)) ((+= a2 (call dot wv (ref x2 j)))))
        (if (> (field rp batch_tokens) (u 3)) ((+= a3 (call dot wv (ref x3 j))))))
      (set! a0 (call sw8_reduce a0))
      (if (== sl (u 0)) ((set! (ref logits e) a0)))
      (if (> (field rp batch_tokens) (u 1))
        ((set! a1 (call sw8_reduce a1))
          (if (== sl (u 0)) ((set! (ref logits (+ (field rp n_experts) e)) a1)))))
      (if (> (field rp batch_tokens) (u 2))
        ((set! a2 (call sw8_reduce a2))
          (if (== sl (u 0)) ((set! (ref logits (+ (* (u 2) (field rp n_experts)) e)) a2)))))
      (if (> (field rp batch_tokens) (u 3))
        ((set! a3 (call sw8_reduce a3))
          (if (== sl (u 0)) ((set! (ref logits (+ (* (u 3) (field rp n_experts)) e)) a3))))))
    (kernel kont_msl_vpt_router_logits_amx_f32 (((const device float *) x_in (buffer 0))
  ((const device kont_vpt_full_ffn_layer_t *) layers (buffer 1))
  ((device float *) logits (buffer 2))
  ((constant kont_vpt_router_params_t &) rp (buffer 3))
  ((constant uint &) layer_idx (buffer 4))
  (uint2 tgid threadgroup_position_in_grid)
  (uint tid thread_index_in_threadgroup)
  (uint sg simdgroup_index_in_threadgroup))
      (decl uint b0 (* (field tgid y) (u 16)))
      (decl uint e0 (* (field tgid x) (u 32)))
      (if (or (>= b0 (field rp batch_tokens)) (>= e0 (field rp n_experts))) ((return)))
      (decl (const device float *) w_router (field (ref layers layer_idx) router_w))
      (if (== w_router nullptr) ((return)))
      (tg-array float x_sh 576)
      (tg-array float w_sh 1152)
      (decl simdgroup_float8x8 acc0 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl simdgroup_float8x8 acc1 (call-t make_filled_simdgroup_matrix (float 8 8) (f 0.0)))
      (decl uint n_k32 (shr (field rp hidden_dim) (u 5)))
      (decl uint xr (shr tid (u 3)))
      (decl uint xc4 (shl (bit-and tid (u 7)) (u 2)))
      (decl uint wr0 (shr tid (u 3)))
      (decl uint wc4 (shl (bit-and tid (u 7)) (u 2)))
      (for (decl uint kb (u 0)) (< kb n_k32) (++ kb)
        (decl uint ko (shl kb (u 5)))
        (set!
          (deref-cast (threadgroup float4 *) (+ (+ x_sh (* xr (u 36))) xc4))
          (?:
            (< (+ b0 xr) (field rp batch_tokens))
            (deref-cast
              (const device float4 *)
              (+ (+ (+ x_in (* (call ulong (+ b0 xr)) (call ulong (field rp hidden_dim)))) ko) xc4))
            (call float4 (f 0.0))))
        (set!
          (deref-cast (threadgroup float4 *) (+ (+ w_sh (* wr0 (u 36))) wc4))
          (?:
            (< (+ e0 wr0) (field rp n_experts))
            (deref-cast
              (const device float4 *)
              (+ (+ (+ w_router (* (call ulong (+ e0 wr0)) (call ulong (field rp hidden_dim)))) ko) wc4))
            (call float4 (f 0.0))))
        (set!
          (deref-cast (threadgroup float4 *) (+ (+ w_sh (* (+ wr0 (u 16)) (u 36))) wc4))
          (?:
            (< (+ (+ e0 wr0) (u 16)) (field rp n_experts))
            (deref-cast
              (const device float4 *)
              (+
                (+
                  (+ w_router (* (call ulong (+ (+ e0 wr0) (u 16))) (call ulong (field rp hidden_dim))))
                  ko)
                wc4))
            (call float4 (f 0.0))))
        (tg-barrier)
        (pragma-unroll)
        (for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
          (decl simdgroup_float8x8 a0)
          (decl simdgroup_float8x8 a1)
          (decl simdgroup_float8x8 bw)
          (call-stmt simdgroup_load a0 x_sh (int 36) (call ulong2 kk (int 0)) false)
          (call-stmt simdgroup_load a1 x_sh (int 36) (call ulong2 kk (int 8)) false)
          (call-stmt simdgroup_load bw w_sh (int 36) (call ulong2 kk (* sg (u 8))) true)
          (call-stmt simdgroup_multiply_accumulate acc0 a0 bw acc0)
          (call-stmt simdgroup_multiply_accumulate acc1 a1 bw acc1))
        (tg-barrier))
      (call-stmt
        simdgroup_store
        acc0
        (+ w_sh (* (+ (* sg (u 2)) (u 0)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (call-stmt
        simdgroup_store
        acc1
        (+ w_sh (* (+ (* sg (u 2)) (u 1)) (u 64)))
        (int 8)
        (call ulong2 (int 0) (int 0))
        false)
      (tg-barrier)
      (decl uint elem (shl tid (u 2)))
      (decl uint sgi (shr elem (u 7)))
      (decl uint hi (bit-and (shr elem (u 6)) (u 1)))
      (decl uint rem (bit-and elem (u 63)))
      (decl uint ti (+ (* hi (u 8)) (shr rem (u 3))))
      (decl uint oe (+ (+ e0 (* sgi (u 8))) (bit-and rem (u 7))))
      (if (and (< (+ b0 ti) (field rp batch_tokens)) (< oe (field rp n_experts)))
        ((set!
  (deref-cast
    (device float4 *)
    (+ (+ logits (* (call ulong (+ b0 ti)) (call ulong (field rp n_experts)))) oe))
  (deref-cast (threadgroup float4 *) (+ w_sh elem)))
          )))))
