;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for ADR-0141:
;;;   EMMU Distributed json-proto Multi-Node Handoff Mesh, Anti-Split-Brain
;;;   Epoch Fencing, Bounded Hop-Loop Prevention & Deterministic Failover
;;;   Target Selection (isolated per Lever E).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-distributed-handoff-mesh#"
  (headers "kont_emmu_distributed_handoff_mesh.h" "<stdint.h>")
  (decls
    "static int kont_dhm_seal_shim(uint32_t td, uint32_t src_h, uint32_t dst_h, uint32_t src_ep, uint32_t dst_ep, uint32_t hops, uint32_t ckpts, char *sid, char *tkt, ___SCMOBJ out_u8) { size_t n = (size_t)___U8VECTORSIZE(out_u8); return kont_dhm_compute_envelope_seal(td, src_h, dst_h, src_ep, dst_ep, hops, ckpts, sid, tkt, ___CAST(char*, ___BODY_AS(out_u8, ___tU8VECTOR)), n); }"
    "static int kont_dhm_verify_shim(uint32_t td, uint32_t src_h, uint32_t dst_h, uint32_t src_ep, uint32_t dst_ep, uint32_t hops, uint32_t ckpts, char *sid, char *tkt, char *exp_hex) { return kont_dhm_verify_envelope_seal(td, src_h, dst_h, src_ep, dst_ep, hops, ckpts, sid, tkt, exp_hex); }")
  (fns
    (c-kont-dhm-hardware-caps           () unsigned-int32 "kont_dhm_hardware_caps")
    (c-kont-dhm-node-hash               (char-string) unsigned-int32 "kont_dhm_ffi_node_hash")
    (c-kont-dhm-plan-export-packed      (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) unsigned-int64 "kont_dhm_ffi_plan_export_packed")
    (c-kont-dhm-validate-accept-packed  (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) unsigned-int64 "kont_dhm_ffi_validate_accept_packed")
    (c-kont-dhm-peer-score-milli        (unsigned-int32 unsigned-int32) unsigned-int32 "kont_dhm_ffi_peer_score_milli")
    (c-kont-dhm-compute-envelope-seal   (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 char-string char-string scheme-object) int32 "kont_dhm_seal_shim")
    (c-kont-dhm-verify-envelope-seal    (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 char-string char-string char-string) int32 "kont_dhm_verify_shim")))
