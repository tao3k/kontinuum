;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for Escape-Velocity x Autonomous Cold-Tail
;;; VPT Residency x Anti-Trap Causal Firewall Closed-Loop Mega-Wave Engine
;;; (`csrc/ffi-escape-residency-wave.ss`, isolated per Lever E).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-escape-residency-wave#"
  (headers "kont_emmu_escape_residency_bridge.h" "<stdint.h>")
  (decls
    "static uint32_t kont_erw_is_q2_shim(uint64_t h) { return h ? kont_substrate_czw_is_q2_active((const void*)(uintptr_t)h) : 0u; }"
    "static uint32_t kont_erw_exp_cnt_shim(uint64_t h) { return h ? kont_substrate_czw_expert_count((const void*)(uintptr_t)h) : 0u; }"
    "static int32_t kont_erw_exec_shim(uint64_t h, ___SCMOBJ x_f32, ___SCMOBJ toks_u32, ___SCMOBJ doms_u32, ___SCMOBJ pols_u64, ___SCMOBJ spine_u32, ___SCMOBJ surp_f32, ___SCMOBJ cfg_u32_34, ___SCMOBJ erw_u32_16, uint64_t ep, ___SCMOBJ y_f32, ___SCMOBJ f64_8, ___SCMOBJ u32_20) { if (!h || (size_t)___U32VECTORSIZE(cfg_u32_34) < 34u || (size_t)___U32VECTORSIZE(erw_u32_16) < 16u || (size_t)___F64VECTORSIZE(f64_8) < 8u || (size_t)___U32VECTORSIZE(u32_20) < 20u) return -1; const uint32_t *c = ___CAST(const uint32_t*, ___BODY_AS(cfg_u32_34, ___tU32VECTOR)); const uint32_t *ew = ___CAST(const uint32_t*, ___BODY_AS(erw_u32_16, ___tU32VECTOR)); uint64_t bl = (uint64_t)c[2] * (uint64_t)c[3]; uint32_t hd = kont_substrate_czw_hidden_dim((void*)(uintptr_t)h); if (bl == 0ULL || hd == 0u || (size_t)___F32VECTORSIZE(x_f32) < (size_t)(bl * (uint64_t)hd) || (size_t)___F32VECTORSIZE(y_f32) < (size_t)(bl * (uint64_t)hd)) return -1; const uint32_t *tp = ((size_t)___U32VECTORSIZE(toks_u32) >= (size_t)bl) ? ___CAST(const uint32_t*, ___BODY_AS(toks_u32, ___tU32VECTOR)) : NULL; const uint32_t *dp = ((size_t)___U32VECTORSIZE(doms_u32) >= (size_t)c[2]) ? ___CAST(const uint32_t*, ___BODY_AS(doms_u32, ___tU32VECTOR)) : NULL; const uint64_t *pp = ((size_t)___U64VECTORSIZE(pols_u64) >= (size_t)c[2]) ? ___CAST(const uint64_t*, ___BODY_AS(pols_u64, ___tU64VECTOR)) : NULL; uint32_t sw = (uint32_t)___U32VECTORSIZE(spine_u32); const uint32_t *sp = (sw > 0u) ? ___CAST(const uint32_t*, ___BODY_AS(spine_u32, ___tU32VECTOR)) : NULL; const float *srp = ((size_t)___F32VECTORSIZE(surp_f32) >= (size_t)bl) ? ___CAST(const float*, ___BODY_AS(surp_f32, ___tF32VECTOR)) : NULL; return kont_substrate_erw_execute_closed_loop((void*)(uintptr_t)h, ___CAST(const float*, ___BODY_AS(x_f32, ___tF32VECTOR)), tp, dp, pp, sp, sw, srp, c, ew, ep, ___CAST(float*, ___BODY_AS(y_f32, ___tF32VECTOR)), ___CAST(double*, ___BODY_AS(f64_8, ___tF64VECTOR)), ___CAST(uint32_t*, ___BODY_AS(u32_20, ___tU32VECTOR))); }")
  (fns
    (c-kont-erw-caps                () unsigned-int32 "kont_substrate_erw_caps")
    (c-kont-erw-engine-q2-active    (unsigned-int64) unsigned-int32 "kont_erw_is_q2_shim")
    (c-kont-erw-engine-expert-count (unsigned-int64) unsigned-int32 "kont_erw_exp_cnt_shim")
    (c-kont-erw-execute-closed-loop (unsigned-int64 scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int64 scheme-object scheme-object scheme-object) int32 "kont_erw_exec_shim")))
