;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for ADR-0136:
;;;   EMMU Tamper-Evident FIPS 180-4 SHA-256 Hash-Chained Operational Audit
;;;   Trail & Async-Signal-Safe POSIX SIGHUP Zero-Downtime Policy Hot-Reload
;;;   (isolated per Lever E).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-audit-chain-policy-reload#"
  (headers "kont_emmu_audit_chain_policy_reload.h" "<stdint.h>")
  (decls
    "static int kont_acpr_sha256_shim(___SCMOBJ in_buf, ___SCMOBJ out_buf) { return kont_acpr_sha256_bytes_ffi(___CAST(const uint8_t*, ___BODY_AS(in_buf, ___tU8VECTOR)), (size_t)___U8VECTORSIZE(in_buf), ___CAST(uint8_t*, ___BODY_AS(out_buf, ___tU8VECTOR)), (size_t)___U8VECTORSIZE(out_buf)); }"
    "static int kont_acpr_compute_hash_shim(___SCMOBJ prev_buf, uint64_t seq, uint64_t epoch, uint32_t tenant, uint32_t kind, uint32_t hstat, ___SCMOBJ pdig_buf, ___SCMOBJ out_buf) { return kont_acpr_compute_entry_hash_ffi(___CAST(const uint8_t*, ___BODY_AS(prev_buf, ___tU8VECTOR)), (size_t)___U8VECTORSIZE(prev_buf), seq, epoch, tenant, kind, hstat, ___CAST(const uint8_t*, ___BODY_AS(pdig_buf, ___tU8VECTOR)), (size_t)___U8VECTORSIZE(pdig_buf), ___CAST(uint8_t*, ___BODY_AS(out_buf, ___tU8VECTOR)), (size_t)___U8VECTORSIZE(out_buf)); }"
    "static int kont_acpr_verify_link_shim(uint64_t exp_seq, ___SCMOBJ exp_prev, uint64_t ent_seq, ___SCMOBJ ent_prev, uint64_t epoch, uint32_t tenant, uint32_t kind, uint32_t hstat, ___SCMOBJ pdig_buf, ___SCMOBJ claimed_buf, ___SCMOBJ out_buf) { return kont_acpr_verify_chain_link_ffi(exp_seq, ___CAST(const uint8_t*, ___BODY_AS(exp_prev, ___tU8VECTOR)), (size_t)___U8VECTORSIZE(exp_prev), ent_seq, ___CAST(const uint8_t*, ___BODY_AS(ent_prev, ___tU8VECTOR)), (size_t)___U8VECTORSIZE(ent_prev), epoch, tenant, kind, hstat, ___CAST(const uint8_t*, ___BODY_AS(pdig_buf, ___tU8VECTOR)), (size_t)___U8VECTORSIZE(pdig_buf), ___CAST(const uint8_t*, ___BODY_AS(claimed_buf, ___tU8VECTOR)), (size_t)___U8VECTORSIZE(claimed_buf), ___CAST(uint8_t*, ___BODY_AS(out_buf, ___tU8VECTOR)), (size_t)___U8VECTORSIZE(out_buf)); }"
    "static int kont_acpr_plan_rot_shim(uint64_t cur_b, uint64_t ent_b, uint64_t max_b, uint64_t cur_rot, ___SCMOBJ out_buf) { return kont_acpr_plan_audit_rotation_ffi(cur_b, ent_b, max_b, cur_rot, ___CAST(uint8_t*, ___BODY_AS(out_buf, ___tU8VECTOR)), (size_t)___U8VECTORSIZE(out_buf)); }"
    "static int kont_acpr_val_reload_shim(uint64_t ce, uint64_t ne, uint64_t cs, uint64_t cb, uint64_t ct, uint64_t ca, uint64_t ns, uint64_t nb, uint64_t nt, uint64_t na, ___SCMOBJ out_buf) { return kont_acpr_validate_policy_reload_ffi(ce, ne, cs, cb, ct, ca, ns, nb, nt, na, ___CAST(uint8_t*, ___BODY_AS(out_buf, ___tU8VECTOR)), (size_t)___U8VECTORSIZE(out_buf)); }"
    "static int kont_acpr_sighup_cls_shim(uint64_t prev_seen, uint64_t cur_cnt, ___SCMOBJ out_buf) { return kont_acpr_classify_sighup_latch_ffi(prev_seen, cur_cnt, ___CAST(uint8_t*, ___BODY_AS(out_buf, ___tU8VECTOR)), (size_t)___U8VECTORSIZE(out_buf)); }")
  (fns
    (c-kont-acpr-caps                   () unsigned-int32 "kont_acpr_caps")
    (c-kont-acpr-install-sighup         () int32 "kont_acpr_install_sighup_handler")
    (c-kont-acpr-restore-sighup         () int32 "kont_acpr_restore_sighup_handler")
    (c-kont-acpr-poll-sighup-count      () unsigned-int64 "kont_acpr_poll_sighup_count")
    (c-kont-acpr-reset-sighup-count     () void "kont_acpr_reset_sighup_count")
    (c-kont-acpr-raise-sighup-self      () int32 "kont_acpr_raise_sighup_self")
    (c-kont-acpr-sha256-bytes           (scheme-object scheme-object) int32 "kont_acpr_sha256_shim")
    (c-kont-acpr-compute-entry-hash     (scheme-object unsigned-int64 unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object) int32 "kont_acpr_compute_hash_shim")
    (c-kont-acpr-verify-chain-link      (unsigned-int64 scheme-object unsigned-int64 scheme-object unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object scheme-object) int32 "kont_acpr_verify_link_shim")
    (c-kont-acpr-plan-audit-rotation    (unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 scheme-object) int32 "kont_acpr_plan_rot_shim")
    (c-kont-acpr-validate-policy-reload (unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 scheme-object) int32 "kont_acpr_val_reload_shim")
    (c-kont-acpr-classify-sighup-latch  (unsigned-int64 unsigned-int64 scheme-object) int32 "kont_acpr_sighup_cls_shim")))
