;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for Tiered Q4_K/Q2_EMMU Pyramidal Mega-Wave Ring
;;; (`csrc/ffi-tiered-pyramid-ring.ss`, `ADR-0111` x `REQ-EMMU-68..71`):
;;;   Isolated per Lever E so edits rebuild ONLY tiered-pyramid-ring modules.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-tiered-pyramid-ring#"
  (headers "kont_emmu_tiered_pyramid_ring_bridge.h" "<stdint.h>")
  (decls
    "static uint64_t kont_tpr_open_shim(uint32_t nl, uint32_t ne, uint32_t hd, uint32_t sf, uint32_t shf, uint32_t mb, uint32_t tk, uint32_t nb, uint32_t rmb, uint32_t hmb) { return (uint64_t)(uintptr_t)kont_substrate_tpr_open(nl, ne, hd, sf, shf, mb, tk, nb, rmb, hmb); }"
    "static void kont_tpr_close_shim(uint64_t h) { kont_substrate_tpr_close((void*)(uintptr_t)h); }"
    "static int32_t kont_tpr_requant_shim(uint64_t h, uint32_t nhot, ___SCMOBJ f64_2, ___SCMOBJ u64_2) { if (!h || (size_t)___F64VECTORSIZE(f64_2) < 2u || (size_t)___U64VECTORSIZE(u64_2) < 2u) return 0; return kont_substrate_tpr_requant_cold_to_q2((void*)(uintptr_t)h, nhot, ___CAST(double*, ___BODY_AS(f64_2, ___tF64VECTOR)), ___CAST(uint64_t*, ___BODY_AS(u64_2, ___tU64VECTOR))); }"
    "static int32_t kont_tpr_restore_shim(uint64_t h) { return kont_substrate_tpr_restore_full_q4k((void*)(uintptr_t)h); }"
    "static int32_t kont_tpr_exec_shim(uint64_t h, ___SCMOBJ x_f32, ___SCMOBJ toks_u32, ___SCMOBJ doms_u32, ___SCMOBJ pols_u64, ___SCMOBJ spine_u32, ___SCMOBJ surp_f32, ___SCMOBJ cfg_u32_18, uint64_t ep, ___SCMOBJ y_f32, ___SCMOBJ f64_3, ___SCMOBJ u32_6) { if (!h || (size_t)___U32VECTORSIZE(cfg_u32_18) < 18u || (size_t)___F64VECTORSIZE(f64_3) < 3u || (size_t)___U32VECTORSIZE(u32_6) < 6u) return 0; const uint32_t *c = ___CAST(const uint32_t*, ___BODY_AS(cfg_u32_18, ___tU32VECTOR)); uint64_t bl = (uint64_t)c[2] * (uint64_t)c[3]; uint32_t hd = kont_substrate_tpr_hidden_dim((void*)(uintptr_t)h); if (bl == 0ULL || hd == 0u || (size_t)___F32VECTORSIZE(x_f32) < (size_t)(bl * (uint64_t)hd) || (size_t)___F32VECTORSIZE(y_f32) < (size_t)(bl * (uint64_t)hd)) return 0; const uint32_t *tp = ((size_t)___U32VECTORSIZE(toks_u32) >= (size_t)bl) ? ___CAST(const uint32_t*, ___BODY_AS(toks_u32, ___tU32VECTOR)) : NULL; const uint32_t *dp = ((size_t)___U32VECTORSIZE(doms_u32) >= (size_t)c[2]) ? ___CAST(const uint32_t*, ___BODY_AS(doms_u32, ___tU32VECTOR)) : NULL; const uint64_t *pp = ((size_t)___U64VECTORSIZE(pols_u64) >= (size_t)c[2]) ? ___CAST(const uint64_t*, ___BODY_AS(pols_u64, ___tU64VECTOR)) : NULL; uint32_t sw = (uint32_t)___U32VECTORSIZE(spine_u32); const uint32_t *sp = (sw > 0u) ? ___CAST(const uint32_t*, ___BODY_AS(spine_u32, ___tU32VECTOR)) : NULL; const float *srp = ((size_t)___F32VECTORSIZE(surp_f32) >= (size_t)bl) ? ___CAST(const float*, ___BODY_AS(surp_f32, ___tF32VECTOR)) : NULL; return kont_substrate_tpr_execute_ring((void*)(uintptr_t)h, ___CAST(const float*, ___BODY_AS(x_f32, ___tF32VECTOR)), tp, dp, pp, sp, sw, srp, c, ep, ___CAST(float*, ___BODY_AS(y_f32, ___tF32VECTOR)), ___CAST(double*, ___BODY_AS(f64_3, ___tF64VECTOR)), ___CAST(uint32_t*, ___BODY_AS(u32_6, ___tU32VECTOR))); }")
  (fns
    (c-kont-tpr-caps          () unsigned-int32 "kont_substrate_tpr_caps")
    (c-kont-tpr-open          (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) unsigned-int64 "kont_tpr_open_shim")
    (c-kont-tpr-close         (unsigned-int64) void "kont_tpr_close_shim")
    (c-kont-tpr-requant-q2    (unsigned-int64 unsigned-int32 scheme-object scheme-object) int32 "kont_tpr_requant_shim")
    (c-kont-tpr-restore-q4k   (unsigned-int64) int32 "kont_tpr_restore_shim")
    (c-kont-tpr-execute-ring  (unsigned-int64 scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int64 scheme-object scheme-object scheme-object) int32 "kont_tpr_exec_shim")))
