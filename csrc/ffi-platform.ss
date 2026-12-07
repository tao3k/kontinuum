;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Platform Hardware Taxonomy, Portable CPU SIMD Introspection, and
;;; Isolated Live-Evolution Metal PSO Qualification FFI bindings (ADR-0009).
;;; Re-exported transparently by `:tao3k/kontinuum/csrc/ffi`.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-platform#"
  (headers "kont_abi.h" "kont_substrate_framework.h" "kont_simd_i8mm.h" "kont_simd_i8mm_q4k_glu.h" "kont_simd_i8mm_q6k.h" "kont_simd_i8mm_lmhead.h" "kont_simd_gdn_chunked_wy.h" "kont_simd_emmu_exec.h" "kont_simd_emmu_batched.h")
  (decls
    "extern size_t kont_substrate_q8_prepack_bytes(uint32_t B, uint32_t K);
     extern int32_t kont_substrate_q8_prepack_acts(const float *x, uint32_t B, uint32_t K, int32_t even_odd_for_q4, uint8_t *buf, size_t buf_bytes);
     extern int32_t kont_substrate_moe_bucket_q4_i8mm(const float *x_all, uint32_t B_total, const int32_t *tok_indices, uint32_t tok_lo, uint32_t tok_hi, const uint8_t *w_expert_q4, size_t qs_off, uint32_t M, uint32_t K, uint32_t mode, float *out_bucket);
     static int32_t kont_substrate_fw_caps_u64_shim(___SCMOBJ out_u64) {
       if (out_u64 == ___FAL) return 0;
       if ((uint32_t)___INT(___U64VECTORLENGTH(out_u64)) < 6u) return 0;
       uint64_t *dst = ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR));
       return kont_substrate_framework_pack_caps_u64(dst);
     }
     static int32_t kont_mtl_cap_buf_xfer_shim(int32_t bid, uint64_t off, ___SCMOBJ vec, uint64_t len, int32_t is_write) {
       if (vec == ___FAL) return -1;
       return kont_mtl_cap_buf_xfer(bid, off, ___CAST(uint8_t*, ___BODY(vec)), len, is_write);
     }
     static uint64_t kont_mtl_cap_cb_dispatch_batch_shim(___SCMOBJ ops_u32, uint32_t n_ops, uint32_t iters) {
       if (ops_u32 == ___FAL) return 0ULL;
       if ((uint32_t)___INT(___U32VECTORLENGTH(ops_u32)) < n_ops * 32u) return 0ULL;
       return kont_mtl_cap_cb_dispatch_batch(___CAST(const uint32_t*, ___BODY_AS(ops_u32, ___tU32VECTOR)), n_ops, iters);
     }
     static int32_t kont_substrate_q8_prepack_shim(___SCMOBJ x_f32, uint32_t B, uint32_t K, int32_t eo, ___SCMOBJ buf_u8) {
       if (x_f32 == ___FAL || buf_u8 == ___FAL) return 0;
       if ((size_t)___F32VECTORSIZE(x_f32) < (size_t)B * (size_t)K) return 0;
       return kont_substrate_q8_prepack_acts(
         ___CAST(const float*, ___BODY_AS(x_f32, ___tF32VECTOR)), B, K, eo,
         ___CAST(uint8_t*, ___BODY_AS(buf_u8, ___tU8VECTOR)), (size_t)___U8VECTORSIZE(buf_u8));
     }
     static int32_t kont_substrate_gemm_q4_prepacked_shim(___SCMOBJ buf_u8, uint32_t B, ___SCMOBJ w_u8, uint64_t qs_off, uint32_t M, uint32_t K, uint32_t rlo, uint32_t rhi, uint32_t mode, ___SCMOBJ out_f32) {
       if (buf_u8 == ___FAL || w_u8 == ___FAL || out_f32 == ___FAL) return 0;
       size_t need = kont_substrate_q8_prepack_bytes(B, K);
       if (need == 0u || (size_t)___U8VECTORSIZE(buf_u8) < need) return 0;
       if ((size_t)___F32VECTORSIZE(out_f32) < (size_t)B * (size_t)M) return 0;
       size_t nb = (size_t)(K >> 5u);
       size_t w_need = (size_t)qs_off + (size_t)M * nb * sizeof(uint16_t);
       if ((size_t)___U8VECTORSIZE(w_u8) < w_need) return 0;
       const uint8_t *bp = ___CAST(const uint8_t*, ___BODY_AS(buf_u8, ___tU8VECTOR));
       const kont_q8_act_block_t *acts = (const kont_q8_act_block_t *)bp;
       const kont_q8_act_pair_t *pairs = (B >= 2u) ? (const kont_q8_act_pair_t *)(acts + (size_t)B * nb) : NULL;
       return kont_substrate_gemm_q4_i8mm_prepacked_range(
         acts, pairs, B, ___CAST(const uint8_t*, ___BODY_AS(w_u8, ___tU8VECTOR)), (size_t)qs_off,
         M, K, rlo, rhi, mode, ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)));
     }
     static int32_t kont_substrate_gemm_q8_prepacked_shim(___SCMOBJ buf_u8, uint32_t B, ___SCMOBJ w_u8, uint32_t M, uint32_t K, uint32_t rlo, uint32_t rhi, uint32_t mode, ___SCMOBJ out_f32) {
       if (buf_u8 == ___FAL || w_u8 == ___FAL || out_f32 == ___FAL) return 0;
       size_t need = kont_substrate_q8_prepack_bytes(B, K);
       if (need == 0u || (size_t)___U8VECTORSIZE(buf_u8) < need) return 0;
       if ((size_t)___F32VECTORSIZE(out_f32) < (size_t)B * (size_t)M) return 0;
       size_t nb = (size_t)(K >> 5u);
       if ((size_t)___U8VECTORSIZE(w_u8) < (size_t)M * nb * 34u) return 0;
       const uint8_t *bp = ___CAST(const uint8_t*, ___BODY_AS(buf_u8, ___tU8VECTOR));
       const kont_q8_act_block_t *acts = (const kont_q8_act_block_t *)bp;
       const kont_q8_act_pair_t *pairs = (B >= 2u) ? (const kont_q8_act_pair_t *)(acts + (size_t)B * nb) : NULL;
       return kont_substrate_gemm_q8_i8mm_prepacked_range(
         acts, pairs, B, ___CAST(const uint8_t*, ___BODY_AS(w_u8, ___tU8VECTOR)),
         M, K, rlo, rhi, mode, ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)));
     }
     static int32_t kont_substrate_moe_bucket_q4_shim(___SCMOBJ x_f32, uint32_t B_tot, ___SCMOBJ tok_s32, uint32_t tlo, uint32_t thi, ___SCMOBJ w_u8, uint64_t w_byte_off, uint64_t qs_off, uint32_t M, uint32_t K, uint32_t mode, ___SCMOBJ out_f32, uint32_t out_elem_off) {
       if (x_f32 == ___FAL || tok_s32 == ___FAL || w_u8 == ___FAL || out_f32 == ___FAL) return 0;
       if (tlo > thi || (size_t)thi > (size_t)___S32VECTORSIZE(tok_s32)) return 0;
       uint32_t cnt = thi - tlo;
       if ((size_t)___F32VECTORSIZE(x_f32) < (size_t)B_tot * (size_t)K) return 0;
       if ((size_t)out_elem_off + (size_t)cnt * (size_t)M > (size_t)___F32VECTORSIZE(out_f32)) return 0;
       size_t nb = (size_t)(K >> 5u);
       size_t w_need = (size_t)w_byte_off + (size_t)qs_off + (size_t)M * nb * sizeof(uint16_t);
       if ((size_t)___U8VECTORSIZE(w_u8) < w_need) return 0;
       return kont_substrate_moe_bucket_q4_i8mm(
         ___CAST(const float*, ___BODY_AS(x_f32, ___tF32VECTOR)), B_tot,
         ___CAST(const int32_t*, ___BODY_AS(tok_s32, ___tS32VECTOR)), tlo, thi,
         ___CAST(const uint8_t*, ___BODY_AS(w_u8, ___tU8VECTOR)) + (size_t)w_byte_off,
         (size_t)qs_off, M, K, mode,
         ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)) + (size_t)out_elem_off);
     }
     static int32_t kont_substrate_q8k_prepack_shim(___SCMOBJ x_f32, uint32_t B, uint32_t K, ___SCMOBJ buf_u8) {
       if (x_f32 == ___FAL || buf_u8 == ___FAL) return 0;
       if ((size_t)___F32VECTORSIZE(x_f32) < (size_t)B * (size_t)K) return 0;
       return kont_substrate_q8k_prepack_acts(
         ___CAST(const float*, ___BODY_AS(x_f32, ___tF32VECTOR)), B, K,
         ___CAST(uint8_t*, ___BODY_AS(buf_u8, ___tU8VECTOR)), (size_t)___U8VECTORSIZE(buf_u8));
     }
     static int32_t kont_substrate_gemm_q4k_prepacked_shim(___SCMOBJ buf_u8, uint32_t B, ___SCMOBJ w_u8, uint32_t M, uint32_t K, uint32_t rlo, uint32_t rhi, uint32_t mode, ___SCMOBJ out_f32) {
       if (buf_u8 == ___FAL || w_u8 == ___FAL || out_f32 == ___FAL) return 0;
       size_t need = kont_substrate_q8k_prepack_bytes(B, K);
       if (need == 0u || (size_t)___U8VECTORSIZE(buf_u8) < need) return 0;
       if ((size_t)___F32VECTORSIZE(out_f32) < (size_t)B * (size_t)M) return 0;
       size_t nsb = (size_t)(K >> 8u);
       if ((size_t)___U8VECTORSIZE(w_u8) < (size_t)M * nsb * 144u) return 0;
       const uint8_t *bp = ___CAST(const uint8_t*, ___BODY_AS(buf_u8, ___tU8VECTOR));
       const kont_q8k_act_block_t *acts = (const kont_q8k_act_block_t *)bp;
       const kont_q8k_act_pair_t *pairs = (B >= 2u) ? (const kont_q8k_act_pair_t *)(acts + (size_t)B * (size_t)(K >> 5u)) : NULL;
       return kont_substrate_gemm_q4k_i8mm_prepacked_range(
         acts, pairs, B, ___CAST(const uint8_t*, ___BODY_AS(w_u8, ___tU8VECTOR)),
         M, K, rlo, rhi, mode, ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)));
     }
     static int32_t kont_substrate_fused_glu_q4k_prepacked_shim(___SCMOBJ buf_u8, uint32_t B, ___SCMOBJ wg_u8, ___SCMOBJ wu_u8, uint32_t M, uint32_t K, uint32_t rlo, uint32_t rhi, uint32_t act_kind, uint32_t mode, ___SCMOBJ out_f32) {
       if (buf_u8 == ___FAL || wg_u8 == ___FAL || wu_u8 == ___FAL || out_f32 == ___FAL) return 0;
       size_t need = kont_substrate_q8k_prepack_bytes(B, K);
       if (need == 0u || (size_t)___U8VECTORSIZE(buf_u8) < need) return 0;
       if ((size_t)___F32VECTORSIZE(out_f32) < (size_t)B * (size_t)M) return 0;
       size_t nsb = (size_t)(K >> 8u);
       size_t w_need = (size_t)M * nsb * 144u;
       if ((size_t)___U8VECTORSIZE(wg_u8) < w_need || (size_t)___U8VECTORSIZE(wu_u8) < w_need) return 0;
       const uint8_t *bp = ___CAST(const uint8_t*, ___BODY_AS(buf_u8, ___tU8VECTOR));
       const kont_q8k_act_block_t *acts = (const kont_q8k_act_block_t *)bp;
       const kont_q8k_act_pair_t *pairs = (B >= 2u) ? (const kont_q8k_act_pair_t *)(acts + (size_t)B * (size_t)(K >> 5u)) : NULL;
       return kont_substrate_fused_glu_q4k_i8mm_prepacked_range(
         acts, pairs, B,
         ___CAST(const uint8_t*, ___BODY_AS(wg_u8, ___tU8VECTOR)),
         ___CAST(const uint8_t*, ___BODY_AS(wu_u8, ___tU8VECTOR)),
         M, K, rlo, rhi, act_kind, mode, ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)));
     }
     static int32_t kont_substrate_gemm_q6k_prepacked_shim(___SCMOBJ buf_u8, uint32_t B, ___SCMOBJ w_u8, uint32_t M, uint32_t K, uint32_t rlo, uint32_t rhi, uint32_t mode, ___SCMOBJ res_f32, ___SCMOBJ out_f32) {
       if (buf_u8 == ___FAL || w_u8 == ___FAL || out_f32 == ___FAL) return 0;
       size_t need = kont_substrate_q8_prepack_bytes(B, K);
       if (need == 0u || (size_t)___U8VECTORSIZE(buf_u8) < need) return 0;
       if ((size_t)___F32VECTORSIZE(out_f32) < (size_t)B * (size_t)M) return 0;
       const float *res_p = NULL;
       if (res_f32 != ___FAL) {
         if ((size_t)___F32VECTORSIZE(res_f32) < (size_t)B * (size_t)M) return 0;
         res_p = ___CAST(const float*, ___BODY_AS(res_f32, ___tF32VECTOR));
       }
       size_t nsb = (size_t)(K >> 8u);
       if ((size_t)___U8VECTORSIZE(w_u8) < (size_t)M * nsb * 210u) return 0;
       const uint8_t *bp = ___CAST(const uint8_t*, ___BODY_AS(buf_u8, ___tU8VECTOR));
       const kont_q8_act_block_t *acts = (const kont_q8_act_block_t *)bp;
       const kont_q8_act_pair_t *pairs = (B >= 2u) ? (const kont_q8_act_pair_t *)(acts + (size_t)B * (size_t)(K >> 5u)) : NULL;
       return kont_substrate_gemm_q6k_i8mm_prepacked_range(
         acts, pairs, B, ___CAST(const uint8_t*, ___BODY_AS(w_u8, ___tU8VECTOR)),
         M, K, rlo, rhi, mode, res_p, ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)));
     }
     extern int32_t kont_substrate_rmsnorm_to_q8_prepack_range(const float *x, const float *w_norm, uint32_t B, uint32_t K, float eps, uint32_t b_lo, uint32_t b_hi, uint8_t *buf, size_t buf_bytes);
     extern int32_t kont_substrate_lmhead_q6k_stream_topk_range(const kont_q8_act_block_t *acts, const kont_q8_act_pair_t *pairs, uint32_t B, const uint8_t *w_q6k, uint32_t V, uint32_t K, uint32_t v_lo, uint32_t v_hi, uint32_t k_top, float softcap, uint32_t mode, uint32_t *out_ids, float *out_scores);
     extern int32_t kont_substrate_lmhead_q6k_sparse_rows_range(const kont_q8_act_block_t *acts, const kont_q8_act_pair_t *pairs, uint32_t B, const uint8_t *w_q6k, uint32_t V, uint32_t K, const uint32_t *cand_ids, uint32_t cand_count, uint32_t c_lo, uint32_t c_hi, float softcap, uint32_t mode, float *out);
     static int32_t kont_substrate_rmsnorm_to_q8_prepack_shim(___SCMOBJ x_f32, ___SCMOBJ w_f32, uint32_t B, uint32_t K, float eps, uint32_t blo, uint32_t bhi, ___SCMOBJ buf_u8) {
       if (x_f32 == ___FAL || w_f32 == ___FAL || buf_u8 == ___FAL) return 0;
       if ((size_t)___F32VECTORSIZE(x_f32) < (size_t)B * (size_t)K) return 0;
       if ((size_t)___F32VECTORSIZE(w_f32) < (size_t)K) return 0;
       return kont_substrate_rmsnorm_to_q8_prepack_range(
         ___CAST(const float*, ___BODY_AS(x_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(w_f32, ___tF32VECTOR)),
         B, K, eps, blo, bhi,
         ___CAST(uint8_t*, ___BODY_AS(buf_u8, ___tU8VECTOR)), (size_t)___U8VECTORSIZE(buf_u8));
     }
     static int32_t kont_substrate_lmhead_q6k_stream_topk_shim(___SCMOBJ buf_u8, uint32_t B, ___SCMOBJ w_u8, uint32_t V, uint32_t K, uint32_t vlo, uint32_t vhi, uint32_t k_top, float softcap, uint32_t mode, ___SCMOBJ ids_u32, ___SCMOBJ sc_f32) {
       if (buf_u8 == ___FAL || w_u8 == ___FAL || ids_u32 == ___FAL || sc_f32 == ___FAL) return 0;
       size_t need = kont_substrate_q8_prepack_bytes(B, K);
       if (need == 0u || (size_t)___U8VECTORSIZE(buf_u8) < need) return 0;
       if ((size_t)___U32VECTORSIZE(ids_u32) < (size_t)B * (size_t)k_top) return 0;
       if ((size_t)___F32VECTORSIZE(sc_f32)  < (size_t)B * (size_t)k_top) return 0;
       size_t nsb = (size_t)(K >> 8u);
       if ((size_t)___U8VECTORSIZE(w_u8) < (size_t)V * nsb * 210u) return 0;
       const uint8_t *bp = ___CAST(const uint8_t*, ___BODY_AS(buf_u8, ___tU8VECTOR));
       const kont_q8_act_block_t *acts = (const kont_q8_act_block_t *)bp;
       const kont_q8_act_pair_t *pairs = (B >= 2u) ? (const kont_q8_act_pair_t *)(acts + (size_t)B * (size_t)(K >> 5u)) : NULL;
       return kont_substrate_lmhead_q6k_stream_topk_range(
         acts, pairs, B, ___CAST(const uint8_t*, ___BODY_AS(w_u8, ___tU8VECTOR)),
         V, K, vlo, vhi, k_top, softcap, mode,
         ___CAST(uint32_t*, ___BODY_AS(ids_u32, ___tU32VECTOR)),
         ___CAST(float*, ___BODY_AS(sc_f32, ___tF32VECTOR)));
     }
     static int32_t kont_substrate_lmhead_q6k_sparse_rows_shim(___SCMOBJ buf_u8, uint32_t B, ___SCMOBJ w_u8, uint32_t V, uint32_t K, ___SCMOBJ cands_u32, uint32_t c_cnt, uint32_t clo, uint32_t chi, float softcap, uint32_t mode, ___SCMOBJ out_f32) {
       if (buf_u8 == ___FAL || w_u8 == ___FAL || cands_u32 == ___FAL || out_f32 == ___FAL) return 0;
       size_t need = kont_substrate_q8_prepack_bytes(B, K);
       if (need == 0u || (size_t)___U8VECTORSIZE(buf_u8) < need) return 0;
       if ((size_t)___U32VECTORSIZE(cands_u32) < (size_t)c_cnt) return 0;
       if ((size_t)___F32VECTORSIZE(out_f32) < (size_t)B * (size_t)c_cnt) return 0;
       size_t nsb = (size_t)(K >> 8u);
       if ((size_t)___U8VECTORSIZE(w_u8) < (size_t)V * nsb * 210u) return 0;
       const uint8_t *bp = ___CAST(const uint8_t*, ___BODY_AS(buf_u8, ___tU8VECTOR));
       const kont_q8_act_block_t *acts = (const kont_q8_act_block_t *)bp;
       const kont_q8_act_pair_t *pairs = (B >= 2u) ? (const kont_q8_act_pair_t *)(acts + (size_t)B * (size_t)(K >> 5u)) : NULL;
       return kont_substrate_lmhead_q6k_sparse_rows_range(
         acts, pairs, B, ___CAST(const uint8_t*, ___BODY_AS(w_u8, ___tU8VECTOR)),
         V, K, ___CAST(const uint32_t*, ___BODY_AS(cands_u32, ___tU32VECTOR)),
         c_cnt, clo, chi, softcap, mode,
         ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)));
     }
     extern int32_t kont_substrate_gdn_wy_eval_heads_range(const float *S_all, const float *Q_all, const float *K_all, const float *V_all, const float *alpha_all, const float *beta_all, uint32_t n_heads, uint32_t h_lo, uint32_t h_hi, uint32_t T, uint32_t d_k, uint32_t d_v, float *out_delta_all, float *out_o_all);
     extern int32_t kont_substrate_gdn_wy_commit_heads_range(float *S_all, const float *K_all, const float *delta_all, const float *alpha_all, uint32_t n_heads, uint32_t h_lo, uint32_t h_hi, uint32_t T, uint32_t commit_len, uint32_t d_k, uint32_t d_v);
     extern int32_t kont_substrate_gdn_wy_fused_heads_range(float *S_all, const float *Q_all, const float *K_all, const float *V_all, const float *alpha_all, const float *beta_all, uint32_t n_heads, uint32_t h_lo, uint32_t h_hi, uint32_t T, uint32_t commit_len, uint32_t d_k, uint32_t d_v, float *out_delta_all, float *out_o_all);
     static int32_t kont_substrate_gdn_wy_eval_shim(___SCMOBJ s_f32, ___SCMOBJ q_f32, ___SCMOBJ k_f32, ___SCMOBJ v_f32, ___SCMOBJ a_f32, ___SCMOBJ b_f32, uint32_t nh, uint32_t hlo, uint32_t hhi, uint32_t T, uint32_t dk, uint32_t dv, ___SCMOBJ d_f32, ___SCMOBJ o_f32) {
       if (s_f32 == ___FAL || q_f32 == ___FAL || k_f32 == ___FAL || v_f32 == ___FAL || a_f32 == ___FAL || b_f32 == ___FAL || d_f32 == ___FAL || o_f32 == ___FAL) return 0;
       if ((size_t)___F32VECTORSIZE(s_f32) < (size_t)nh * dk * dv) return 0;
       if ((size_t)___F32VECTORSIZE(q_f32) < (size_t)nh * T * dk || (size_t)___F32VECTORSIZE(k_f32) < (size_t)nh * T * dk) return 0;
       if ((size_t)___F32VECTORSIZE(v_f32) < (size_t)nh * T * dv || (size_t)___F32VECTORSIZE(d_f32) < (size_t)nh * T * dv || (size_t)___F32VECTORSIZE(o_f32) < (size_t)nh * T * dv) return 0;
       if ((size_t)___F32VECTORSIZE(a_f32) < (size_t)nh * T || (size_t)___F32VECTORSIZE(b_f32) < (size_t)nh * T) return 0;
       return kont_substrate_gdn_wy_eval_heads_range(
         ___CAST(const float*, ___BODY_AS(s_f32, ___tF32VECTOR)), ___CAST(const float*, ___BODY_AS(q_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(k_f32, ___tF32VECTOR)), ___CAST(const float*, ___BODY_AS(v_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(a_f32, ___tF32VECTOR)), ___CAST(const float*, ___BODY_AS(b_f32, ___tF32VECTOR)),
         nh, hlo, hhi, T, dk, dv,
         ___CAST(float*, ___BODY_AS(d_f32, ___tF32VECTOR)), ___CAST(float*, ___BODY_AS(o_f32, ___tF32VECTOR)));
     }
     static int32_t kont_substrate_gdn_wy_commit_shim(___SCMOBJ s_f32, ___SCMOBJ k_f32, ___SCMOBJ d_f32, ___SCMOBJ a_f32, uint32_t nh, uint32_t hlo, uint32_t hhi, uint32_t T, uint32_t clen, uint32_t dk, uint32_t dv) {
       if (s_f32 == ___FAL || k_f32 == ___FAL || d_f32 == ___FAL || a_f32 == ___FAL) return 0;
       if ((size_t)___F32VECTORSIZE(s_f32) < (size_t)nh * dk * dv) return 0;
       if ((size_t)___F32VECTORSIZE(k_f32) < (size_t)nh * T * dk || (size_t)___F32VECTORSIZE(d_f32) < (size_t)nh * T * dv) return 0;
       if ((size_t)___F32VECTORSIZE(a_f32) < (size_t)nh * T) return 0;
       return kont_substrate_gdn_wy_commit_heads_range(
         ___CAST(float*, ___BODY_AS(s_f32, ___tF32VECTOR)), ___CAST(const float*, ___BODY_AS(k_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(d_f32, ___tF32VECTOR)), ___CAST(const float*, ___BODY_AS(a_f32, ___tF32VECTOR)),
         nh, hlo, hhi, T, clen, dk, dv);
     }
     static int32_t kont_substrate_gdn_wy_fused_shim(___SCMOBJ s_f32, ___SCMOBJ q_f32, ___SCMOBJ k_f32, ___SCMOBJ v_f32, ___SCMOBJ a_f32, ___SCMOBJ b_f32, uint32_t nh, uint32_t hlo, uint32_t hhi, uint32_t T, uint32_t clen, uint32_t dk, uint32_t dv, ___SCMOBJ d_f32, ___SCMOBJ o_f32) {
       if (!kont_substrate_gdn_wy_eval_shim(s_f32, q_f32, k_f32, v_f32, a_f32, b_f32, nh, hlo, hhi, T, dk, dv, d_f32, o_f32)) return 0;
       return kont_substrate_gdn_wy_commit_shim(s_f32, k_f32, d_f32, a_f32, nh, hlo, hhi, T, clen, dk, dv);
     }
     extern int32_t kont_substrate_emmu_super32_attn_range(const float *q_all, const float *k_slab, const float *v_slab, uint32_t n_q_heads, uint32_t n_kv_heads, uint32_t kvh_lo, uint32_t kvh_hi, uint32_t n_blocks, uint32_t blk_tokens, uint32_t head_dim, const uint32_t *kept_blocks, uint32_t n_kept, float inv_sqrt_d, float *out_all);
     extern int32_t kont_substrate_emmu_strat_gdn_wy_range(const uint8_t *tiers, uint8_t *packed_slab, const uint32_t *packed_offs, const uint32_t *packed_caps, const float *parent_s_all, const float *Q_all, const float *K_all, const float *V_all, const float *alpha_all, const float *beta_all, uint32_t n_heads, uint32_t h_lo, uint32_t h_hi, uint32_t T, uint32_t commit_len, uint32_t d_k, uint32_t d_v, float *out_delta_all, float *out_o_all);
     static int32_t kont_substrate_emmu_super32_attn_shim(___SCMOBJ q_f32, ___SCMOBJ ks_f32, ___SCMOBJ vs_f32, uint32_t nq, uint32_t nkv, uint32_t lo, uint32_t hi, uint32_t nb, uint32_t bt, uint32_t hd, ___SCMOBJ kept_u32, uint32_t nk, float isd, ___SCMOBJ out_f32) {
       if (q_f32 == ___FAL || ks_f32 == ___FAL || vs_f32 == ___FAL || kept_u32 == ___FAL || out_f32 == ___FAL) return 0;
       if ((size_t)___F32VECTORSIZE(q_f32) < (size_t)nq * hd || (size_t)___F32VECTORSIZE(out_f32) < (size_t)nq * hd) return 0;
       size_t kv_need = (size_t)nkv * nb * bt * hd;
       if ((size_t)___F32VECTORSIZE(ks_f32) < kv_need || (size_t)___F32VECTORSIZE(vs_f32) < kv_need) return 0;
       if ((size_t)___U32VECTORSIZE(kept_u32) < (size_t)nk) return 0;
       return kont_substrate_emmu_super32_attn_range(
         ___CAST(const float*, ___BODY_AS(q_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(ks_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(vs_f32, ___tF32VECTOR)),
         nq, nkv, lo, hi, nb, bt, hd,
         ___CAST(const uint32_t*, ___BODY_AS(kept_u32, ___tU32VECTOR)), nk, isd,
         ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)));
     }
     static int32_t kont_substrate_emmu_strat_gdn_wy_shim(___SCMOBJ tiers_u8, ___SCMOBJ pack_u8, ___SCMOBJ offs_u32, ___SCMOBJ caps_u32, ___SCMOBJ par_f32, ___SCMOBJ q_f32, ___SCMOBJ k_f32, ___SCMOBJ v_f32, ___SCMOBJ a_f32, ___SCMOBJ b_f32, uint32_t nh, uint32_t lo, uint32_t hi, uint32_t T, uint32_t clen, uint32_t dk, uint32_t dv, ___SCMOBJ d_f32, ___SCMOBJ o_f32) {
       if (tiers_u8 == ___FAL || pack_u8 == ___FAL || offs_u32 == ___FAL || caps_u32 == ___FAL || par_f32 == ___FAL || q_f32 == ___FAL || k_f32 == ___FAL || v_f32 == ___FAL || a_f32 == ___FAL || b_f32 == ___FAL || d_f32 == ___FAL || o_f32 == ___FAL) return 0;
       if ((size_t)___U8VECTORSIZE(tiers_u8) < (size_t)nh || (size_t)___U32VECTORSIZE(offs_u32) < (size_t)nh || (size_t)___U32VECTORSIZE(caps_u32) < (size_t)nh) return 0;
       if ((size_t)___F32VECTORSIZE(par_f32) < (size_t)nh * dk * dv) return 0;
       if ((size_t)___F32VECTORSIZE(q_f32) < (size_t)nh * T * dk || (size_t)___F32VECTORSIZE(k_f32) < (size_t)nh * T * dk) return 0;
       if ((size_t)___F32VECTORSIZE(v_f32) < (size_t)nh * T * dv || (size_t)___F32VECTORSIZE(d_f32) < (size_t)nh * T * dv || (size_t)___F32VECTORSIZE(o_f32) < (size_t)nh * T * dv) return 0;
       if ((size_t)___F32VECTORSIZE(a_f32) < (size_t)nh * T || (size_t)___F32VECTORSIZE(b_f32) < (size_t)nh * T) return 0;
       return kont_substrate_emmu_strat_gdn_wy_range(
         ___CAST(const uint8_t*, ___BODY_AS(tiers_u8, ___tU8VECTOR)),
         ___CAST(uint8_t*, ___BODY_AS(pack_u8, ___tU8VECTOR)),
         ___CAST(const uint32_t*, ___BODY_AS(offs_u32, ___tU32VECTOR)),
         ___CAST(const uint32_t*, ___BODY_AS(caps_u32, ___tU32VECTOR)),
         ___CAST(const float*, ___BODY_AS(par_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(q_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(k_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(v_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(a_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(b_f32, ___tF32VECTOR)),
         nh, lo, hi, T, clen, dk, dv,
         ___CAST(float*, ___BODY_AS(d_f32, ___tF32VECTOR)),
         ___CAST(float*, ___BODY_AS(o_f32, ___tF32VECTOR)));
     }
     extern int32_t kont_substrate_emmu_super32_batched_attn_range(const float *q_batch, const float *k_slab, const float *v_slab, uint32_t B, uint32_t n_q_heads, uint32_t n_kv_heads, uint32_t kvh_lo, uint32_t kvh_hi, uint32_t n_blocks, uint32_t blk_tokens, uint32_t head_dim, uint32_t wave_domain, const uint32_t *req_domains, const uint32_t *kept_blocks, uint32_t n_kept, const uint8_t *vis_mask, float inv_sqrt_d, float *out_batch);
     static int32_t kont_substrate_emmu_super32_batched_attn_shim(___SCMOBJ q_f32, ___SCMOBJ ks_f32, ___SCMOBJ vs_f32, uint32_t B, uint32_t nq, uint32_t nkv, uint32_t lo, uint32_t hi, uint32_t nb, uint32_t bt, uint32_t hd, uint32_t wdom, ___SCMOBJ rdom_u32, ___SCMOBJ kept_u32, uint32_t nk, ___SCMOBJ vis_u8, float isd, ___SCMOBJ out_f32) {
       if (q_f32 == ___FAL || ks_f32 == ___FAL || vs_f32 == ___FAL || kept_u32 == ___FAL || out_f32 == ___FAL) return 0;
       size_t q_need = (size_t)B * (size_t)nq * (size_t)hd;
       if ((size_t)___F32VECTORSIZE(q_f32) < q_need || (size_t)___F32VECTORSIZE(out_f32) < q_need) return 0;
       size_t kv_need = (size_t)nkv * nb * bt * hd;
       if ((size_t)___F32VECTORSIZE(ks_f32) < kv_need || (size_t)___F32VECTORSIZE(vs_f32) < kv_need) return 0;
       if ((size_t)___U32VECTORSIZE(kept_u32) < (size_t)nk) return 0;
       const uint32_t *rdom_p = NULL;
       if (rdom_u32 != ___FAL) {
         if ((size_t)___U32VECTORSIZE(rdom_u32) < (size_t)B) return 0;
         rdom_p = ___CAST(const uint32_t*, ___BODY_AS(rdom_u32, ___tU32VECTOR));
       }
       const uint8_t *vis_p = NULL;
       if (vis_u8 != ___FAL) {
         if ((size_t)___U8VECTORSIZE(vis_u8) < (size_t)B * (size_t)nk) return 0;
         vis_p = ___CAST(const uint8_t*, ___BODY_AS(vis_u8, ___tU8VECTOR));
       }
       return kont_substrate_emmu_super32_batched_attn_range(
         ___CAST(const float*, ___BODY_AS(q_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(ks_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(vs_f32, ___tF32VECTOR)),
         B, nq, nkv, lo, hi, nb, bt, hd, wdom, rdom_p,
         ___CAST(const uint32_t*, ___BODY_AS(kept_u32, ___tU32VECTOR)), nk,
         vis_p, isd, ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)));
     }
     extern int32_t kont_substrate_emmu_s32_fused_prune_batched_attn_range(const float *q_batch, const uint16_t *k_min_fp16, const uint16_t *k_max_fp16, const uint32_t *block_domain, const uint32_t *block_seq_ver, const float *k_slab, const float *v_slab, uint32_t B, uint32_t n_q_heads, uint32_t n_kv_heads, uint32_t qh_lo, uint32_t qh_hi, uint32_t n_blocks, uint32_t blk_tokens, uint32_t head_dim, uint32_t wave_domain, const uint32_t *req_domains, uint32_t n_sink, uint32_t n_local, float threshold, float inv_sqrt_d, float *out_batch, uint32_t *out_kept_per_qh);
     static int32_t kont_substrate_emmu_s32_fused_pipe_shim(___SCMOBJ q_f32, ___SCMOBJ kmin_u16, ___SCMOBJ kmax_u16, ___SCMOBJ bdom_u32, ___SCMOBJ bseq_u32, ___SCMOBJ ks_f32, ___SCMOBJ vs_f32, uint32_t B, uint32_t nq, uint32_t nkv, uint32_t lo, uint32_t hi, uint32_t nb, uint32_t bt, uint32_t hd, uint32_t wdom, ___SCMOBJ rdom_u32, uint32_t nsink, uint32_t nloc, float thresh, float isd, ___SCMOBJ out_f32, ___SCMOBJ kept_out_u32) {
       if (q_f32 == ___FAL || kmin_u16 == ___FAL || kmax_u16 == ___FAL || bdom_u32 == ___FAL || bseq_u32 == ___FAL || ks_f32 == ___FAL || vs_f32 == ___FAL || out_f32 == ___FAL) return 0;
       size_t q_need = (size_t)B * (size_t)nq * (size_t)hd;
       if ((size_t)___F32VECTORSIZE(q_f32) < q_need || (size_t)___F32VECTORSIZE(out_f32) < q_need) return 0;
       size_t m_need = (size_t)nkv * (size_t)nb;
       if ((size_t)___U16VECTORSIZE(kmin_u16) < m_need * hd || (size_t)___U16VECTORSIZE(kmax_u16) < m_need * hd) return 0;
       if ((size_t)___U32VECTORSIZE(bdom_u32) < m_need || (size_t)___U32VECTORSIZE(bseq_u32) < m_need) return 0;
       size_t kv_need = m_need * (size_t)bt * (size_t)hd;
       if ((size_t)___F32VECTORSIZE(ks_f32) < kv_need || (size_t)___F32VECTORSIZE(vs_f32) < kv_need) return 0;
       const uint32_t *rdom_p = NULL;
       if (rdom_u32 != ___FAL) {
         if ((size_t)___U32VECTORSIZE(rdom_u32) < (size_t)B) return 0;
         rdom_p = ___CAST(const uint32_t*, ___BODY_AS(rdom_u32, ___tU32VECTOR));
       }
       uint32_t *kout_p = NULL;
       if (kept_out_u32 != ___FAL) {
         if ((size_t)___U32VECTORSIZE(kept_out_u32) < (size_t)nq) return 0;
         kout_p = ___CAST(uint32_t*, ___BODY_AS(kept_out_u32, ___tU32VECTOR));
       }
       return kont_substrate_emmu_s32_fused_prune_batched_attn_range(
         ___CAST(const float*, ___BODY_AS(q_f32, ___tF32VECTOR)),
         ___CAST(const uint16_t*, ___BODY_AS(kmin_u16, ___tU16VECTOR)),
         ___CAST(const uint16_t*, ___BODY_AS(kmax_u16, ___tU16VECTOR)),
         ___CAST(const uint32_t*, ___BODY_AS(bdom_u32, ___tU32VECTOR)),
         ___CAST(const uint32_t*, ___BODY_AS(bseq_u32, ___tU32VECTOR)),
         ___CAST(const float*, ___BODY_AS(ks_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(vs_f32, ___tF32VECTOR)),
         B, nq, nkv, lo, hi, nb, bt, hd, wdom, rdom_p, nsink, nloc, thresh, isd,
         ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)), kout_p);
     }
     extern int32_t kont_substrate_emmu_s32_fp16_kv_2d_range(const float *q_batch, const uint16_t *k_min_fp16, const uint16_t *k_max_fp16, const uint32_t *block_domain, const uint32_t *block_seq_ver, const uint16_t *k_slab_f16, const uint16_t *v_slab_f16, uint32_t B, uint32_t n_q_heads, uint32_t n_kv_heads, uint32_t pair_lo, uint32_t pair_hi, uint32_t n_blocks, uint32_t blk_tokens, uint32_t head_dim, uint32_t wave_domain, const uint32_t *req_domains, uint32_t n_sink, uint32_t n_local, float threshold, float inv_sqrt_d, float *out_batch, uint32_t *out_kept_per_pair);
     static int32_t kont_substrate_emmu_s32_fp16_kv_2d_shim(___SCMOBJ q_f32, ___SCMOBJ kmin_u16, ___SCMOBJ kmax_u16, ___SCMOBJ bdom_u32, ___SCMOBJ bseq_u32, ___SCMOBJ ks_u16, ___SCMOBJ vs_u16, uint32_t B, uint32_t nq, uint32_t nkv, uint32_t plo, uint32_t phi, uint32_t nb, uint32_t bt, uint32_t hd, uint32_t wdom, ___SCMOBJ rdom_u32, uint32_t nsink, uint32_t nloc, float thresh, float isd, ___SCMOBJ out_f32, ___SCMOBJ kept_out_u32) {
       if (q_f32 == ___FAL || kmin_u16 == ___FAL || kmax_u16 == ___FAL || bdom_u32 == ___FAL || bseq_u32 == ___FAL || ks_u16 == ___FAL || vs_u16 == ___FAL || out_f32 == ___FAL) return 0;
       size_t q_need = (size_t)B * (size_t)nq * (size_t)hd;
       if ((size_t)___F32VECTORSIZE(q_f32) < q_need || (size_t)___F32VECTORSIZE(out_f32) < q_need) return 0;
       size_t m_need = (size_t)nkv * (size_t)nb;
       if ((size_t)___U16VECTORSIZE(kmin_u16) < m_need * hd || (size_t)___U16VECTORSIZE(kmax_u16) < m_need * hd) return 0;
       if ((size_t)___U32VECTORSIZE(bdom_u32) < m_need || (size_t)___U32VECTORSIZE(bseq_u32) < m_need) return 0;
       size_t kv_need = m_need * (size_t)bt * (size_t)hd;
       if ((size_t)___U16VECTORSIZE(ks_u16) < kv_need || (size_t)___U16VECTORSIZE(vs_u16) < kv_need) return 0;
       const uint32_t *rdom_p = NULL;
       if (rdom_u32 != ___FAL) {
         if ((size_t)___U32VECTORSIZE(rdom_u32) < (size_t)B) return 0;
         rdom_p = ___CAST(const uint32_t*, ___BODY_AS(rdom_u32, ___tU32VECTOR));
       }
       uint32_t *kout_p = NULL;
       if (kept_out_u32 != ___FAL) {
         if ((size_t)___U32VECTORSIZE(kept_out_u32) < (size_t)(nq >> 1u)) return 0;
         kout_p = ___CAST(uint32_t*, ___BODY_AS(kept_out_u32, ___tU32VECTOR));
       }
       return kont_substrate_emmu_s32_fp16_kv_2d_range(
         ___CAST(const float*, ___BODY_AS(q_f32, ___tF32VECTOR)),
         ___CAST(const uint16_t*, ___BODY_AS(kmin_u16, ___tU16VECTOR)),
         ___CAST(const uint16_t*, ___BODY_AS(kmax_u16, ___tU16VECTOR)),
         ___CAST(const uint32_t*, ___BODY_AS(bdom_u32, ___tU32VECTOR)),
         ___CAST(const uint32_t*, ___BODY_AS(bseq_u32, ___tU32VECTOR)),
         ___CAST(const uint16_t*, ___BODY_AS(ks_u16, ___tU16VECTOR)),
         ___CAST(const uint16_t*, ___BODY_AS(vs_u16, ___tU16VECTOR)),
         B, nq, nkv, plo, phi, nb, bt, hd, wdom, rdom_p, nsink, nloc, thresh, isd,
         ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)), kout_p);
     }
     extern int32_t kont_substrate_emmu_int8_quantize_slab(const float *src_f32, uint32_t n_vecs, uint32_t head_dim, int8_t *dst_i8, float *dst_scales);
     static int32_t kont_substrate_emmu_int8_quantize_slab_shim(___SCMOBJ src_f32, uint32_t nvecs, uint32_t hd, ___SCMOBJ dst_u8, ___SCMOBJ sc_f32) {
       if (src_f32 == ___FAL || dst_u8 == ___FAL || sc_f32 == ___FAL) return 0;
       size_t need = (size_t)nvecs * (size_t)hd;
       if ((size_t)___F32VECTORSIZE(src_f32) < need || (size_t)___U8VECTORSIZE(dst_u8) < need || (size_t)___F32VECTORSIZE(sc_f32) < (size_t)nvecs) return 0;
       return kont_substrate_emmu_int8_quantize_slab(
         ___CAST(const float*, ___BODY_AS(src_f32, ___tF32VECTOR)), nvecs, hd,
         ___CAST(int8_t*, ___BODY_AS(dst_u8, ___tU8VECTOR)),
         ___CAST(float*, ___BODY_AS(sc_f32, ___tF32VECTOR)));
     }
     extern int32_t kont_substrate_emmu_s32_int8_i8mm_kv_2d_range(const float *q_batch, const uint16_t *k_min_fp16, const uint16_t *k_max_fp16, const uint32_t *block_domain, const uint32_t *block_seq_ver, const int8_t *k_slab_i8, const float *k_scales, const int8_t *v_slab_i8, const float *v_scales, uint32_t B, uint32_t n_q_heads, uint32_t n_kv_heads, uint32_t pair_lo, uint32_t pair_hi, uint32_t n_blocks, uint32_t blk_tokens, uint32_t head_dim, uint32_t wave_domain, const uint32_t *req_domains, uint32_t n_sink, uint32_t n_local, float threshold, float inv_sqrt_d, float *out_batch, uint32_t *out_kept_per_pair);
     static int32_t kont_substrate_emmu_s32_int8_i8mm_kv_2d_shim(___SCMOBJ q_f32, ___SCMOBJ kmin_u16, ___SCMOBJ kmax_u16, ___SCMOBJ bdom_u32, ___SCMOBJ bseq_u32, ___SCMOBJ ks_u8, ___SCMOBJ ksc_f32, ___SCMOBJ vs_u8, ___SCMOBJ vsc_f32, uint32_t B, uint32_t nq, uint32_t nkv, uint32_t plo, uint32_t phi, uint32_t nb, uint32_t bt, uint32_t hd, uint32_t wdom, ___SCMOBJ rdom_u32, uint32_t nsink, uint32_t nloc, float thresh, float isd, ___SCMOBJ out_f32, ___SCMOBJ kept_out_u32) {
       if (q_f32 == ___FAL || kmin_u16 == ___FAL || kmax_u16 == ___FAL || bdom_u32 == ___FAL || bseq_u32 == ___FAL || ks_u8 == ___FAL || ksc_f32 == ___FAL || vs_u8 == ___FAL || vsc_f32 == ___FAL || out_f32 == ___FAL) return 0;
       size_t q_need = (size_t)B * (size_t)nq * (size_t)hd;
       if ((size_t)___F32VECTORSIZE(q_f32) < q_need || (size_t)___F32VECTORSIZE(out_f32) < q_need) return 0;
       size_t m_need = (size_t)nkv * (size_t)nb;
       if ((size_t)___U16VECTORSIZE(kmin_u16) < m_need * hd || (size_t)___U16VECTORSIZE(kmax_u16) < m_need * hd) return 0;
       if ((size_t)___U32VECTORSIZE(bdom_u32) < m_need || (size_t)___U32VECTORSIZE(bseq_u32) < m_need) return 0;
       size_t tok_need = m_need * (size_t)bt;
       size_t kv_need = tok_need * (size_t)hd;
       if ((size_t)___U8VECTORSIZE(ks_u8) < kv_need || (size_t)___U8VECTORSIZE(vs_u8) < kv_need) return 0;
       if ((size_t)___F32VECTORSIZE(ksc_f32) < tok_need || (size_t)___F32VECTORSIZE(vsc_f32) < tok_need) return 0;
       const uint32_t *rdom_p = NULL;
       if (rdom_u32 != ___FAL) {
         if ((size_t)___U32VECTORSIZE(rdom_u32) < (size_t)B) return 0;
         rdom_p = ___CAST(const uint32_t*, ___BODY_AS(rdom_u32, ___tU32VECTOR));
       }
       uint32_t *kout_p = NULL;
       if (kept_out_u32 != ___FAL) {
         if ((size_t)___U32VECTORSIZE(kept_out_u32) < (size_t)(nq >> 1u)) return 0;
         kout_p = ___CAST(uint32_t*, ___BODY_AS(kept_out_u32, ___tU32VECTOR));
       }
       return kont_substrate_emmu_s32_int8_i8mm_kv_2d_range(
         ___CAST(const float*, ___BODY_AS(q_f32, ___tF32VECTOR)),
         ___CAST(const uint16_t*, ___BODY_AS(kmin_u16, ___tU16VECTOR)),
         ___CAST(const uint16_t*, ___BODY_AS(kmax_u16, ___tU16VECTOR)),
         ___CAST(const uint32_t*, ___BODY_AS(bdom_u32, ___tU32VECTOR)),
         ___CAST(const uint32_t*, ___BODY_AS(bseq_u32, ___tU32VECTOR)),
         ___CAST(const int8_t*, ___BODY_AS(ks_u8, ___tU8VECTOR)),
         ___CAST(const float*, ___BODY_AS(ksc_f32, ___tF32VECTOR)),
         ___CAST(const int8_t*, ___BODY_AS(vs_u8, ___tU8VECTOR)),
         ___CAST(const float*, ___BODY_AS(vsc_f32, ___tF32VECTOR)),
         B, nq, nkv, plo, phi, nb, bt, hd, wdom, rdom_p, nsink, nloc, thresh, isd,
         ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)), kout_p);
     }
     extern int32_t kont_substrate_emmu_q4_quantize_slab(const float *src_f32, uint32_t n_vecs, uint32_t head_dim, uint8_t *dst_q4, float *dst_scales);
     static int32_t kont_substrate_emmu_q4_quantize_slab_shim(___SCMOBJ src_f32, uint32_t nvecs, uint32_t hd, ___SCMOBJ dst_u8, ___SCMOBJ sc_f32) {
       if (src_f32 == ___FAL || dst_u8 == ___FAL || sc_f32 == ___FAL) return 0;
       size_t need = (size_t)nvecs * (size_t)hd;
       if ((size_t)___F32VECTORSIZE(src_f32) < need || (size_t)___U8VECTORSIZE(dst_u8) < (need >> 1u) || (size_t)___F32VECTORSIZE(sc_f32) < (size_t)nvecs) return 0;
       return kont_substrate_emmu_q4_quantize_slab(
         ___CAST(const float*, ___BODY_AS(src_f32, ___tF32VECTOR)), nvecs, hd,
         ___CAST(uint8_t*, ___BODY_AS(dst_u8, ___tU8VECTOR)),
         ___CAST(float*, ___BODY_AS(sc_f32, ___tF32VECTOR)));
     }
     extern int32_t kont_substrate_emmu_s32_mixed_kv_2d_range(const float *q_batch, const uint16_t *k_min_fp16, const uint16_t *k_max_fp16, const uint32_t *block_domain, const uint32_t *block_seq_ver, const uint8_t *block_tier, const int8_t *k_slab_q8, const float *k_scales_q8, const int8_t *v_slab_q8, const float *v_scales_q8, const uint8_t *k_slab_q4, const float *k_scales_q4, const uint8_t *v_slab_q4, const float *v_scales_q4, uint32_t B, uint32_t n_q_heads, uint32_t n_kv_heads, uint32_t pair_lo, uint32_t pair_hi, uint32_t n_blocks, uint32_t blk_tokens, uint32_t head_dim, uint32_t wave_domain, const uint32_t *req_domains, uint32_t n_sink, uint32_t n_local, float threshold, float inv_sqrt_d, float *out_batch, uint32_t *out_kept_per_pair);
     static int32_t kont_substrate_emmu_s32_mixed_kv_2d_shim(___SCMOBJ q_f32, ___SCMOBJ kmin_u16, ___SCMOBJ kmax_u16, ___SCMOBJ bdom_u32, ___SCMOBJ bseq_u32, ___SCMOBJ btier_u8, ___SCMOBJ k8_u8, ___SCMOBJ k8s_f32, ___SCMOBJ v8_u8, ___SCMOBJ v8s_f32, ___SCMOBJ k4_u8, ___SCMOBJ k4s_f32, ___SCMOBJ v4_u8, ___SCMOBJ v4s_f32, uint32_t B, uint32_t nq, uint32_t nkv, uint32_t plo, uint32_t phi, uint32_t nb, uint32_t bt, uint32_t hd, uint32_t wdom, ___SCMOBJ rdom_u32, uint32_t nsink, uint32_t nloc, float thresh, float isd, ___SCMOBJ out_f32, ___SCMOBJ kept_out_u32) {
       if (q_f32 == ___FAL || kmin_u16 == ___FAL || kmax_u16 == ___FAL || bdom_u32 == ___FAL || bseq_u32 == ___FAL || btier_u8 == ___FAL || k8_u8 == ___FAL || k8s_f32 == ___FAL || v8_u8 == ___FAL || v8s_f32 == ___FAL || k4_u8 == ___FAL || k4s_f32 == ___FAL || v4_u8 == ___FAL || v4s_f32 == ___FAL || out_f32 == ___FAL) return 0;
       size_t q_need = (size_t)B * (size_t)nq * (size_t)hd;
       if ((size_t)___F32VECTORSIZE(q_f32) < q_need || (size_t)___F32VECTORSIZE(out_f32) < q_need) return 0;
       size_t m_need = (size_t)nkv * (size_t)nb;
       if ((size_t)___U16VECTORSIZE(kmin_u16) < m_need * hd || (size_t)___U16VECTORSIZE(kmax_u16) < m_need * hd) return 0;
       if ((size_t)___U32VECTORSIZE(bdom_u32) < m_need || (size_t)___U32VECTORSIZE(bseq_u32) < m_need || (size_t)___U8VECTORSIZE(btier_u8) < m_need) return 0;
       size_t tok_need = m_need * (size_t)bt;
       size_t kv8_need = tok_need * (size_t)hd;
       size_t kv4_need = tok_need * (size_t)(hd >> 1u);
       if ((size_t)___U8VECTORSIZE(k8_u8) < kv8_need || (size_t)___U8VECTORSIZE(v8_u8) < kv8_need) return 0;
       if ((size_t)___U8VECTORSIZE(k4_u8) < kv4_need || (size_t)___U8VECTORSIZE(v4_u8) < kv4_need) return 0;
       if ((size_t)___F32VECTORSIZE(k8s_f32) < tok_need || (size_t)___F32VECTORSIZE(v8s_f32) < tok_need) return 0;
       if ((size_t)___F32VECTORSIZE(k4s_f32) < tok_need || (size_t)___F32VECTORSIZE(v4s_f32) < tok_need) return 0;
       const uint32_t *rdom_p = NULL;
       if (rdom_u32 != ___FAL) {
         if ((size_t)___U32VECTORSIZE(rdom_u32) < (size_t)B) return 0;
         rdom_p = ___CAST(const uint32_t*, ___BODY_AS(rdom_u32, ___tU32VECTOR));
       }
       uint32_t *kout_p = NULL;
       if (kept_out_u32 != ___FAL) {
         if ((size_t)___U32VECTORSIZE(kept_out_u32) < (size_t)(nq >> 1u)) return 0;
         kout_p = ___CAST(uint32_t*, ___BODY_AS(kept_out_u32, ___tU32VECTOR));
       }
       return kont_substrate_emmu_s32_mixed_kv_2d_range(
         ___CAST(const float*, ___BODY_AS(q_f32, ___tF32VECTOR)),
         ___CAST(const uint16_t*, ___BODY_AS(kmin_u16, ___tU16VECTOR)),
         ___CAST(const uint16_t*, ___BODY_AS(kmax_u16, ___tU16VECTOR)),
         ___CAST(const uint32_t*, ___BODY_AS(bdom_u32, ___tU32VECTOR)),
         ___CAST(const uint32_t*, ___BODY_AS(bseq_u32, ___tU32VECTOR)),
         ___CAST(const uint8_t*, ___BODY_AS(btier_u8, ___tU8VECTOR)),
         ___CAST(const int8_t*, ___BODY_AS(k8_u8, ___tU8VECTOR)),
         ___CAST(const float*, ___BODY_AS(k8s_f32, ___tF32VECTOR)),
         ___CAST(const int8_t*, ___BODY_AS(v8_u8, ___tU8VECTOR)),
         ___CAST(const float*, ___BODY_AS(v8s_f32, ___tF32VECTOR)),
         ___CAST(const uint8_t*, ___BODY_AS(k4_u8, ___tU8VECTOR)),
         ___CAST(const float*, ___BODY_AS(k4s_f32, ___tF32VECTOR)),
         ___CAST(const uint8_t*, ___BODY_AS(v4_u8, ___tU8VECTOR)),
         ___CAST(const float*, ___BODY_AS(v4s_f32, ___tF32VECTOR)),
         B, nq, nkv, plo, phi, nb, bt, hd, wdom, rdom_p, nsink, nloc, thresh, isd,
         ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)), kout_p);
     }
     extern int32_t kont_substrate_emmu_migrate_block_tier(uint32_t *block_domain, uint32_t *block_seq_ver, uint8_t *block_tier, int8_t *k_slab_q8, float *k_scales_q8, int8_t *v_slab_q8, float *v_scales_q8, uint8_t *k_slab_q4, float *k_scales_q4, uint8_t *v_slab_q4, float *v_scales_q4, uint32_t kv_head, uint32_t blk, uint32_t n_kv_heads, uint32_t n_blocks, uint32_t blk_tokens, uint32_t head_dim, uint32_t wave_domain, uint32_t n_sink, uint32_t n_local, uint32_t target_tier);
     static int32_t kont_substrate_emmu_migrate_block_tier_shim(___SCMOBJ bdom_u32, ___SCMOBJ bseq_u32, ___SCMOBJ btier_u8, ___SCMOBJ k8_u8, ___SCMOBJ k8s_f32, ___SCMOBJ v8_u8, ___SCMOBJ v8s_f32, ___SCMOBJ k4_u8, ___SCMOBJ k4s_f32, ___SCMOBJ v4_u8, ___SCMOBJ v4s_f32, uint32_t kvh, uint32_t blk, uint32_t nkv, uint32_t nb, uint32_t bt, uint32_t hd, uint32_t wdom, uint32_t nsink, uint32_t nloc, uint32_t tgt) {
       if (bdom_u32 == ___FAL || bseq_u32 == ___FAL || btier_u8 == ___FAL || k8_u8 == ___FAL || k8s_f32 == ___FAL || v8_u8 == ___FAL || v8s_f32 == ___FAL || k4_u8 == ___FAL || k4s_f32 == ___FAL || v4_u8 == ___FAL || v4s_f32 == ___FAL) return 0;
       size_t m_need = (size_t)nkv * (size_t)nb;
       if ((size_t)___U32VECTORSIZE(bdom_u32) < m_need || (size_t)___U32VECTORSIZE(bseq_u32) < m_need || (size_t)___U8VECTORSIZE(btier_u8) < m_need) return 0;
       size_t tok_need = m_need * (size_t)bt;
       size_t kv8_need = tok_need * (size_t)hd;
       size_t kv4_need = tok_need * (size_t)(hd >> 1u);
       if ((size_t)___U8VECTORSIZE(k8_u8) < kv8_need || (size_t)___U8VECTORSIZE(v8_u8) < kv8_need) return 0;
       if ((size_t)___U8VECTORSIZE(k4_u8) < kv4_need || (size_t)___U8VECTORSIZE(v4_u8) < kv4_need) return 0;
       if ((size_t)___F32VECTORSIZE(k8s_f32) < tok_need || (size_t)___F32VECTORSIZE(v8s_f32) < tok_need) return 0;
       if ((size_t)___F32VECTORSIZE(k4s_f32) < tok_need || (size_t)___F32VECTORSIZE(v4s_f32) < tok_need) return 0;
       return kont_substrate_emmu_migrate_block_tier(
         ___CAST(uint32_t*, ___BODY_AS(bdom_u32, ___tU32VECTOR)),
         ___CAST(uint32_t*, ___BODY_AS(bseq_u32, ___tU32VECTOR)),
         ___CAST(uint8_t*, ___BODY_AS(btier_u8, ___tU8VECTOR)),
         ___CAST(int8_t*, ___BODY_AS(k8_u8, ___tU8VECTOR)),
         ___CAST(float*, ___BODY_AS(k8s_f32, ___tF32VECTOR)),
         ___CAST(int8_t*, ___BODY_AS(v8_u8, ___tU8VECTOR)),
         ___CAST(float*, ___BODY_AS(v8s_f32, ___tF32VECTOR)),
         ___CAST(uint8_t*, ___BODY_AS(k4_u8, ___tU8VECTOR)),
         ___CAST(float*, ___BODY_AS(k4s_f32, ___tF32VECTOR)),
         ___CAST(uint8_t*, ___BODY_AS(v4_u8, ___tU8VECTOR)),
         ___CAST(float*, ___BODY_AS(v4s_f32, ___tF32VECTOR)),
         kvh, blk, nkv, nb, bt, hd, wdom, nsink, nloc, tgt);
     }
     extern int32_t kont_substrate_emmu_merkle_seal_wave(const uint32_t *tok_ids, const uint32_t *branch_domains, uint32_t B, uint32_t n_blocks, uint32_t blk_tokens, uint32_t layer_kind, uint64_t *out_hashes, uint32_t *out_lcp);
     static int32_t kont_substrate_emmu_merkle_seal_wave_shim(___SCMOBJ toks_u32, ___SCMOBJ doms_u32, uint32_t B, uint32_t nb, uint32_t bt, uint32_t lkind, ___SCMOBJ hashes_u64, ___SCMOBJ lcp_out_u32) {
       if (toks_u32 == ___FAL || doms_u32 == ___FAL || hashes_u64 == ___FAL) return 0;
       size_t h_need = (size_t)B * (size_t)nb;
       if ((size_t)___U32VECTORSIZE(doms_u32) < (size_t)B || (size_t)___U64VECTORSIZE(hashes_u64) < h_need) return 0;
       if ((size_t)___U32VECTORSIZE(toks_u32) < h_need * (size_t)bt) return 0;
       uint32_t *lcp_p = NULL;
       if (lcp_out_u32 != ___FAL) {
         if ((size_t)___U32VECTORSIZE(lcp_out_u32) < 1u) return 0;
         lcp_p = ___CAST(uint32_t*, ___BODY_AS(lcp_out_u32, ___tU32VECTOR));
       }
       return kont_substrate_emmu_merkle_seal_wave(
         ___CAST(const uint32_t*, ___BODY_AS(toks_u32, ___tU32VECTOR)),
         ___CAST(const uint32_t*, ___BODY_AS(doms_u32, ___tU32VECTOR)),
         B, nb, bt, lkind,
         ___CAST(uint64_t*, ___BODY_AS(hashes_u64, ___tU64VECTOR)), lcp_p);
     }
     extern int32_t kont_substrate_emmu_spec_tree_verify_prefix(const uint32_t *parent, const uint16_t *ancestor_mask, const uint32_t *draft_tok, const uint32_t *target_tok, uint32_t K, uint32_t weaver_domain, uint32_t expected_domain, uint32_t *out_accept_path, uint32_t *out_accept_len, uint32_t *out_bonus_tok);
     static int32_t kont_substrate_emmu_spec_tree_verify_shim(___SCMOBJ par_u32, ___SCMOBJ mask_u16, ___SCMOBJ draft_u32, ___SCMOBJ tgt_u32, uint32_t K, uint32_t wdom, uint32_t edom, ___SCMOBJ path_u32, ___SCMOBJ res_u32) {
       if (par_u32 == ___FAL || mask_u16 == ___FAL || draft_u32 == ___FAL || tgt_u32 == ___FAL || path_u32 == ___FAL || res_u32 == ___FAL) return 0;
       if ((size_t)___U32VECTORSIZE(par_u32) < (size_t)K || (size_t)___U16VECTORSIZE(mask_u16) < (size_t)K ||
           (size_t)___U32VECTORSIZE(draft_u32) < (size_t)K || (size_t)___U32VECTORSIZE(tgt_u32) < (size_t)K ||
           (size_t)___U32VECTORSIZE(path_u32) < (size_t)K || (size_t)___U32VECTORSIZE(res_u32) < 2u) return 0;
       uint32_t *rp = ___CAST(uint32_t*, ___BODY_AS(res_u32, ___tU32VECTOR));
       return kont_substrate_emmu_spec_tree_verify_prefix(
         ___CAST(const uint32_t*, ___BODY_AS(par_u32, ___tU32VECTOR)),
         ___CAST(const uint16_t*, ___BODY_AS(mask_u16, ___tU16VECTOR)),
         ___CAST(const uint32_t*, ___BODY_AS(draft_u32, ___tU32VECTOR)),
         ___CAST(const uint32_t*, ___BODY_AS(tgt_u32, ___tU32VECTOR)),
         K, wdom, edom,
         ___CAST(uint32_t*, ___BODY_AS(path_u32, ___tU32VECTOR)), &rp[0], &rp[1]);
     }
     extern int32_t kont_substrate_emmu_gdn_q8_quantize_state(const float *state_f32, uint32_t n_heads, uint32_t dv, uint32_t dk, int8_t *state_i8, float *state_scales);
     static int32_t kont_substrate_emmu_gdn_q8_quantize_shim(___SCMOBJ s_f32, uint32_t nh, uint32_t dv, uint32_t dk, ___SCMOBJ s_u8, ___SCMOBJ sc_f32) {
       if (s_f32 == ___FAL || s_u8 == ___FAL || sc_f32 == ___FAL) return 0;
       size_t rows = (size_t)nh * (size_t)dv;
       if ((size_t)___F32VECTORSIZE(s_f32) < rows * dk || (size_t)___U8VECTORSIZE(s_u8) < rows * dk || (size_t)___F32VECTORSIZE(sc_f32) < rows) return 0;
       return kont_substrate_emmu_gdn_q8_quantize_state(
         ___CAST(const float*, ___BODY_AS(s_f32, ___tF32VECTOR)), nh, dv, dk,
         ___CAST(int8_t*, ___BODY_AS(s_u8, ___tU8VECTOR)),
         ___CAST(float*, ___BODY_AS(sc_f32, ___tF32VECTOR)));
     }
     extern int32_t kont_substrate_emmu_gdn_q8_i8mm_spec_tree_range(int8_t *state_i8, float *state_scales, const float *q_tree, const float *k_tree, const float *v_tree, const float *alpha_tree, const float *beta_tree, const uint32_t *parent, const uint16_t *anc_mask, const uint32_t *accept_path, uint32_t n_heads, uint32_t h_lo, uint32_t h_hi, uint32_t K, uint32_t commit_len, uint32_t dk, uint32_t dv, uint32_t weaver_domain, uint32_t expected_domain, float *out_tree);
     static int32_t kont_substrate_emmu_gdn_q8_spec_tree_shim(___SCMOBJ s_u8, ___SCMOBJ sc_f32, ___SCMOBJ q_f32, ___SCMOBJ k_f32, ___SCMOBJ v_f32, ___SCMOBJ al_f32, ___SCMOBJ be_f32, ___SCMOBJ par_u32, ___SCMOBJ mask_u16, ___SCMOBJ path_u32, uint32_t nh, uint32_t hlo, uint32_t hhi, uint32_t K, uint32_t clen, uint32_t dk, uint32_t dv, uint32_t wdom, uint32_t edom, ___SCMOBJ out_f32) {
       if (s_u8 == ___FAL || sc_f32 == ___FAL || q_f32 == ___FAL || k_f32 == ___FAL || v_f32 == ___FAL || al_f32 == ___FAL || be_f32 == ___FAL || par_u32 == ___FAL || mask_u16 == ___FAL || out_f32 == ___FAL) return 0;
       size_t rows = (size_t)nh * (size_t)dv;
       size_t hK   = (size_t)nh * (size_t)K;
       if ((size_t)___U8VECTORSIZE(s_u8) < rows * dk || (size_t)___F32VECTORSIZE(sc_f32) < rows) return 0;
       if ((size_t)___F32VECTORSIZE(q_f32) < hK * dk || (size_t)___F32VECTORSIZE(k_f32) < hK * dk ||
           (size_t)___F32VECTORSIZE(v_f32) < hK * dv || (size_t)___F32VECTORSIZE(out_f32) < hK * dv) return 0;
       if ((size_t)___F32VECTORSIZE(al_f32) < hK || (size_t)___F32VECTORSIZE(be_f32) < hK) return 0;
       if ((size_t)___U32VECTORSIZE(par_u32) < (size_t)K || (size_t)___U16VECTORSIZE(mask_u16) < (size_t)K) return 0;
       const uint32_t *pp = NULL;
       if (clen > 0u) {
         if (path_u32 == ___FAL || (size_t)___U32VECTORSIZE(path_u32) < (size_t)clen) return 0;
         pp = ___CAST(const uint32_t*, ___BODY_AS(path_u32, ___tU32VECTOR));
       }
       return kont_substrate_emmu_gdn_q8_i8mm_spec_tree_range(
         ___CAST(int8_t*, ___BODY_AS(s_u8, ___tU8VECTOR)),
         ___CAST(float*, ___BODY_AS(sc_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(q_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(k_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(v_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(al_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(be_f32, ___tF32VECTOR)),
         ___CAST(const uint32_t*, ___BODY_AS(par_u32, ___tU32VECTOR)),
         ___CAST(const uint16_t*, ___BODY_AS(mask_u16, ___tU16VECTOR)),
         pp, nh, hlo, hhi, K, clen, dk, dv, wdom, edom,
         ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)));
     }
     extern int32_t kont_substrate_emmu_metal_ffn_is_available(void);
     extern int32_t kont_substrate_emmu_metal_ffn_init_pool(uint32_t max_B, uint32_t max_M, uint32_t max_K, const float *w_gate_f32, const float *w_up_f32);
     static int32_t kont_substrate_emmu_metal_ffn_init_shim(uint32_t max_B, uint32_t max_M, uint32_t max_K, ___SCMOBJ wg_f32, ___SCMOBJ wu_f32) {
       if (wg_f32 == ___FAL || wu_f32 == ___FAL) return 0;
       size_t need = (size_t)max_M * (size_t)max_K;
       if ((size_t)___F32VECTORSIZE(wg_f32) < need || (size_t)___F32VECTORSIZE(wu_f32) < need) return 0;
       return kont_substrate_emmu_metal_ffn_init_pool(
         max_B, max_M, max_K,
         ___CAST(const float*, ___BODY_AS(wg_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(wu_f32, ___tF32VECTOR)));
     }
     extern int32_t kont_substrate_emmu_metal_ffn_submit_async(uint32_t slot_id, const float *x_f32, uint32_t B, uint32_t M, uint32_t K, uint32_t act_kind, uint32_t weaver_domain, uint32_t expected_domain);
     static int32_t kont_substrate_emmu_metal_ffn_submit_shim(uint32_t slot, ___SCMOBJ x_f32, uint32_t B, uint32_t M, uint32_t K, uint32_t act, uint32_t wdom, uint32_t edom) {
       if (x_f32 == ___FAL || (size_t)___F32VECTORSIZE(x_f32) < (size_t)B * (size_t)K) return 0;
       return kont_substrate_emmu_metal_ffn_submit_async(
         slot, ___CAST(const float*, ___BODY_AS(x_f32, ___tF32VECTOR)),
         B, M, K, act, wdom, edom);
     }
     extern int32_t kont_substrate_emmu_metal_ffn_await(uint32_t slot_id, float *out_f32, uint32_t B, uint32_t M, uint32_t expected_domain);
     static int32_t kont_substrate_emmu_metal_ffn_await_shim(uint32_t slot, ___SCMOBJ out_f32, uint32_t B, uint32_t M, uint32_t edom) {
       if (out_f32 == ___FAL || (size_t)___F32VECTORSIZE(out_f32) < (size_t)B * (size_t)M) return 0;
       return kont_substrate_emmu_metal_ffn_await(
         slot, ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)), B, M, edom);
     }
     extern uint32_t kont_substrate_emmu_batched_tree_ext_caps(void);
     extern int32_t kont_substrate_emmu_s32_8q_smmla_mixed_kv_range(const float *q_batch, const uint16_t *k_min_fp16, const uint16_t *k_max_fp16, const uint32_t *block_domain, const uint32_t *block_seq_ver, const uint8_t *block_tier, const int8_t *k_slab_q8, const float *k_scales_q8, const int8_t *v_slab_q8, const float *v_scales_q8, const uint8_t *k_slab_q4, const float *k_scales_q4, const uint8_t *v_slab_q4, const float *v_scales_q4, uint32_t B, uint32_t n_q_heads, uint32_t n_kv_heads, uint32_t qh_lo, uint32_t qh_hi, uint32_t n_blocks, uint32_t blk_tokens, uint32_t head_dim, uint32_t wave_domain, const uint32_t *req_domains, uint32_t n_sink, uint32_t n_local, float threshold, float inv_sqrt_d, float *out_batch, uint32_t *out_kept_per_qh);
     static int32_t kont_substrate_emmu_8q_gqa_shim(___SCMOBJ q_f32, ___SCMOBJ kmin_u16, ___SCMOBJ kmax_u16, ___SCMOBJ bdom_u32, ___SCMOBJ bseq_u32, ___SCMOBJ btier_u8, ___SCMOBJ k8_u8, ___SCMOBJ k8s_f32, ___SCMOBJ v8_u8, ___SCMOBJ v8s_f32, ___SCMOBJ k4_u8, ___SCMOBJ k4s_f32, ___SCMOBJ v4_u8, ___SCMOBJ v4s_f32, uint32_t B, uint32_t nq, uint32_t nkv, uint32_t qlo, uint32_t qhi, uint32_t nb, uint32_t bt, uint32_t hd, uint32_t wdom, ___SCMOBJ rdom_u32, uint32_t nsink, uint32_t nloc, float thresh, float isd, ___SCMOBJ out_f32, ___SCMOBJ kept_u32) {
       if (q_f32 == ___FAL || kmin_u16 == ___FAL || kmax_u16 == ___FAL || bdom_u32 == ___FAL || bseq_u32 == ___FAL || btier_u8 == ___FAL || k8_u8 == ___FAL || k8s_f32 == ___FAL || v8_u8 == ___FAL || v8s_f32 == ___FAL || k4_u8 == ___FAL || k4s_f32 == ___FAL || v4_u8 == ___FAL || v4s_f32 == ___FAL || out_f32 == ___FAL) return 0;
       size_t q_need = (size_t)B * (size_t)nq * (size_t)hd;
       size_t m_need = (size_t)nkv * (size_t)nb;
       size_t tok_need = m_need * (size_t)bt;
       if ((size_t)___F32VECTORSIZE(q_f32) < q_need || (size_t)___F32VECTORSIZE(out_f32) < q_need) return 0;
       if ((size_t)___U16VECTORSIZE(kmin_u16) < m_need * hd || (size_t)___U16VECTORSIZE(kmax_u16) < m_need * hd) return 0;
       if ((size_t)___U32VECTORSIZE(bdom_u32) < m_need || (size_t)___U32VECTORSIZE(bseq_u32) < m_need || (size_t)___U8VECTORSIZE(btier_u8) < m_need) return 0;
       if ((size_t)___U8VECTORSIZE(k8_u8) < tok_need * hd || (size_t)___U8VECTORSIZE(v8_u8) < tok_need * hd) return 0;
       if ((size_t)___U8VECTORSIZE(k4_u8) < tok_need * (hd >> 1u) || (size_t)___U8VECTORSIZE(v4_u8) < tok_need * (hd >> 1u)) return 0;
       if ((size_t)___F32VECTORSIZE(k8s_f32) < tok_need || (size_t)___F32VECTORSIZE(v8s_f32) < tok_need || (size_t)___F32VECTORSIZE(k4s_f32) < tok_need || (size_t)___F32VECTORSIZE(v4s_f32) < tok_need) return 0;
       const uint32_t *rp = (rdom_u32 != ___FAL && (size_t)___U32VECTORSIZE(rdom_u32) >= (size_t)B) ? ___CAST(const uint32_t*, ___BODY_AS(rdom_u32, ___tU32VECTOR)) : NULL;
       uint32_t *kp = (kept_u32 != ___FAL && (size_t)___U32VECTORSIZE(kept_u32) >= (size_t)nq) ? ___CAST(uint32_t*, ___BODY_AS(kept_u32, ___tU32VECTOR)) : NULL;
       return kont_substrate_emmu_s32_8q_smmla_mixed_kv_range(
         ___CAST(const float*, ___BODY_AS(q_f32, ___tF32VECTOR)), ___CAST(const uint16_t*, ___BODY_AS(kmin_u16, ___tU16VECTOR)), ___CAST(const uint16_t*, ___BODY_AS(kmax_u16, ___tU16VECTOR)),
         ___CAST(const uint32_t*, ___BODY_AS(bdom_u32, ___tU32VECTOR)), ___CAST(const uint32_t*, ___BODY_AS(bseq_u32, ___tU32VECTOR)), ___CAST(const uint8_t*, ___BODY_AS(btier_u8, ___tU8VECTOR)),
         ___CAST(const int8_t*, ___BODY_AS(k8_u8, ___tU8VECTOR)), ___CAST(const float*, ___BODY_AS(k8s_f32, ___tF32VECTOR)), ___CAST(const int8_t*, ___BODY_AS(v8_u8, ___tU8VECTOR)), ___CAST(const float*, ___BODY_AS(v8s_f32, ___tF32VECTOR)),
         ___CAST(const uint8_t*, ___BODY_AS(k4_u8, ___tU8VECTOR)), ___CAST(const float*, ___BODY_AS(k4s_f32, ___tF32VECTOR)), ___CAST(const uint8_t*, ___BODY_AS(v4_u8, ___tU8VECTOR)), ___CAST(const float*, ___BODY_AS(v4s_f32, ___tF32VECTOR)),
         B, nq, nkv, qlo, qhi, nb, bt, hd, wdom, rp, nsink, nloc, thresh, isd, ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)), kp);
     }
     extern int32_t kont_substrate_emmu_gdn_q8_i8mm_batched_req_range(int8_t *state_i8_all, float *state_scales_all, const float *q_all, const float *k_all, const float *v_all, const float *alpha_all, const float *beta_all, const uint32_t *parent, const uint16_t *anc_mask, uint32_t B_req, uint32_t n_heads, uint32_t item_lo, uint32_t item_hi, uint32_t K, uint32_t dk, uint32_t dv, uint32_t wave_domain, const uint32_t *req_domains, float *out_all);
     extern uint64_t kont_substrate_process_rss_bytes(int32_t pid);
     extern uint64_t kont_substrate_host_total_ram_bytes(void);
     static int32_t kont_substrate_emmu_batched_gdn_shim(___SCMOBJ s_u8, ___SCMOBJ sc_f32, ___SCMOBJ q_f32, ___SCMOBJ k_f32, ___SCMOBJ v_f32, ___SCMOBJ al_f32, ___SCMOBJ be_f32, ___SCMOBJ par_u32, ___SCMOBJ mask_u16, uint32_t Breq, uint32_t nh, uint32_t ilo, uint32_t ihi, uint32_t K, uint32_t dk, uint32_t dv, uint32_t wdom, ___SCMOBJ rdom_u32, ___SCMOBJ out_f32) {
       if (s_u8 == ___FAL || sc_f32 == ___FAL || q_f32 == ___FAL || k_f32 == ___FAL || v_f32 == ___FAL || al_f32 == ___FAL || be_f32 == ___FAL || par_u32 == ___FAL || mask_u16 == ___FAL || rdom_u32 == ___FAL || out_f32 == ___FAL) return 0;
       size_t bh = (size_t)Breq * (size_t)nh;
       if ((size_t)___U8VECTORSIZE(s_u8) < bh * dv * dk || (size_t)___F32VECTORSIZE(sc_f32) < bh * dv) return 0;
       if ((size_t)___F32VECTORSIZE(q_f32) < bh * K * dk || (size_t)___F32VECTORSIZE(k_f32) < bh * K * dk || (size_t)___F32VECTORSIZE(v_f32) < bh * K * dv || (size_t)___F32VECTORSIZE(out_f32) < bh * K * dv) return 0;
       if ((size_t)___F32VECTORSIZE(al_f32) < bh * K || (size_t)___F32VECTORSIZE(be_f32) < bh * K || (size_t)___U32VECTORSIZE(rdom_u32) < (size_t)Breq) return 0;
       if ((size_t)___U32VECTORSIZE(par_u32) < (size_t)K || (size_t)___U16VECTORSIZE(mask_u16) < (size_t)K) return 0;
       return kont_substrate_emmu_gdn_q8_i8mm_batched_req_range(
         ___CAST(int8_t*, ___BODY_AS(s_u8, ___tU8VECTOR)), ___CAST(float*, ___BODY_AS(sc_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(q_f32, ___tF32VECTOR)), ___CAST(const float*, ___BODY_AS(k_f32, ___tF32VECTOR)), ___CAST(const float*, ___BODY_AS(v_f32, ___tF32VECTOR)),
         ___CAST(const float*, ___BODY_AS(al_f32, ___tF32VECTOR)), ___CAST(const float*, ___BODY_AS(be_f32, ___tF32VECTOR)),
         ___CAST(const uint32_t*, ___BODY_AS(par_u32, ___tU32VECTOR)), ___CAST(const uint16_t*, ___BODY_AS(mask_u16, ___tU16VECTOR)),
         Breq, nh, ilo, ihi, K, dk, dv, wdom, ___CAST(const uint32_t*, ___BODY_AS(rdom_u32, ___tU32VECTOR)), ___CAST(float*, ___BODY_AS(out_f32, ___tF32VECTOR)));
     }")
  (fns
    ;; OS & Hardware Backend Taxonomy (ADR-0009)
    (c-kont-host-os-name              ()                     nonnull-char-string "___return((char *)kont_host_os_name());")
    (c-kont-host-arch-name            ()                     nonnull-char-string "___return((char *)kont_host_arch_name());")
    (c-kont-backend-count             ()                     unsigned-int32      "kont_backend_count")
    (c-kont-backend-vendor            (nonnull-char-string)  nonnull-char-string "___return((char *)kont_backend_vendor(___arg1));")
    (c-kont-backend-runtime-api       (nonnull-char-string)  nonnull-char-string "___return((char *)kont_backend_runtime_api(___arg1));")
    (c-kont-backend-device-class      (nonnull-char-string)  int32               "kont_backend_device_class")
    (c-kont-backend-os-mask           (nonnull-char-string)  unsigned-int32      "kont_backend_os_mask")
    ;; Portable CPU SIMD Q4_0 & Pthread Pool Introspection / Verifier
    (c-kont-cpu-simd-isa-name         ()                     nonnull-char-string "___return((char *)kont_cpu_simd_isa_name());")
    (c-kont-cpu-pool-thread-count     ()                     unsigned-int32      "kont_cpu_pool_thread_count")
    (c-kont-verify-cpu-simd-q4-parity (unsigned-int32 unsigned-int32) int32      "kont_verify_cpu_simd_q4_parity")
    ;; C Substrate Mechanism Framework Read-Only Capability Manifest (ADR-0089)
    (c-kont-substrate-framework-caps-u64 (scheme-object)     int32               "kont_substrate_fw_caps_u64_shim")
    ;; Stateless ARM64 I8MM (SMMLA) / SDOT Microkernels & CSR MoE Bucket Ops (ADR-0090)
    (c-kont-substrate-q8-prepack-bytes   (unsigned-int32 unsigned-int32) unsigned-int64 "___return((uint64_t)kont_substrate_q8_prepack_bytes(___arg1, ___arg2));")
    (c-kont-substrate-q8-prepack-acts    (scheme-object unsigned-int32 unsigned-int32 int32 scheme-object) int32 "kont_substrate_q8_prepack_shim")
    (c-kont-substrate-gemm-q4-prepacked-range
      (scheme-object unsigned-int32 scheme-object unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object)
      int32 "kont_substrate_gemm_q4_prepacked_shim")
    (c-kont-substrate-gemm-q8-prepacked-range
      (scheme-object unsigned-int32 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object)
      int32 "kont_substrate_gemm_q8_prepacked_shim")
    (c-kont-substrate-moe-bucket-q4-i8mm
      (scheme-object unsigned-int32 scheme-object unsigned-int32 unsigned-int32 scheme-object unsigned-int64 unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object unsigned-int32)
      int32 "kont_substrate_moe_bucket_q4_shim")
    ;; Stateless Q4_K_M Super-Block & Fused Gate+Up+SwiGLU/GeGLU I8MM Ops (ADR-0091)
    (c-kont-substrate-q8k-prepack-bytes (unsigned-int32 unsigned-int32) unsigned-int64 "___return((uint64_t)kont_substrate_q8k_prepack_bytes(___arg1, ___arg2));")
    (c-kont-substrate-q8k-prepack-acts  (scheme-object unsigned-int32 unsigned-int32 scheme-object) int32 "kont_substrate_q8k_prepack_shim")
    (c-kont-substrate-gemm-q4k-prepacked-range
      (scheme-object unsigned-int32 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object)
      int32 "kont_substrate_gemm_q4k_prepacked_shim")
    (c-kont-substrate-fused-glu-q4k-prepacked-range
      (scheme-object unsigned-int32 scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object)
      int32 "kont_substrate_fused_glu_q4k_prepacked_shim")
    ;; Stateless Q6_K Super-Block & Fused Residual Add I8MM Op (ADR-0092)
    (c-kont-substrate-gemm-q6k-prepacked-range
      (scheme-object unsigned-int32 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object)
      int32 "kont_substrate_gemm_q6k_prepacked_shim")
    ;; Stateless Fused RMSNorm->Q8_0 & Zero-Logit-DRAM Streaming / Sparse-Candidate Vocab-Head Ops (ADR-0093)
    (c-kont-substrate-rmsnorm-to-q8-prepack-range
      (scheme-object scheme-object unsigned-int32 unsigned-int32 float32 unsigned-int32 unsigned-int32 scheme-object)
      int32 "kont_substrate_rmsnorm_to_q8_prepack_shim")
    (c-kont-substrate-lmhead-q6k-stream-topk-range
      (scheme-object unsigned-int32 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 float32 unsigned-int32 scheme-object scheme-object)
      int32 "kont_substrate_lmhead_q6k_stream_topk_shim")
    (c-kont-substrate-lmhead-q6k-sparse-rows-range
      (scheme-object unsigned-int32 scheme-object unsigned-int32 unsigned-int32 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 float32 unsigned-int32 scheme-object)
      int32 "kont_substrate_lmhead_q6k_sparse_rows_shim")
    ;; Stateless Chunked-WY Gated DeltaNet & Zero-Rollback Speculative Prefix Commit Ops (ADR-0094)
    (c-kont-substrate-gdn-wy-eval-heads-range
      (scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object)
      int32 "kont_substrate_gdn_wy_eval_shim")
    (c-kont-substrate-gdn-wy-commit-heads-range
      (scheme-object scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32)
      int32 "kont_substrate_gdn_wy_commit_shim")
    (c-kont-substrate-gdn-wy-fused-heads-range
      (scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object)
      int32 "kont_substrate_gdn_wy_fused_shim")
    ;; Stateless 100% EMMU-Native Super32 Sparse Attention & 5-Tier Stratified GDN Ops (ADR-0095)
    (c-kont-substrate-emmu-super32-attn-range
      (scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object unsigned-int32 float32 scheme-object)
      int32 "kont_substrate_emmu_super32_attn_shim")
    (c-kont-substrate-emmu-strat-gdn-wy-range
      (scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object)
      int32 "kont_substrate_emmu_strat_gdn_wy_shim")
    (c-kont-substrate-emmu-super32-batched-attn-range
      (scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object unsigned-int32 scheme-object float32 scheme-object)
      int32 "kont_substrate_emmu_super32_batched_attn_shim")
    (c-kont-substrate-emmu-s32-fused-prune-batched-attn-range
      (scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object unsigned-int32 unsigned-int32 float32 float32 scheme-object scheme-object)
      int32 "kont_substrate_emmu_s32_fused_pipe_shim")
    (c-kont-substrate-emmu-s32-fp16-kv-2d-range
      (scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object unsigned-int32 unsigned-int32 float32 float32 scheme-object scheme-object)
      int32 "kont_substrate_emmu_s32_fp16_kv_2d_shim")
    (c-kont-substrate-emmu-int8-quantize-slab
      (scheme-object unsigned-int32 unsigned-int32 scheme-object scheme-object)
      int32 "kont_substrate_emmu_int8_quantize_slab_shim")
    (c-kont-substrate-emmu-s32-int8-i8mm-kv-2d-range
      (scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object unsigned-int32 unsigned-int32 float32 float32 scheme-object scheme-object)
      int32 "kont_substrate_emmu_s32_int8_i8mm_kv_2d_shim")
    (c-kont-substrate-emmu-q4-quantize-slab
      (scheme-object unsigned-int32 unsigned-int32 scheme-object scheme-object)
      int32 "kont_substrate_emmu_q4_quantize_slab_shim")
    (c-kont-substrate-emmu-s32-mixed-kv-2d-range
      (scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object unsigned-int32 unsigned-int32 float32 float32 scheme-object scheme-object)
      int32 "kont_substrate_emmu_s32_mixed_kv_2d_shim")
    (c-kont-substrate-emmu-migrate-block-tier
      (scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32)
      int32 "kont_substrate_emmu_migrate_block_tier_shim")
    (c-kont-substrate-emmu-merkle-seal-wave
      (scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object)
      int32 "kont_substrate_emmu_merkle_seal_wave_shim")
    (c-kont-substrate-emmu-spec-tree-verify-prefix
      (scheme-object scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object)
      int32 "kont_substrate_emmu_spec_tree_verify_shim")
    (c-kont-substrate-emmu-gdn-q8-quantize-state
      (scheme-object unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object)
      int32 "kont_substrate_emmu_gdn_q8_quantize_shim")
    (c-kont-substrate-emmu-gdn-q8-i8mm-spec-tree-range
      (scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object)
      int32 "kont_substrate_emmu_gdn_q8_spec_tree_shim")
    (c-kont-substrate-emmu-metal-ffn-is-available
      () int32 "kont_substrate_emmu_metal_ffn_is_available")
    (c-kont-substrate-emmu-metal-ffn-init-pool
      (unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object)
      int32 "kont_substrate_emmu_metal_ffn_init_shim")
    (c-kont-substrate-emmu-metal-ffn-submit-async
      (unsigned-int32 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32)
      int32 "kont_substrate_emmu_metal_ffn_submit_shim")
    (c-kont-substrate-emmu-metal-ffn-await
      (unsigned-int32 scheme-object unsigned-int32 unsigned-int32 unsigned-int32)
      int32 "kont_substrate_emmu_metal_ffn_await_shim")
    (c-kont-substrate-emmu-batched-tree-ext-caps
      () unsigned-int32 "kont_substrate_emmu_batched_tree_ext_caps")
    (c-kont-substrate-emmu-s32-8q-smmla-mixed-kv-range
      (scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object unsigned-int32 unsigned-int32 float32 float32 scheme-object scheme-object)
      int32 "kont_substrate_emmu_8q_gqa_shim")
    (c-kont-substrate-emmu-gdn-q8-i8mm-batched-req-range
      (scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object)
      int32 "kont_substrate_emmu_batched_gdn_shim")
    ;; Zero-fork C11 Kernel Process RSS & Host RAM Probe for FunFlow Watchdog
    (c-kont-substrate-process-rss-bytes    (int32) unsigned-int64 "kont_substrate_process_rss_bytes")
    (c-kont-substrate-host-total-ram-bytes ()      unsigned-int64 "kont_substrate_host_total_ram_bytes")
    ;; Isolated Live-Evolution Metal PSO Qualification & Pure-AST JIT Compiler Check
    (c-kont-metal-eval-reset-worker      ()                  void                "kont_metal_eval_reset_worker")
    (c-kont-metal-eval-is-healthy        ()                  int32               "kont_metal_eval_is_healthy")
    (c-kont-metal-eval-last-compile-us   ()                  unsigned-int64      "kont_metal_eval_last_compile_us")
    (c-kont-metal-eval-last-baseline-us  ()                  unsigned-int64      "kont_metal_eval_last_baseline_us")
    (c-kont-metal-eval-last-candidate-us ()                  unsigned-int64      "kont_metal_eval_last_candidate_us")
    (c-kont-metal-verify-msl-compiles
      (nonnull-char-string nonnull-char-string) int32 "kont_metal_verify_msl_compiles")
    (c-kont-metal-eval-rmsnorm-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_rmsnorm_candidate_0ulp")
    (c-kont-metal-eval-residual-rmsnorm-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_residual_rmsnorm_candidate_0ulp")
    (c-kont-metal-eval-head-rmsnorm-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_head_rmsnorm_candidate_0ulp")
    (c-kont-metal-eval-rmsnorm-fwht-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_rmsnorm_fwht_candidate_0ulp")
    (c-kont-metal-eval-residual-rmsnorm-fwht-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_residual_rmsnorm_fwht_candidate_0ulp")
    (c-kont-metal-eval-gdn-v-perm-fwht-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_gdn_v_perm_fwht_candidate_0ulp")
    (c-kont-metal-eval-sigmoid-gate-fwht-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_sigmoid_gate_fwht_candidate_0ulp")
    (c-kont-metal-eval-fwht-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_fwht_candidate_0ulp")
    (c-kont-metal-eval-q4-gemm-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_q4_gemm_candidate_0ulp")
    (c-kont-metal-eval-flash-gqa-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_flash_gqa_candidate_0ulp")
    (c-kont-metal-eval-q2t-gemm-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_q2t_gemm_candidate_0ulp")
    (c-kont-metal-eval-q2t-swiglu-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_q2t_swiglu_candidate_0ulp")
    (c-kont-metal-eval-ptq1-gemm-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_ptq1_gemm_candidate_0ulp")
    (c-kont-metal-eval-ptq1-swiglu-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_ptq1_swiglu_candidate_0ulp")
    (c-kont-metal-eval-ptq1-multi-candidate-0ulp
      (nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_ptq1_multi_candidate_0ulp")
    (c-kont-metal-eval-candidate-0ulp
      (nonnull-char-string nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_eval_candidate_0ulp")
    (c-kont-metal-promote-certified-pso
      (nonnull-char-string nonnull-char-string nonnull-char-string unsigned-int32 unsigned-int32) int32 "kont_metal_promote_certified_pso")
    (c-kont-metal-pso-generation         ()                  unsigned-int64      "kont_metal_pso_generation")
    (c-kont-metal-rollback-psos          ()                  void                "kont_metal_rollback_psos")
    (c-kont-metal-generated-shader-digest (nonnull-char-string) unsigned-int64   "kont_metal_generated_shader_digest")
    ;; ADR-0157 / REQ-IDWR-108 Domain #3 (`metal-objc-gpu`): 5 generic native Metal capability primitives
    (c-kont-mtl-cap-compile-pso          (nonnull-char-string nonnull-char-string) int32 "kont_mtl_cap_compile_pso")
    (c-kont-mtl-cap-buf-alloc            (unsigned-int64) int32 "kont_mtl_cap_buf_alloc")
    (c-kont-mtl-cap-buf-xfer             (int32 unsigned-int64 scheme-object unsigned-int64 int32) int32 "kont_mtl_cap_buf_xfer_shim")
    (c-kont-mtl-cap-cb-dispatch-batch    (scheme-object unsigned-int32 unsigned-int32) unsigned-int64 "kont_mtl_cap_cb_dispatch_batch_shim")
    (c-kont-mtl-cap-release              (int32 int32) int32 "kont_mtl_cap_release")))
