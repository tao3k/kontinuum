;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for Context-Governed Active-Shared &
;;; Spine-Pure Mega-Wave Engine + Live Native Mach UMA Headroom Probe
;;; (`csrc/ffi-ctx-governed-wave.ss`, isolated per Lever E).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-ctx-governed-wave#"
  (headers "kont_emmu_ctx_governed_wave_bridge.h" "<stdint.h>")
  (decls
    "static int32_t kont_probe_uma_shim(___SCMOBJ out_u32_3) { if ((size_t)___U32VECTORSIZE(out_u32_3) < 3u) return -1; return kont_substrate_probe_uma_headroom(___CAST(uint32_t*, ___BODY_AS(out_u32_3, ___tU32VECTOR))); }"
    "static int32_t kont_czw_exec_governed_shim(uint64_t h, ___SCMOBJ x_f32, ___SCMOBJ toks_u32, ___SCMOBJ doms_u32, ___SCMOBJ pols_u64, ___SCMOBJ spine_u32, ___SCMOBJ surp_f32, ___SCMOBJ cfg_u32_34, uint64_t ep, ___SCMOBJ y_f32, ___SCMOBJ f64_4, ___SCMOBJ u32_15) { if (!h || (size_t)___U32VECTORSIZE(cfg_u32_34) < 34u || (size_t)___F64VECTORSIZE(f64_4) < 4u || (size_t)___U32VECTORSIZE(u32_15) < 15u) return -1; const uint32_t *c = ___CAST(const uint32_t*, ___BODY_AS(cfg_u32_34, ___tU32VECTOR)); uint64_t bl = (uint64_t)c[2] * (uint64_t)c[3]; uint32_t hd = kont_substrate_czw_hidden_dim((void*)(uintptr_t)h); if (bl == 0ULL || hd == 0u || (size_t)___F32VECTORSIZE(x_f32) < (size_t)(bl * (uint64_t)hd) || (size_t)___F32VECTORSIZE(y_f32) < (size_t)(bl * (uint64_t)hd)) return -1; const uint32_t *tp = ((size_t)___U32VECTORSIZE(toks_u32) >= (size_t)bl) ? ___CAST(const uint32_t*, ___BODY_AS(toks_u32, ___tU32VECTOR)) : NULL; const uint32_t *dp = ((size_t)___U32VECTORSIZE(doms_u32) >= (size_t)c[2]) ? ___CAST(const uint32_t*, ___BODY_AS(doms_u32, ___tU32VECTOR)) : NULL; const uint64_t *pp = ((size_t)___U64VECTORSIZE(pols_u64) >= (size_t)c[2]) ? ___CAST(const uint64_t*, ___BODY_AS(pols_u64, ___tU64VECTOR)) : NULL; uint32_t sw = (uint32_t)___U32VECTORSIZE(spine_u32); const uint32_t *sp = (sw > 0u) ? ___CAST(const uint32_t*, ___BODY_AS(spine_u32, ___tU32VECTOR)) : NULL; const float *srp = ((size_t)___F32VECTORSIZE(surp_f32) >= (size_t)bl) ? ___CAST(const float*, ___BODY_AS(surp_f32, ___tF32VECTOR)) : NULL; return kont_substrate_czw_execute_ring_governed((void*)(uintptr_t)h, ___CAST(const float*, ___BODY_AS(x_f32, ___tF32VECTOR)), tp, dp, pp, sp, sw, srp, c, ep, ___CAST(float*, ___BODY_AS(y_f32, ___tF32VECTOR)), ___CAST(double*, ___BODY_AS(f64_4, ___tF64VECTOR)), ___CAST(uint32_t*, ___BODY_AS(u32_15, ___tU32VECTOR))); }")
  (fns
    (c-kont-cgw-caps                    () unsigned-int32 "kont_substrate_cgw_caps")
    (c-kont-probe-uma-headroom          (scheme-object) int32 "kont_probe_uma_shim")
    (c-kont-czw-execute-ring-governed   (unsigned-int64 scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int64 scheme-object scheme-object scheme-object) int32 "kont_czw_exec_governed_shim")))
