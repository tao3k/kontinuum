;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for ADR-0119:
;;;   Live Streaming Pressure-Resumable Byte-Governed Dual-Substrate Silicon Fabric
;;;   (`csrc/ffi-streaming-silicon-fabric.ss`, isolated per Lever E).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-streaming-silicon-fabric#"
  (headers "kont_emmu_streaming_silicon_fabric.h" "<stdint.h>")
  (decls
    "static uint64_t kont_ssf_estimate_slot_bytes_shim(___SCMOBJ geom32) { if ((size_t)___U32VECTORSIZE(geom32) < 8u) return 0ull; return kont_substrate_ssf_estimate_slot_bytes(___CAST(const uint32_t*, ___BODY_AS(geom32, ___tU32VECTOR))); }"
    "static int32_t kont_ssf_plan_start_shim(___SCMOBJ in64, ___SCMOBJ in32, ___SCMOBJ out32, ___SCMOBJ out64) { if ((size_t)___U64VECTORSIZE(in64) < 8u || (size_t)___U32VECTORSIZE(in32) < 20u || (size_t)___U32VECTORSIZE(out32) < 16u || (size_t)___U64VECTORSIZE(out64) < 4u) return -1; return kont_substrate_ssf_plan_start(___CAST(const uint64_t*, ___BODY_AS(in64, ___tU64VECTOR)), ___CAST(const uint32_t*, ___BODY_AS(in32, ___tU32VECTOR)), ___CAST(uint32_t*, ___BODY_AS(out32, ___tU32VECTOR)), ___CAST(uint64_t*, ___BODY_AS(out64, ___tU64VECTOR))); }"
    "static int32_t kont_ssf_plan_resume_shim(___SCMOBJ in64, ___SCMOBJ in32, ___SCMOBJ out32, ___SCMOBJ out64) { if ((size_t)___U64VECTORSIZE(in64) < 12u || (size_t)___U32VECTORSIZE(in32) < 20u || (size_t)___U32VECTORSIZE(out32) < 16u || (size_t)___U64VECTORSIZE(out64) < 4u) return -1; return kont_substrate_ssf_plan_resume(___CAST(const uint64_t*, ___BODY_AS(in64, ___tU64VECTOR)), ___CAST(const uint32_t*, ___BODY_AS(in32, ___tU32VECTOR)), ___CAST(uint32_t*, ___BODY_AS(out32, ___tU32VECTOR)), ___CAST(uint64_t*, ___BODY_AS(out64, ___tU64VECTOR))); }")
  (fns
    (c-kont-ssf-caps                () unsigned-int32 "kont_substrate_ssf_caps")
    (c-kont-ssf-estimate-slot-bytes (scheme-object) unsigned-int64 "kont_ssf_estimate_slot_bytes_shim")
    (c-kont-ssf-plan-start          (scheme-object scheme-object scheme-object scheme-object) int32 "kont_ssf_plan_start_shim")
    (c-kont-ssf-plan-resume         (scheme-object scheme-object scheme-object scheme-object) int32 "kont_ssf_plan_resume_shim")))
