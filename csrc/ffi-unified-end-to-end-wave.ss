;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for Unified End-to-End Whole-Layer Pipeline Fusion
;;; (`csrc/ffi-unified-end-to-end-wave.ss`, `ADR-0113`): isolated per Lever E.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-unified-end-to-end-wave#"
  (headers "kont_emmu_unified_e2e_bridge.h" "<stdint.h>")
  (decls
    "static uint64_t kont_e2e_open_shim(uint32_t v, uint32_t hd, uint32_t mr, uint32_t mc) { return (uint64_t)(uintptr_t)kont_substrate_e2e_head_open(v, hd, mr, mc); }"
    "static void kont_e2e_close_shim(uint64_t h) { kont_substrate_e2e_head_close((void*)(uintptr_t)h); }"
    "static int32_t kont_e2e_sparse_shim(uint64_t h, ___SCMOBJ y_f32, ___SCMOBJ doms_u32, ___SCMOBJ cands_u32, ___SCMOBJ cfg_u32_7, float cap, ___SCMOBJ t1_ids, ___SCMOBJ t1_s, ___SCMOBJ t2_s, ___SCMOBJ dmask_8, ___SCMOBJ f64_3, ___SCMOBJ u32_4) { if (!h || (size_t)___U32VECTORSIZE(cfg_u32_7) < 7u || (size_t)___U32VECTORSIZE(dmask_8) < 8u || (size_t)___F64VECTORSIZE(f64_3) < 3u || (size_t)___U32VECTORSIZE(u32_4) < 4u) return -1; const uint32_t *c = ___CAST(const uint32_t*, ___BODY_AS(cfg_u32_7, ___tU32VECTOR)); uint32_t nr = c[0], cc = c[3]; if (nr == 0u || (size_t)___U32VECTORSIZE(doms_u32) < (size_t)nr || (size_t)___U32VECTORSIZE(cands_u32) < (size_t)cc || (size_t)___U32VECTORSIZE(t1_ids) < (size_t)nr || (size_t)___F32VECTORSIZE(t1_s) < (size_t)nr || (size_t)___F32VECTORSIZE(t2_s) < (size_t)nr) return -1; return kont_substrate_e2e_project_tails_sparse((void*)(uintptr_t)h, ___CAST(const float*, ___BODY_AS(y_f32, ___tF32VECTOR)), ___CAST(const uint32_t*, ___BODY_AS(doms_u32, ___tU32VECTOR)), ___CAST(const uint32_t*, ___BODY_AS(cands_u32, ___tU32VECTOR)), c, cap, ___CAST(uint32_t*, ___BODY_AS(t1_ids, ___tU32VECTOR)), ___CAST(float*, ___BODY_AS(t1_s, ___tF32VECTOR)), ___CAST(float*, ___BODY_AS(t2_s, ___tF32VECTOR)), ___CAST(uint32_t*, ___BODY_AS(dmask_8, ___tU32VECTOR)), ___CAST(double*, ___BODY_AS(f64_3, ___tF64VECTOR)), ___CAST(uint32_t*, ___BODY_AS(u32_4, ___tU32VECTOR))); }"
    "static int32_t kont_e2e_dense_shim(uint64_t h, ___SCMOBJ x_f32, uint32_t n_rows, uint32_t k_top, float cap, ___SCMOBJ t1_ids, ___SCMOBJ t1_s, ___SCMOBJ f64_2) { if (!h || n_rows == 0u || (size_t)___U32VECTORSIZE(t1_ids) < (size_t)n_rows || (size_t)___F32VECTORSIZE(t1_s) < (size_t)n_rows || (size_t)___F64VECTORSIZE(f64_2) < 2u) return -1; return kont_substrate_e2e_project_dense_ref((void*)(uintptr_t)h, ___CAST(const float*, ___BODY_AS(x_f32, ___tF32VECTOR)), n_rows, k_top, cap, ___CAST(uint32_t*, ___BODY_AS(t1_ids, ___tU32VECTOR)), ___CAST(float*, ___BODY_AS(t1_s, ___tF32VECTOR)), ___CAST(double*, ___BODY_AS(f64_2, ___tF64VECTOR))); }"
    "static int32_t kont_e2e_merge_shim(___SCMOBJ f_ids, ___SCMOBJ f_s, ___SCMOBJ v_ids, ___SCMOBJ v_s, ___SCMOBJ dmask_8, uint32_t nr, ___SCMOBJ o_ids, ___SCMOBJ o_s, ___SCMOBJ u32_1) { if (nr == 0u || (size_t)___U32VECTORSIZE(dmask_8) < 8u || (size_t)___U32VECTORSIZE(u32_1) < 1u || (size_t)___U32VECTORSIZE(f_ids) < (size_t)nr || (size_t)___F32VECTORSIZE(f_s) < (size_t)nr || (size_t)___U32VECTORSIZE(v_ids) < (size_t)nr || (size_t)___F32VECTORSIZE(v_s) < (size_t)nr || (size_t)___U32VECTORSIZE(o_ids) < (size_t)nr || (size_t)___F32VECTORSIZE(o_s) < (size_t)nr) return -1; return kont_substrate_e2e_merge_cegar(___CAST(const uint32_t*, ___BODY_AS(f_ids, ___tU32VECTOR)), ___CAST(const float*, ___BODY_AS(f_s, ___tF32VECTOR)), ___CAST(const uint32_t*, ___BODY_AS(v_ids, ___tU32VECTOR)), ___CAST(const float*, ___BODY_AS(v_s, ___tF32VECTOR)), ___CAST(const uint32_t*, ___BODY_AS(dmask_8, ___tU32VECTOR)), nr, ___CAST(uint32_t*, ___BODY_AS(o_ids, ___tU32VECTOR)), ___CAST(float*, ___BODY_AS(o_s, ___tF32VECTOR)), ___CAST(uint32_t*, ___BODY_AS(u32_1, ___tU32VECTOR))); }")
  (fns
    (c-kont-e2e-caps          () unsigned-int32 "kont_substrate_e2e_caps")
    (c-kont-e2e-head-open     (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) unsigned-int64 "kont_e2e_open_shim")
    (c-kont-e2e-head-close    (unsigned-int64) void "kont_e2e_close_shim")
    (c-kont-e2e-proj-sparse   (unsigned-int64 scheme-object scheme-object scheme-object scheme-object float32 scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object) int32 "kont_e2e_sparse_shim")
    (c-kont-e2e-proj-dense    (unsigned-int64 scheme-object unsigned-int32 unsigned-int32 float32 scheme-object scheme-object scheme-object) int32 "kont_e2e_dense_shim")
    (c-kont-e2e-merge-cegar   (scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int32 scheme-object scheme-object scheme-object) int32 "kont_e2e_merge_shim")))
