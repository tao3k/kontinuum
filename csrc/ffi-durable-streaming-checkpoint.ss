;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for ADR-0132:
;;;   Crash-Resumable Dual-Slot Cryptographically-Sealed Streaming Silicon
;;;   Checkpoints (`csrc/ffi-durable-streaming-checkpoint.ss`, isolated per Lever E).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-durable-streaming-checkpoint#"
  (headers "kont_emmu_durable_streaming_checkpoint.h" "<stdint.h>")
  (decls
    "static uint64_t kont_dsc_geometry_digest_shim(___SCMOBJ g32) { if ((size_t)___U32VECTORSIZE(g32) < 7u) return 0ull; const uint32_t *p = ___CAST(const uint32_t*, ___BODY_AS(g32, ___tU32VECTOR)); return kont_substrate_dsc_geometry_digest(p[0], p[1], p[2], p[3], p[4], p[5], p[6]); }"
    "static uint64_t kont_dsc_session_key_hash_shim(___SCMOBJ s8) { size_t n = (size_t)___U8VECTORSIZE(s8); if (n == 0u) return 0ull; return kont_substrate_dsc_session_key_hash(___CAST(const uint8_t*, ___BODY_AS(s8, ___tU8VECTOR)), (uint32_t)n); }"
    "static int32_t kont_dsc_seal_record_shim(___SCMOBJ p64, ___SCMOBJ out8) { if ((size_t)___U64VECTORSIZE(p64) < 12u || (size_t)___U8VECTORSIZE(out8) < 32u) return -1; return kont_substrate_dsc_seal_record(___CAST(const uint64_t*, ___BODY_AS(p64, ___tU64VECTOR)), ___CAST(uint8_t*, ___BODY_AS(out8, ___tU8VECTOR))); }"
    "static int32_t kont_dsc_verify_plan_shim(___SCMOBJ a64, ___SCMOBJ a8, ___SCMOBJ b64, ___SCMOBJ b8, ___SCMOBJ req64, ___SCMOBJ out64) { if ((size_t)___U64VECTORSIZE(a64) < 12u || (size_t)___U8VECTORSIZE(a8) < 32u || (size_t)___U64VECTORSIZE(b64) < 12u || (size_t)___U8VECTORSIZE(b8) < 32u || (size_t)___U64VECTORSIZE(req64) < 8u || (size_t)___U64VECTORSIZE(out64) < 16u) return -1; return kont_substrate_dsc_verify_and_plan_recovery(___CAST(const uint64_t*, ___BODY_AS(a64, ___tU64VECTOR)), ___CAST(const uint8_t*, ___BODY_AS(a8, ___tU8VECTOR)), ___CAST(const uint64_t*, ___BODY_AS(b64, ___tU64VECTOR)), ___CAST(const uint8_t*, ___BODY_AS(b8, ___tU8VECTOR)), ___CAST(const uint64_t*, ___BODY_AS(req64, ___tU64VECTOR)), ___CAST(uint64_t*, ___BODY_AS(out64, ___tU64VECTOR))); }"
    "static int32_t kont_dsc_check_rotation_shim(___SCMOBJ o64, ___SCMOBJ o8, ___SCMOBJ n64, uint32_t pres, uint32_t pok, ___SCMOBJ out32) { if ((size_t)___U64VECTORSIZE(o64) < 12u || (size_t)___U8VECTORSIZE(o8) < 32u || (size_t)___U64VECTORSIZE(n64) < 12u || (size_t)___U32VECTORSIZE(out32) < 4u) return -1; return kont_substrate_dsc_check_rotation(___CAST(const uint64_t*, ___BODY_AS(o64, ___tU64VECTOR)), ___CAST(const uint8_t*, ___BODY_AS(o8, ___tU8VECTOR)), ___CAST(const uint64_t*, ___BODY_AS(n64, ___tU64VECTOR)), pres, pok, ___CAST(uint32_t*, ___BODY_AS(out32, ___tU32VECTOR))); }")
  (fns
    (c-kont-dsc-caps                    () unsigned-int32 "kont_substrate_dsc_caps")
    (c-kont-dsc-geometry-digest         (scheme-object) unsigned-int64 "kont_dsc_geometry_digest_shim")
    (c-kont-dsc-session-key-hash        (scheme-object) unsigned-int64 "kont_dsc_session_key_hash_shim")
    (c-kont-dsc-seal-record             (scheme-object scheme-object) int32 "kont_dsc_seal_record_shim")
    (c-kont-dsc-verify-and-plan         (scheme-object scheme-object scheme-object scheme-object scheme-object scheme-object) int32 "kont_dsc_verify_plan_shim")
    (c-kont-dsc-check-rotation          (scheme-object scheme-object scheme-object unsigned-int32 unsigned-int32 scheme-object) int32 "kont_dsc_check_rotation_shim")))
