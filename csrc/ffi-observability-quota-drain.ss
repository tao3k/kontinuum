;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for ADR-0134:
;;;   EMMU Cloud-Native Observability, Per-Tenant Quota Backpressure &
;;;   Async-Signal-Safe OS Signal Auto-Drain (isolated per Lever E).

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-observability-quota-drain#"
  (headers "kont_emmu_observability_quota_drain.h" "<stdint.h>")
  (decls
    "static void kont_oqd_put_u32_le(uint8_t *b, size_t off, uint32_t v) { b[off] = (uint8_t)(v & 0xffu); b[off+1] = (uint8_t)((v >> 8) & 0xffu); b[off+2] = (uint8_t)((v >> 16) & 0xffu); b[off+3] = (uint8_t)((v >> 24) & 0xffu); }"
    "static void kont_oqd_put_u64_le(uint8_t *b, size_t off, uint64_t v) { kont_oqd_put_u32_le(b, off, (uint32_t)(v & 0xffffffffu)); kont_oqd_put_u32_le(b, off + 4u, (uint32_t)(v >> 32)); }"
    "static uint32_t kont_oqd_eval_probes_shim(uint32_t alive, uint32_t sig, uint32_t dstate, uint32_t lock_held, uint32_t bank_ok, ___SCMOBJ out_buf) { if ((size_t)___U8VECTORSIZE(out_buf) < 16u) return 0u; uint32_t lhttp = 503u, rhttp = 503u, pstat = 4u, trig = 0u; uint32_t ok = kont_substrate_oqd_evaluate_probes(alive, sig, dstate, lock_held, bank_ok, &lhttp, &rhttp, &pstat, &trig); uint8_t *p = ___CAST(uint8_t*, ___BODY_AS(out_buf, ___tU8VECTOR)); kont_oqd_put_u32_le(p, 0u, lhttp); kont_oqd_put_u32_le(p, 4u, rhttp); kont_oqd_put_u32_le(p, 8u, pstat); kont_oqd_put_u32_le(p, 12u, trig); return ok; }"
    "static uint32_t kont_oqd_admit_quota_shim(uint32_t tenant, uint32_t dstate, uint32_t sig, uint32_t lock_held, uint64_t cs, uint64_t rs, uint64_t ms, uint64_t cb, uint64_t rb, uint64_t mb, uint64_t ct, uint64_t rt, uint64_t mt, ___SCMOBJ out_buf) { if ((size_t)___U8VECTORSIZE(out_buf) < 40u) return 0u; uint32_t st = 6u, hst = 400u, ra = 0u; uint64_t ns = cs, nb = cb, nt = ct; uint32_t ok = kont_substrate_oqd_admit_tenant_quota(tenant, dstate, sig, lock_held, cs, rs, ms, cb, rb, mb, ct, rt, mt, &st, &hst, &ra, &ns, &nb, &nt); uint8_t *p = ___CAST(uint8_t*, ___BODY_AS(out_buf, ___tU8VECTOR)); kont_oqd_put_u32_le(p, 0u, st); kont_oqd_put_u32_le(p, 4u, hst); kont_oqd_put_u32_le(p, 8u, ra); kont_oqd_put_u32_le(p, 12u, ok); kont_oqd_put_u64_le(p, 16u, ns); kont_oqd_put_u64_le(p, 24u, nb); kont_oqd_put_u64_le(p, 32u, nt); return ok; }"
    "static uint32_t kont_oqd_release_quota_shim(uint64_t cs, uint64_t rs, uint64_t cb, uint64_t rb, uint64_t ct, uint64_t rt, ___SCMOBJ out_buf) { if ((size_t)___U8VECTORSIZE(out_buf) < 24u) return 0u; uint64_t ns = 0u, nb = 0u, nt = 0u; uint32_t cl = kont_substrate_oqd_release_tenant_quota(cs, rs, cb, rb, ct, rt, &ns, &nb, &nt); uint8_t *p = ___CAST(uint8_t*, ___BODY_AS(out_buf, ___tU8VECTOR)); kont_oqd_put_u64_le(p, 0u, ns); kont_oqd_put_u64_le(p, 8u, nb); kont_oqd_put_u64_le(p, 16u, nt); return cl; }")
  (fns
    (c-kont-oqd-caps                    () unsigned-int32 "kont_substrate_oqd_caps")
    (c-kont-oqd-install-signal-handlers () int32 "kont_substrate_oqd_install_signal_handlers")
    (c-kont-oqd-restore-signal-handlers () int32 "kont_substrate_oqd_restore_signal_handlers")
    (c-kont-oqd-poll-signal-state       () unsigned-int32 "kont_substrate_oqd_poll_signal_state")
    (c-kont-oqd-signal-count            () unsigned-int32 "kont_substrate_oqd_signal_count")
    (c-kont-oqd-reset-signal-latch      () void "kont_substrate_oqd_reset_signal_latch")
    (c-kont-oqd-raise-self-signal       (unsigned-int32) int32 "kont_substrate_oqd_raise_self_signal")
    (c-kont-oqd-evaluate-probes         (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 scheme-object) unsigned-int32 "kont_oqd_eval_probes_shim")
    (c-kont-oqd-admit-tenant-quota      (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 scheme-object) unsigned-int32 "kont_oqd_admit_quota_shim")
    (c-kont-oqd-release-tenant-quota    (unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 scheme-object) unsigned-int32 "kont_oqd_release_quota_shim")))
