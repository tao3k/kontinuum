;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dedicated Minimal Domain FFI for Epistemic MMU (EMMU, ADR-0081, REQ-EMMU-1..7):
;;;   Isolated from `csrc/ffi-shm.ss` per Lever E so EMMU FFI edits rebuild ONLY
;;;   EMMU modules (~3 targets, ~2s) instead of triggering a 62-module server cascade.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-emmu#"
  (headers "kont_emmu.h" "kont_emmu_strat.h")
  (ptr-types kont_emmu_arena_t)
  (decls
    "#include <string.h>"
    "static int32_t kont_emmu_split_merkle_shim(uint32_t dom, ___SCMOBJ sig_u8, uint32_t slen, ___SCMOBJ body_u8, uint32_t blen, ___SCMOBJ ch_u8, uint32_t nch, ___SCMOBJ out_sp, ___SCMOBJ out_dr) { if ((size_t)slen > (size_t)___U8VECTORSIZE(sig_u8) || (size_t)blen > (size_t)___U8VECTORSIZE(body_u8) || (size_t)nch * 32u > (size_t)___U8VECTORSIZE(ch_u8) || (size_t)___U8VECTORSIZE(out_sp) < 32u || (size_t)___U8VECTORSIZE(out_dr) < 32u) return 0; const uint8_t *sp = (slen > 0u) ? ___CAST(const uint8_t*, ___BODY_AS(sig_u8, ___tU8VECTOR)) : NULL; const uint8_t *bp = (blen > 0u) ? ___CAST(const uint8_t*, ___BODY_AS(body_u8, ___tU8VECTOR)) : NULL; const uint8_t *cp = (nch > 0u) ? ___CAST(const uint8_t*, ___BODY_AS(ch_u8, ___tU8VECTOR)) : NULL; return kont_emmu_compute_split_merkle(dom, sp, (size_t)slen, bp, (size_t)blen, cp, nch, ___CAST(uint8_t*, ___BODY_AS(out_sp, ___tU8VECTOR)), ___CAST(uint8_t*, ___BODY_AS(out_dr, ___tU8VECTOR))); }"
    "static uint32_t kont_emmu_publish_shim(kont_emmu_arena_t *a, uint32_t slot, ___SCMOBJ sp_u8, ___SCMOBJ gh_u8, uint32_t dom, uint32_t tlen, uint32_t rho, uint32_t role, uint32_t slab, uint32_t ckpt) { if ((size_t)___U8VECTORSIZE(sp_u8) < 32u || (size_t)___U8VECTORSIZE(gh_u8) < 16u) return 0u; return kont_emmu_ecore_publish(a, slot, ___CAST(const uint8_t*, ___BODY_AS(sp_u8, ___tU8VECTOR)), ___CAST(const uint8_t*, ___BODY_AS(gh_u8, ___tU8VECTOR)), dom, (uint16_t)tlen, (uint16_t)rho, (uint8_t)role, slab, ckpt); }"
    "static int32_t kont_emmu_pcore_read_shim(kont_emmu_arena_t *a, uint32_t slot, uint32_t dom, uint32_t max_r, ___SCMOBJ out_sp, ___SCMOBJ out_meta4) { if ((size_t)___U8VECTORSIZE(out_sp) < 32u || (size_t)___U32VECTORSIZE(out_meta4) < 4u) return 0; kont_emmu_read_snap_t sn; if (!kont_emmu_pcore_read_slot(a, slot, dom, max_r, &sn)) return 0; memcpy(___CAST(uint8_t*, ___BODY_AS(out_sp, ___tU8VECTOR)), sn.read_slot.h_spine, 32u); uint32_t *mp = ___CAST(uint32_t*, ___BODY_AS(out_meta4, ___tU32VECTOR)); mp[0] = sn.read_slot.epoch_gen; mp[1] = sn.read_slot.weaver_domain_tag; mp[2] = sn.read_slot.token_len_aligned; mp[3] = sn.read_slot.gdn_max_rho_q16; return 1; }"
    "static int32_t kont_emmu_recall_shim(kont_emmu_arena_t *a, uint32_t slot, ___SCMOBJ sp_u8, uint32_t slab) { if ((size_t)___U8VECTORSIZE(sp_u8) < 32u) return 0; return kont_emmu_ecore_deterministic_recall(a, slot, ___CAST(const uint8_t*, ___BODY_AS(sp_u8, ___tU8VECTOR)), slab); }"
    "static int32_t kont_emmu_cap_suspend_shim(kont_emmu_arena_t *a, uint32_t slot, ___SCMOBJ out_u32_3) { if ((size_t)___U32VECTORSIZE(out_u32_3) < 3u) return 0; kont_emmu_virt_cap_t c; if (!kont_emmu_cap_suspend(a, slot, &c)) return 0; uint32_t *op = ___CAST(uint32_t*, ___BODY_AS(out_u32_3, ___tU32VECTOR)); op[0] = c.slot_idx; op[1] = c.epoch_gen; op[2] = c.weaver_domain_tag; return 1; }"
    "static int32_t kont_emmu_cap_resume_shim(kont_emmu_arena_t *a, uint32_t slot, uint32_t gen, uint32_t dom) { kont_emmu_virt_cap_t c = { slot, gen, dom, 0u }; uint32_t ph = 0u; if (!kont_emmu_cap_resume(a, &c, &ph)) return -1; return (int32_t)ph; }"
    "static double kont_emmu_shadow_price_shim(uint32_t flops_k, uint32_t work_us, uint32_t bytes, double decay, double gamma) { return (double)kont_emmu_compute_shadow_price(flops_k, work_us, bytes, (float)decay, (float)gamma); }"
    "static int32_t kont_emmu_pricing_sweep_shim(kont_emmu_arena_t *a, uint32_t slot, uint32_t flops_k, uint32_t work_us, uint32_t bytes, double decay, double gamma) { return kont_emmu_ecore_pricing_sweep(a, slot, flops_k, work_us, bytes, (float)decay, (float)gamma); }"
    "static uint32_t kont_emmu_plane_disjoint_shim(kont_emmu_arena_t *a) { if (!a || !a->plane_a || !a->plane_b) return 0u; uintptr_t pa = (uintptr_t)a->plane_a; uintptr_t pb = (uintptr_t)a->plane_b; uintptr_t lo = (pa < pb) ? pa : pb; uintptr_t hi = (pa < pb) ? pb : pa; size_t span = (size_t)a->capacity * 64u; return ((hi - lo) >= span && ((pa & 127u) == 0u) && ((pb & 127u) == 0u)) ? 1u : 0u; }"
    "static int32_t kont_emmu_plan_strat_shim(___SCMOBJ rv, ___SCMOBJ dv, uint32_t nh, uint32_t cl, uint32_t pi, ___SCMOBJ ot, ___SCMOBJ os8) { if (nh == 0u || (size_t)nh > (size_t)___U32VECTORSIZE(rv) || (size_t)nh > (size_t)___U32VECTORSIZE(dv) || (size_t)nh > (size_t)___U8VECTORSIZE(ot) || (size_t)___U64VECTORSIZE(os8) < 8u) return 0; kont_emmu_strat_summary_t s; if (!kont_emmu_plan_gdn_strat(___CAST(const uint32_t*, ___BODY_AS(rv, ___tU32VECTOR)), ___CAST(const uint32_t*, ___BODY_AS(dv, ___tU32VECTOR)), nh, cl, pi, ___CAST(uint8_t*, ___BODY_AS(ot, ___tU8VECTOR)), &s)) return 0; uint64_t *op = ___CAST(uint64_t*, ___BODY_AS(os8, ___tU64VECTOR)); op[0]=s.n_heads; op[1]=s.n_cow_parent; op[2]=s.n_fast_elided; op[3]=s.n_fast_q4; op[4]=s.n_mid_q8; op[5]=s.n_slow_fp16; op[6]=s.raw_fp16_bytes; op[7]=s.compressed_bytes; return 1; }"
    "static int32_t kont_emmu_ghost_neon_shim(kont_emmu_arena_t *a, ___SCMOBJ q16, uint32_t dom, uint32_t mh, ___SCMOBJ out5) { if ((size_t)___U8VECTORSIZE(q16) < 16u || (size_t)___U32VECTORSIZE(out5) < 5u) return 0; kont_emmu_ghost_hit_t h; if (!kont_emmu_ghost_scan_top1_neon(a, ___CAST(const uint8_t*, ___BODY_AS(q16, ___tU8VECTOR)), dom, mh, &h)) return 0; uint32_t *op = ___CAST(uint32_t*, ___BODY_AS(out5, ___tU32VECTOR)); op[0]=h.found; op[1]=h.best_slot; op[2]=h.best_hamming; op[3]=h.best_epoch_gen; op[4]=h.scanned_slots; return 1; }"
    "static int32_t kont_emmu_ghost_scalar_shim(kont_emmu_arena_t *a, ___SCMOBJ q16, uint32_t dom, uint32_t mh, ___SCMOBJ out5) { if ((size_t)___U8VECTORSIZE(q16) < 16u || (size_t)___U32VECTORSIZE(out5) < 5u) return 0; kont_emmu_ghost_hit_t h; if (!kont_emmu_ghost_scan_top1_scalar(a, ___CAST(const uint8_t*, ___BODY_AS(q16, ___tU8VECTOR)), dom, mh, &h)) return 0; uint32_t *op = ___CAST(uint32_t*, ___BODY_AS(out5, ___tU32VECTOR)); op[0]=h.found; op[1]=h.best_slot; op[2]=h.best_hamming; op[3]=h.best_epoch_gen; op[4]=h.scanned_slots; return 1; }")
  (fns
    (c-kont-emmu-arena-create         (unsigned-int32) kont_emmu_arena_t* "kont_emmu_arena_create")
    (c-kont-emmu-arena-free           (kont_emmu_arena_t*) void "kont_emmu_arena_free")
    (c-kont-emmu-planes-disjoint      (kont_emmu_arena_t*) unsigned-int32 "kont_emmu_plane_disjoint_shim")
    (c-kont-emmu-split-merkle         (unsigned-int32 scheme-object unsigned-int32 scheme-object unsigned-int32 scheme-object unsigned-int32 scheme-object scheme-object) int32 "kont_emmu_split_merkle_shim")
    (c-kont-emmu-publish              (kont_emmu_arena_t* unsigned-int32 scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) unsigned-int32 "kont_emmu_publish_shim")
    (c-kont-emmu-pcore-read           (kont_emmu_arena_t* unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object) int32 "kont_emmu_pcore_read_shim")
    (c-kont-emmu-pricing-sweep        (kont_emmu_arena_t* unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 double double) int32 "kont_emmu_pricing_sweep_shim")
    (c-kont-emmu-shadow-price         (unsigned-int32 unsigned-int32 unsigned-int32 double double) double "kont_emmu_shadow_price_shim")
    (c-kont-emmu-dred-invalidate      (kont_emmu_arena_t* unsigned-int32 unsigned-int32) int32 "kont_emmu_ecore_dred_invalidate")
    (c-kont-emmu-verify-milestone     (kont_emmu_arena_t* unsigned-int32) int32 "kont_emmu_ecore_verify_milestone")
    (c-kont-emmu-symbolic-escape      (kont_emmu_arena_t* unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_emmu_ecore_symbolic_escape")
    (c-kont-emmu-deterministic-recall (kont_emmu_arena_t* unsigned-int32 scheme-object unsigned-int32) int32 "kont_emmu_recall_shim")
    (c-kont-emmu-cap-suspend          (kont_emmu_arena_t* unsigned-int32 scheme-object) int32 "kont_emmu_cap_suspend_shim")
    (c-kont-emmu-cap-resume           (kont_emmu_arena_t* unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_emmu_cap_resume_shim")
    (c-kont-emmu-firewall-rollback    (kont_emmu_arena_t*) unsigned-int32 "kont_emmu_firewall_record_rollback")
    (c-kont-emmu-firewall-quarantined (kont_emmu_arena_t*) unsigned-int32 "kont_emmu_firewall_is_quarantined")
    (c-kont-emmu-firewall-reset       (kont_emmu_arena_t*) int32 "kont_emmu_firewall_reset_quarantine")
    (c-kont-emmu-plan-gdn-strat       (scheme-object scheme-object unsigned-int32 unsigned-int32 unsigned-int32 scheme-object scheme-object) int32 "kont_emmu_plan_strat_shim")
    (c-kont-emmu-ghost-scan-neon      (kont_emmu_arena_t* scheme-object unsigned-int32 unsigned-int32 scheme-object) int32 "kont_emmu_ghost_neon_shim")
    (c-kont-emmu-ghost-scan-scalar    (kont_emmu_arena_t* scheme-object unsigned-int32 unsigned-int32 scheme-object) int32 "kont_emmu_ghost_scalar_shim")))
