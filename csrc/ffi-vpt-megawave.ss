;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for Live Metal 3 VPT Mega-Wave Bridge
;;; (`csrc/ffi-vpt-megawave.ss`, `ADR-0110` x `REQ-EMMU-62..67`):
;;;   Isolated per Lever E so VPT Mega-Wave edits rebuild ONLY VPT Mega-Wave
;;;   modules while keeping `csrc/ffi-platform.ss` untouched and `< 800L`.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-vpt-megawave#"
  (headers "kont_emmu_vpt_megawave_bridge.h" "<stdint.h>")
  (decls
    "static uint64_t kont_vpt_mw_open_shim(uint32_t nl, uint32_t ne, uint32_t hd, uint32_t sf, uint32_t shf, uint32_t mb, uint32_t tk, uint32_t rmb, uint32_t hmb) { void *h = kont_substrate_vpt_megawave_open(nl, ne, hd, sf, shf, mb, tk, rmb, hmb); return (uint64_t)(uintptr_t)h; }"
    "static void kont_vpt_mw_close_shim(uint64_t h) { kont_substrate_vpt_megawave_close((void*)(uintptr_t)h); }"
    "static uint64_t kont_vpt_mw_wbytes_shim(uint64_t h) { return kont_substrate_vpt_megawave_weight_bytes((void*)(uintptr_t)h); }"
    "static int32_t kont_vpt_mw_submit_shim(uint64_t h, ___SCMOBJ x_f32, ___SCMOBJ toks_u32, ___SCMOBJ doms_u32, ___SCMOBJ pols_u64, ___SCMOBJ spine_u32, ___SCMOBJ surp_f32, ___SCMOBJ cfg_u32_13, uint64_t epoch, ___SCMOBJ out_st4) { if (!h || (size_t)___U32VECTORSIZE(cfg_u32_13) < 13u || (size_t)___U32VECTORSIZE(out_st4) < 4u) return 0; const uint32_t *c = ___CAST(const uint32_t*, ___BODY_AS(cfg_u32_13, ___tU32VECTOR)); uint64_t bl = (uint64_t)c[1] * (uint64_t)c[2]; uint32_t hd = kont_substrate_vpt_megawave_hidden_dim((void*)(uintptr_t)h); if (bl == 0ULL || hd == 0u || (size_t)___F32VECTORSIZE(x_f32) < (size_t)(bl * (uint64_t)hd)) return 0; const uint32_t *tp = ((size_t)___U32VECTORSIZE(toks_u32) >= (size_t)bl) ? ___CAST(const uint32_t*, ___BODY_AS(toks_u32, ___tU32VECTOR)) : NULL; const uint32_t *dp = ((size_t)___U32VECTORSIZE(doms_u32) >= (size_t)c[1]) ? ___CAST(const uint32_t*, ___BODY_AS(doms_u32, ___tU32VECTOR)) : NULL; const uint64_t *pp = ((size_t)___U64VECTORSIZE(pols_u64) >= (size_t)c[1]) ? ___CAST(const uint64_t*, ___BODY_AS(pols_u64, ___tU64VECTOR)) : NULL; uint32_t sw = (uint32_t)___U32VECTORSIZE(spine_u32); const uint32_t *sp = (sw > 0u) ? ___CAST(const uint32_t*, ___BODY_AS(spine_u32, ___tU32VECTOR)) : NULL; const float *srp = ((size_t)___F32VECTORSIZE(surp_f32) >= (size_t)bl) ? ___CAST(const float*, ___BODY_AS(surp_f32, ___tF32VECTOR)) : NULL; return kont_substrate_vpt_megawave_submit_async((void*)(uintptr_t)h, ___CAST(const float*, ___BODY_AS(x_f32, ___tF32VECTOR)), tp, dp, pp, sp, sw, srp, c, epoch, ___CAST(uint32_t*, ___BODY_AS(out_st4, ___tU32VECTOR))); }"
    "static int32_t kont_vpt_mw_await_shim(uint64_t h, uint32_t slot, uint32_t dom, ___SCMOBJ y_f32, ___SCMOBJ m_f64_2, ___SCMOBJ cnt_u32_5) { if (!h || (size_t)___F64VECTORSIZE(m_f64_2) < 2u || (size_t)___U32VECTORSIZE(cnt_u32_5) < 5u) return 0; uint32_t hd = kont_substrate_vpt_megawave_hidden_dim((void*)(uintptr_t)h); uint32_t bl = kont_substrate_vpt_megawave_slot_b_logical((void*)(uintptr_t)h, slot); if (hd == 0u || bl == 0u || (size_t)___F32VECTORSIZE(y_f32) < (size_t)((uint64_t)bl * (uint64_t)hd)) return 0; return kont_substrate_vpt_megawave_await((void*)(uintptr_t)h, slot, dom, ___CAST(float*, ___BODY_AS(y_f32, ___tF32VECTOR)), ___CAST(double*, ___BODY_AS(m_f64_2, ___tF64VECTOR)), ___CAST(uint32_t*, ___BODY_AS(cnt_u32_5, ___tU32VECTOR))); }"
    "static int32_t kont_vpt_mw_exfold_shim(uint64_t h, uint32_t slot, uint32_t ls, uint32_t lc, uint32_t mpin, uint64_t eb, uint64_t sb, uint64_t st, uint32_t mcos, ___SCMOBJ ms_f64_1) { if ((size_t)___F64VECTORSIZE(ms_f64_1) < 1u) return 0; return kont_substrate_vpt_megawave_refresh_online_exfold((void*)(uintptr_t)h, slot, ls, lc, mpin, eb, sb, st, mcos, ___CAST(double*, ___BODY_AS(ms_f64_1, ___tF64VECTOR))); }")
  (fns
    (c-kont-vpt-megawave-caps           () unsigned-int32 "kont_substrate_vpt_megawave_caps")
    (c-kont-vpt-megawave-open           (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) unsigned-int64 "kont_vpt_mw_open_shim")
    (c-kont-vpt-megawave-close          (unsigned-int64) void "kont_vpt_mw_close_shim")
    (c-kont-vpt-megawave-weight-bytes   (unsigned-int64) unsigned-int64 "kont_vpt_mw_wbytes_shim")
    (c-kont-vpt-megawave-submit-async   (unsigned-int64 scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object unsigned-int64 scheme-object) int32 "kont_vpt_mw_submit_shim")
    (c-kont-vpt-megawave-await          (unsigned-int64 unsigned-int32 unsigned-int32 scheme-object scheme-object scheme-object) int32 "kont_vpt_mw_await_shim")
    (c-kont-vpt-megawave-refresh-exfold (unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int32 scheme-object) int32 "kont_vpt_mw_exfold_shim")))
