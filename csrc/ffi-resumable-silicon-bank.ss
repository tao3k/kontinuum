;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for ADR-0118:
;;;   Pressure-Resumable Resident Dual-Substrate Silicon Bank
;;;   (`csrc/ffi-resumable-silicon-bank.ss`, isolated per Lever E).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-resumable-silicon-bank#"
  (headers "kont_emmu_resumable_silicon_bank.h" "<stdint.h>")
  (decls
    "static int32_t kont_rsb_plan_wave_shim(___SCMOBJ in64, ___SCMOBJ in32, ___SCMOBJ out32) { if ((size_t)___U64VECTORSIZE(in64) < 4u || (size_t)___U32VECTORSIZE(in32) < 16u || (size_t)___U32VECTORSIZE(out32) < 10u) return -1; return kont_substrate_rsb_plan_wave(___CAST(const uint64_t*, ___BODY_AS(in64, ___tU64VECTOR)), ___CAST(const uint32_t*, ___BODY_AS(in32, ___tU32VECTOR)), ___CAST(uint32_t*, ___BODY_AS(out32, ___tU32VECTOR))); }"
    "static int32_t kont_rsb_plan_resume_shim(___SCMOBJ in64, ___SCMOBJ in32, ___SCMOBJ out32) { if ((size_t)___U64VECTORSIZE(in64) < 5u || (size_t)___U32VECTORSIZE(in32) < 16u || (size_t)___U32VECTORSIZE(out32) < 10u) return -1; return kont_substrate_rsb_plan_resume(___CAST(const uint64_t*, ___BODY_AS(in64, ___tU64VECTOR)), ___CAST(const uint32_t*, ___BODY_AS(in32, ___tU32VECTOR)), ___CAST(uint32_t*, ___BODY_AS(out32, ___tU32VECTOR))); }")
  (fns
    (c-kont-rsb-caps        () unsigned-int32 "kont_substrate_rsb_caps")
    (c-kont-rsb-plan-wave   (scheme-object scheme-object scheme-object) int32 "kont_rsb_plan_wave_shim")
    (c-kont-rsb-plan-resume (scheme-object scheme-object scheme-object) int32 "kont_rsb_plan_resume_shim")))
