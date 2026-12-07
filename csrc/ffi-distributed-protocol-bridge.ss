;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for ADR-0139:
;;;   EMMU Unified Distributed json-proto Protocol Bridge, Cluster Cache-Affinity
;;;   Probe & Cloud Control-Plane Convergence (isolated per Lever E).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-distributed-protocol-bridge#"
  (headers "kont_emmu_distributed_protocol_bridge.h" "<stdint.h>")
  (decls
    "static int kont_dpb_eval_aff_shim(___SCMOBJ in12, ___SCMOBJ out6) { if ((size_t)___U64VECTORSIZE(in12) < 12u || (size_t)___U64VECTORSIZE(out6) < 6u) return -1; return kont_dpb_ffi_evaluate_affinity_probe(___CAST(const uint64_t*, ___BODY_AS(in12, ___tU64VECTOR)), ___CAST(uint64_t*, ___BODY_AS(out6, ___tU64VECTOR))); }"
    "static int kont_dpb_neg_shim(___SCMOBJ in8, ___SCMOBJ out5) { if ((size_t)___U64VECTORSIZE(in8) < 8u || (size_t)___U64VECTORSIZE(out5) < 5u) return -1; return kont_dpb_ffi_negotiate_protocol(___CAST(const uint64_t*, ___BODY_AS(in8, ___tU64VECTOR)), ___CAST(uint64_t*, ___BODY_AS(out5, ___tU64VECTOR))); }"
    "static int kont_dpb_ext_shim(___SCMOBJ in6, ___SCMOBJ out3) { if ((size_t)___U64VECTORSIZE(in6) < 6u || (size_t)___U64VECTORSIZE(out3) < 3u) return -1; return kont_dpb_ffi_validate_extension_load(___CAST(const uint64_t*, ___BODY_AS(in6, ___tU64VECTOR)), ___CAST(uint64_t*, ___BODY_AS(out3, ___tU64VECTOR))); }"
    "static int kont_dpb_fp_shim(uint32_t tenant_domain, uint64_t ckpt_epoch, uint64_t policy_epoch, ___SCMOBJ sid_u8, ___SCMOBJ out_u8) { size_t sid_len = (size_t)___U8VECTORSIZE(sid_u8); size_t out_len = (size_t)___U8VECTORSIZE(out_u8); return kont_dpb_ffi_cluster_fingerprint(tenant_domain, ckpt_epoch, policy_epoch, sid_len > 0u ? ___CAST(const uint8_t*, ___BODY_AS(sid_u8, ___tU8VECTOR)) : NULL, sid_len, ___CAST(uint8_t*, ___BODY_AS(out_u8, ___tU8VECTOR)), out_len); }")
  (fns
    (c-kont-dpb-cap-mask                 () int32 "kont_dpb_ffi_cap_mask")
    (c-kont-dpb-evaluate-affinity-probe  (scheme-object scheme-object) int32 "kont_dpb_eval_aff_shim")
    (c-kont-dpb-negotiate-protocol       (scheme-object scheme-object) int32 "kont_dpb_neg_shim")
    (c-kont-dpb-validate-extension-load  (scheme-object scheme-object) int32 "kont_dpb_ext_shim")
    (c-kont-dpb-cluster-fingerprint      (unsigned-int32 unsigned-int64 unsigned-int64 scheme-object scheme-object) int32 "kont_dpb_fp_shim")))
