;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Domain-pure FFI bindings for Same-Host Zero-Copy POSIX `mmap`/SHM Off-Heap
;;; Arena Slab Ring (`csrc/ffi-shm.ss`, Lever H5, Lever E compliant).
;;; Imported exclusively by `:tao3k/kontinuum/server/actor-protocol/shm-slab-lane`
;;; and `:tao3k/kontinuum/server/actor-protocol/offheap-data-lane`
;;; so edits trigger zero rebuild cascade across engine/HTTP modules.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-shm#"
  (headers "kont_shm_slab_ring.h" "kont_shm_offheap_io.h" "kont_offheap_session.h" "kont_merkle_kv.h" "kont_branch_steal.h" "kont_single_flight.h" "kont_spec_memo_tree.h" "kont_silicon_concurrency.h" "kont_single_host_barrier.h" "kont_spsc_worker_ring.h")
  (ptr-types kont_shm_ring_t kont_offheap_server_t kont_offheap_client_t kont_bs_table_t kont_smt_index_t kont_spsc_pool_t)
  (decls
    "static int32_t kont_shm_acquire_write_shim(kont_shm_ring_t *r, ___SCMOBJ out_u64) { if ((size_t)___U64VECTORSIZE(out_u64) < 2u) return 0; uint32_t sl = 0u; uint64_t ep = 0ULL; int32_t ok = kont_shm_ring_acquire_write(r, &sl, &ep); uint64_t *op = ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR)); op[0] = (uint64_t)sl; op[1] = ep; return ok; }"
    "static int32_t kont_shm_write_seal_shim(kont_shm_ring_t *r, uint32_t slot, uint64_t epoch, ___SCMOBJ src_u8, uint32_t len, uint32_t sid, uint32_t bidx, int32_t digest, ___SCMOBJ out_u64) { if ((size_t)len > (size_t)___U8VECTORSIZE(src_u8) || (size_t)___U64VECTORSIZE(out_u64) < 1u) return 0; const uint8_t *sp = (len > 0u) ? ___CAST(const uint8_t*, ___BODY_AS(src_u8, ___tU8VECTOR)) : NULL; uint64_t dig = 0ULL; int32_t ok = kont_shm_ring_write_and_seal(r, slot, epoch, sp, len, sid, bidx, digest, &dig); ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))[0] = dig; return ok; }"
    "static int32_t kont_shm_fill_seal_shim(kont_shm_ring_t *r, uint32_t slot, uint64_t epoch, uint32_t seed, uint32_t len, uint32_t sid, uint32_t bidx, int32_t digest, ___SCMOBJ out_u64) { if ((size_t)___U64VECTORSIZE(out_u64) < 1u) return 0; uint64_t dig = 0ULL; int32_t ok = kont_shm_ring_fill_pattern_and_seal(r, slot, epoch, seed, len, sid, bidx, digest, &dig); ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))[0] = dig; return ok; }"
    "static int32_t kont_shm_seal_raw_shim(kont_shm_ring_t *r, uint32_t slot, uint64_t epoch, uint32_t len, uint32_t sid, uint32_t bidx, int32_t digest, ___SCMOBJ out_u64) { if ((size_t)___U64VECTORSIZE(out_u64) < 1u) return 0; uint64_t dig = 0ULL; int32_t ok = kont_shm_ring_seal_raw(r, slot, epoch, len, sid, bidx, digest, &dig); ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))[0] = dig; return ok; }"
    "static int32_t kont_shm_read_copy_shim(kont_shm_ring_t *r, uint32_t slot, uint64_t epoch, ___SCMOBJ dst_u8, uint32_t max_len) { if ((size_t)max_len > (size_t)___U8VECTORSIZE(dst_u8)) return -1; uint8_t *dp = (max_len > 0u) ? ___CAST(uint8_t*, ___BODY_AS(dst_u8, ___tU8VECTOR)) : NULL; uint32_t got = 0u; if (!kont_shm_ring_read_copy(r, slot, epoch, dp, max_len, &got)) return -1; return (int32_t)got; }"
    "static uint64_t kont_shm_digest64_u8_shim(___SCMOBJ src_u8, uint32_t len) { if ((size_t)len > (size_t)___U8VECTORSIZE(src_u8)) return 0ULL; const uint8_t *sp = (len > 0u) ? ___CAST(const uint8_t*, ___BODY_AS(src_u8, ___tU8VECTOR)) : NULL; return kont_shm_digest64_bytes(sp, (size_t)len); }"
    "static uint64_t kont_shm_digest64_scalar_u8_shim(___SCMOBJ src_u8, uint32_t len) { if ((size_t)len > (size_t)___U8VECTORSIZE(src_u8)) return 0ULL; const uint8_t *sp = (len > 0u) ? ___CAST(const uint8_t*, ___BODY_AS(src_u8, ___tU8VECTOR)) : NULL; return kont_shm_digest64_scalar_ref(sp, (size_t)len); }"
    "static int32_t kont_shm_stats_shim(kont_shm_ring_t *r, ___SCMOBJ out_u64) { if ((size_t)___U64VECTORSIZE(out_u64) < 6u) return 0; return kont_shm_ring_stats(r, ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))); }"
    "static uint64_t kont_shm_slot_ptr_addr_shim(kont_shm_ring_t *r, uint32_t slot) { return (uint64_t)(uintptr_t)kont_shm_ring_slot_ptr(r, slot); }"
    "static int32_t kont_shm_seal_raw_batch_shim(kont_shm_ring_t *r, uint32_t cnt, uint32_t blen, uint32_t sid, uint32_t b0, int32_t dig, ___SCMOBJ out_u64) { if ((size_t)cnt * 4u > (size_t)___U64VECTORSIZE(out_u64)) return 0; return kont_shm_ring_acquire_seal_raw_batch(r, cnt, blen, sid, b0, dig, ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))); }"
    "static int32_t kont_shm_fill_batch_shim(kont_shm_ring_t *r, uint32_t cnt, uint32_t seed, uint32_t blen, uint32_t sid, uint32_t b0, int32_t dig, ___SCMOBJ out_u64) { if ((size_t)cnt * 4u > (size_t)___U64VECTORSIZE(out_u64)) return 0; return kont_shm_ring_fill_seal_batch(r, cnt, seed, blen, sid, b0, dig, ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))); }"
    "static uint32_t kont_shm_consume_batch_shim(kont_shm_ring_t *r, uint32_t cnt, ___SCMOBJ in_u64, int32_t req0, int32_t mode) { if ((size_t)cnt * 4u > (size_t)___U64VECTORSIZE(in_u64)) return 0u; return kont_shm_ring_pin_verify_unpin_batch(r, cnt, ___CAST(const uint64_t*, ___BODY_AS(in_u64, ___tU64VECTOR)), req0, mode); }"
    "static kont_offheap_server_t* kont_oh_srv_create_shim(const char *ip, uint32_t nl, kont_shm_ring_t *r, ___SCMOBJ key_u8, int32_t req_aead, int32_t req_0, int32_t auto_rec) { const uint8_t *kp = ((size_t)___U8VECTORSIZE(key_u8) >= 32u) ? ___CAST(const uint8_t*, ___BODY_AS(key_u8, ___tU8VECTOR)) : NULL; return kont_offheap_server_create(ip, nl, r, kp, req_aead, req_0, auto_rec); }"
    "static int32_t kont_oh_srv_stats_shim(kont_offheap_server_t *s, ___SCMOBJ out_u64) { if ((size_t)___U64VECTORSIZE(out_u64) < 5u) return 0; return kont_offheap_server_stats(s, ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))); }"
    "static kont_offheap_client_t* kont_oh_cli_conn_shim(const char *ip, ___SCMOBJ ports_u16, uint32_t nl, kont_shm_ring_t *r, ___SCMOBJ key_u8, int32_t use_aead, int32_t cmp_0) { if ((size_t)nl > (size_t)___U16VECTORSIZE(ports_u16)) return NULL; const uint16_t *pp = ___CAST(const uint16_t*, ___BODY_AS(ports_u16, ___tU16VECTOR)); const uint8_t *kp = ((size_t)___U8VECTORSIZE(key_u8) >= 32u) ? ___CAST(const uint8_t*, ___BODY_AS(key_u8, ___tU8VECTOR)) : NULL; return kont_offheap_client_connect(ip, pp, nl, r, kp, use_aead, cmp_0); }"
    "static int32_t kont_oh_cli_send_batch_shim(kont_offheap_client_t *c, uint32_t cnt, ___SCMOBJ in_u64, uint32_t sid, int32_t mode) { if ((size_t)cnt * 4u > (size_t)___U64VECTORSIZE(in_u64)) return 0; return kont_offheap_client_send_batch(c, cnt, ___CAST(const uint64_t*, ___BODY_AS(in_u64, ___tU64VECTOR)), sid, mode); }"
    "static int32_t kont_oh_cli_stats_shim(kont_offheap_client_t *c, ___SCMOBJ out_u64) { if ((size_t)___U64VECTORSIZE(out_u64) < 4u) return 0; return kont_offheap_client_stats(c, ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))); }"
    "static int32_t kont_oh_random_bytes_shim(___SCMOBJ out_u8, uint32_t len) { if ((size_t)len > (size_t)___U8VECTORSIZE(out_u8)) return 0; uint8_t *dp = (len > 0u) ? ___CAST(uint8_t*, ___BODY_AS(out_u8, ___tU8VECTOR)) : NULL; return kont_oh_random_bytes(dp, (size_t)len); }"
    "static int32_t kont_oh_hkdf_shim(___SCMOBJ salt_u8, ___SCMOBJ ikm_u8, ___SCMOBJ info_u8, ___SCMOBJ okm_u8, uint32_t okm_len) { size_t sl = (size_t)___U8VECTORSIZE(salt_u8), il = (size_t)___U8VECTORSIZE(ikm_u8), fl = (size_t)___U8VECTORSIZE(info_u8); if ((size_t)okm_len > (size_t)___U8VECTORSIZE(okm_u8)) return 0; const uint8_t *sp = sl ? ___CAST(const uint8_t*, ___BODY_AS(salt_u8, ___tU8VECTOR)) : NULL; const uint8_t *ip = il ? ___CAST(const uint8_t*, ___BODY_AS(ikm_u8, ___tU8VECTOR)) : NULL; const uint8_t *fp = fl ? ___CAST(const uint8_t*, ___BODY_AS(info_u8, ___tU8VECTOR)) : NULL; uint8_t *op = okm_len ? ___CAST(uint8_t*, ___BODY_AS(okm_u8, ___tU8VECTOR)) : NULL; return kont_oh_hkdf_sha256(sp, sl, ip, il, fp, fl, op, (size_t)okm_len); }"
    "static int32_t kont_oh_derive_key_shim(___SCMOBJ sec_u8, uint64_t ep, const char *cdid, const char *sdid, ___SCMOBJ nc_u8, ___SCMOBJ ns_u8, ___SCMOBJ out_u8) { if ((size_t)___U8VECTORSIZE(nc_u8) < 32u || (size_t)___U8VECTORSIZE(ns_u8) < 32u || (size_t)___U8VECTORSIZE(out_u8) < 32u) return 0; size_t sl = (size_t)___U8VECTORSIZE(sec_u8); const uint8_t *sp = sl ? ___CAST(const uint8_t*, ___BODY_AS(sec_u8, ___tU8VECTOR)) : NULL; return kont_oh_derive_session_key(sp, sl, ep, cdid, sdid, ___CAST(const uint8_t*, ___BODY_AS(nc_u8, ___tU8VECTOR)), ___CAST(const uint8_t*, ___BODY_AS(ns_u8, ___tU8VECTOR)), ___CAST(uint8_t*, ___BODY_AS(out_u8, ___tU8VECTOR))); }"
    "static int32_t kont_shm_fill_batch_par_shim(kont_shm_ring_t *r, uint32_t cnt, uint32_t seed, uint32_t blen, uint32_t sid, uint32_t b0, int32_t dig, uint32_t nw, ___SCMOBJ out_u64) { if ((size_t)cnt * 4u > (size_t)___U64VECTORSIZE(out_u64)) return 0; return kont_shm_ring_fill_seal_batch_par(r, cnt, seed, blen, sid, b0, dig, nw, ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))); }"
    "static uint32_t kont_shm_consume_batch_par_shim(kont_shm_ring_t *r, uint32_t cnt, ___SCMOBJ in_u64, int32_t req0, int32_t mode, uint32_t nw) { if ((size_t)cnt * 4u > (size_t)___U64VECTORSIZE(in_u64)) return 0u; return kont_shm_ring_pin_verify_unpin_batch_par(r, cnt, ___CAST(const uint64_t*, ___BODY_AS(in_u64, ___tU64VECTOR)), req0, mode, nw); }"
    "static int32_t kont_shm_copy_from_addr_shim(kont_shm_ring_t *r, uint32_t sl, uint64_t ep, uint64_t addr, uint32_t len, uint32_t sid, uint32_t bidx, int32_t dig, ___SCMOBJ out_u64) { if ((size_t)___U64VECTORSIZE(out_u64) < 1u) return 0; uint64_t d = 0ULL; int32_t ok = kont_shm_ring_copy_from_addr_seal(r, sl, ep, addr, len, sid, bidx, dig, &d); ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))[0] = d; return ok; }"
    "static int32_t kont_shm_fill_batch_adaptive_shim(kont_shm_ring_t *r, uint32_t cnt, uint32_t seed, uint32_t blen, uint32_t sid, uint32_t b0, int32_t dig, uint32_t press, uint32_t maxw, ___SCMOBJ out_u64) { if ((size_t)cnt * 4u > (size_t)___U64VECTORSIZE(out_u64)) return 0; return kont_shm_ring_fill_seal_batch_adaptive(r, cnt, seed, blen, sid, b0, dig, press, maxw, ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))); }"
    "static uint32_t kont_shm_consume_batch_adaptive_shim(kont_shm_ring_t *r, uint32_t cnt, ___SCMOBJ in_u64, int32_t req0, int32_t mode, uint32_t press, uint32_t maxw) { if ((size_t)cnt * 4u > (size_t)___U64VECTORSIZE(in_u64)) return 0u; return kont_shm_ring_consume_batch_adaptive(r, cnt, ___CAST(const uint64_t*, ___BODY_AS(in_u64, ___tU64VECTOR)), req0, mode, press, maxw); }"
    "static int32_t kont_shm_par_pool_stats_shim(___SCMOBJ out_u64) { if ((size_t)___U64VECTORSIZE(out_u64) < 4u) return 0; return kont_shm_par_pool_stats(___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))); }"
    "static int32_t kont_mkv_compute_chain_shim(uint64_t mdig, uint32_t qmode, uint32_t cnt, ___SCMOBJ zones_u32, ___SCMOBJ digs_u64, ___SCMOBJ out_u8) { if (cnt == 0u) return 1; if ((size_t)cnt > (size_t)___U32VECTORSIZE(zones_u32) || (size_t)cnt > (size_t)___U64VECTORSIZE(digs_u64) || (size_t)cnt * 32u > (size_t)___U8VECTORSIZE(out_u8)) return 0; return kont_merkle_kv_compute_chain(mdig, qmode, cnt, ___CAST(const uint32_t*, ___BODY_AS(zones_u32, ___tU32VECTOR)), ___CAST(const uint64_t*, ___BODY_AS(digs_u64, ___tU64VECTOR)), ___CAST(uint8_t*, ___BODY_AS(out_u8, ___tU8VECTOR))); }"
    "static uint32_t kont_mkv_first_div_shim(___SCMOBJ a_u8, ___SCMOBJ b_u8, uint32_t cnt) { if (cnt == 0u) return 0u; if ((size_t)cnt * 32u > (size_t)___U8VECTORSIZE(a_u8) || (size_t)cnt * 32u > (size_t)___U8VECTORSIZE(b_u8)) return 0u; return kont_merkle_kv_first_divergence(___CAST(const uint8_t*, ___BODY_AS(a_u8, ___tU8VECTOR)), ___CAST(const uint8_t*, ___BODY_AS(b_u8, ___tU8VECTOR)), cnt); }"
    "static uint32_t kont_mkv_valid_prefix_shim(___SCMOBJ kts_u64, ___SCMOBJ zones_u32, uint32_t cnt, uint64_t max_kt, uint64_t dmask) { if (cnt == 0u) return 0u; if ((size_t)cnt > (size_t)___U64VECTORSIZE(kts_u64) || (size_t)cnt > (size_t)___U32VECTORSIZE(zones_u32)) return 0u; return kont_merkle_kv_valid_prefix_len(___CAST(const uint64_t*, ___BODY_AS(kts_u64, ___tU64VECTOR)), ___CAST(const uint32_t*, ___BODY_AS(zones_u32, ___tU32VECTOR)), cnt, max_kt, dmask); }"
    "static int32_t kont_bs_park_shim(kont_bs_table_t *t, uint32_t sl, uint64_t bid, uint64_t ep, uint64_t pkt, uint32_t mcp, uint32_t bc, ___SCMOBJ r32, ___SCMOBJ ow) { if ((size_t)___U8VECTORSIZE(r32) < 32u || (size_t)___U64VECTORSIZE(ow) < 1u) return KONT_BS_ST_NOT_FOUND; uint64_t w = 0ULL; int32_t rc = kont_bs_slot_park(t, sl, bid, ep, pkt, mcp, bc, ___CAST(const uint8_t*, ___BODY_AS(r32, ___tU8VECTOR)), &w); ___CAST(uint64_t*, ___BODY_AS(ow, ___tU64VECTOR))[0] = w; return rc; }"
    "static int32_t kont_bs_resume_shim(kont_bs_table_t *t, uint32_t sl, uint64_t ep, ___SCMOBJ ow) { if ((size_t)___U64VECTORSIZE(ow) < 1u) return KONT_BS_ST_NOT_FOUND; uint64_t w = 0ULL; int32_t rc = kont_bs_slot_try_local_resume(t, sl, ep, &w); ___CAST(uint64_t*, ___BODY_AS(ow, ___tU64VECTOR))[0] = w; return rc; }"
    "static int32_t kont_bs_steal_shim(kont_bs_table_t *t, uint32_t sl, uint64_t ep, uint64_t dl, ___SCMOBJ om5, ___SCMOBJ or32) { if ((size_t)___U64VECTORSIZE(om5) < 5u || (size_t)___U8VECTORSIZE(or32) < 32u) return KONT_BS_ST_NOT_FOUND; uint64_t *op = ___CAST(uint64_t*, ___BODY_AS(om5, ___tU64VECTOR)); uint64_t w = 0ULL; int32_t rc = kont_bs_slot_try_steal(t, sl, ep, dl, &w, op + 1, ___CAST(uint8_t*, ___BODY_AS(or32, ___tU8VECTOR))); op[0] = w; return rc; }"
    "static int32_t kont_bs_accept_shim(kont_bs_table_t *t, uint32_t sl, uint32_t cg, uint64_t ce, uint64_t ep, uint32_t rv, uint64_t rd, ___SCMOBJ ow) { if ((size_t)___U64VECTORSIZE(ow) < 1u) return KONT_BS_ST_NOT_FOUND; uint64_t w = 0ULL; int32_t rc = kont_bs_slot_accept_result(t, sl, cg, ce, ep, rv, rd, &w); ___CAST(uint64_t*, ___BODY_AS(ow, ___tU64VECTOR))[0] = w; return rc; }"
    "static int32_t kont_bs_stats_shim(kont_bs_table_t *t, ___SCMOBJ out6) { if ((size_t)___U64VECTORSIZE(out6) < 6u) return 0; return kont_bs_table_stats(t, ___CAST(uint64_t*, ___BODY_AS(out6, ___tU64VECTOR))); }"
    "static int32_t kont_bs_plan_suffix_shim(uint32_t tot, uint32_t ml, ___SCMOBJ out2) { if ((size_t)___U32VECTORSIZE(out2) < 2u) return 0; uint32_t st = 0u, ms = 0u; kont_bs_plan_suffix_transfer(tot, ml, &st, &ms); uint32_t *op = ___CAST(uint32_t*, ___BODY_AS(out2, ___tU32VECTOR)); op[0] = st; op[1] = ms; return 1; }"
    "static int32_t kont_bs_select_peer_shim(uint32_t n, ___SCMOBJ lv, ___SCMOBJ rt, ___SCMOBJ ml) { if (n == 0u) return -1; if ((size_t)n > (size_t)___U8VECTORSIZE(lv) || (size_t)n > (size_t)___U8VECTORSIZE(rt) || (size_t)n > (size_t)___U32VECTORSIZE(ml)) return -1; return kont_bs_select_best_peer(n, ___CAST(const uint8_t*, ___BODY_AS(lv, ___tU8VECTOR)), ___CAST(const uint8_t*, ___BODY_AS(rt, ___tU8VECTOR)), ___CAST(const uint32_t*, ___BODY_AS(ml, ___tU32VECTOR))); }"
    "static int32_t kont_sf_compute_key_shim(___SCMOBJ zr, uint64_t edb, uint64_t md, uint32_t qm, uint32_t df, uint64_t sd, uint64_t kt, ___SCMOBJ out) { if ((size_t)___U8VECTORSIZE(zr) < 32u || (size_t)___U8VECTORSIZE(out) < 32u) return 0; return kont_sf_compute_key(___CAST(const uint8_t*, ___BODY_AS(zr, ___tU8VECTOR)), edb, md, qm, df, sd, kt, ___CAST(uint8_t*, ___BODY_AS(out, ___tU8VECTOR))); }"
    "static int32_t kont_tp_probe_caps_shim(___SCMOBJ out12) { if ((size_t)___S32VECTORSIZE(out12) < 12u) return 0; return kont_tp_probe_host_caps(___CAST(int32_t*, ___BODY_AS(out12, ___tS32VECTOR))); }"
    "static int32_t kont_tp_select_driver_shim(int32_t shm, int32_t req, ___SCMOBJ caps12, int32_t mtls, uint32_t pb, uint32_t sc) { if ((size_t)___S32VECTORSIZE(caps12) < 12u) return KONT_TP_REJECT_NO_AEAD; const int32_t *p = ___CAST(const int32_t*, ___BODY_AS(caps12, ___tS32VECTOR)); kont_tp_caps_t r = {p[0],p[1],p[2],p[3]}, u = {p[4],p[5],p[6],p[7]}, t = {p[8],p[9],p[10],p[11]}; return kont_tp_select_driver(shm, req, r, u, t, mtls, pb, sc); }"
    "static int32_t kont_smt_record_shim(kont_smt_index_t *x, uint64_t md, uint32_t qm, uint64_t zm, uint64_t kt, ___SCMOBJ tv, uint32_t len) { if ((size_t)len > (size_t)___U32VECTORSIZE(tv)) return 0; return kont_smt_record_trace(x, md, qm, zm, kt, ___CAST(const uint32_t*, ___BODY_AS(tv, ___tU32VECTOR)), len); }"
    "static uint32_t kont_smt_graft_shim(kont_smt_index_t *x, uint64_t md, uint32_t qm, ___SCMOBJ t4, uint32_t mw, ___SCMOBJ ov) { if ((size_t)___U32VECTORSIZE(t4) < 4u || (size_t)mw > (size_t)___U32VECTORSIZE(ov)) return 0u; return kont_smt_graft_draft(x, md, qm, ___CAST(const uint32_t*, ___BODY_AS(t4, ___tU32VECTOR)), mw, ___CAST(uint32_t*, ___BODY_AS(ov, ___tU32VECTOR))); }"
    "static int32_t kont_smt_stats_shim(kont_smt_index_t *x, ___SCMOBJ out6) { if ((size_t)___U64VECTORSIZE(out6) < 6u) return 0; return kont_smt_stats(x, ___CAST(uint64_t*, ___BODY_AS(out6, ___tU64VECTOR))); }"
    "static uint32_t kont_smt_verify_shim(___SCMOBJ dv, ___SCMOBJ tv, uint32_t len) { if ((size_t)len > (size_t)___U32VECTORSIZE(dv) || (size_t)len > (size_t)___U32VECTORSIZE(tv)) return 0u; return kont_smt_verify_greedy_count(___CAST(const uint32_t*, ___BODY_AS(dv, ___tU32VECTOR)), ___CAST(const uint32_t*, ___BODY_AS(tv, ___tU32VECTOR)), len); }"
    "static int32_t kont_kv_sink_plan_shim(uint32_t tot, uint32_t ws, uint32_t wt, int32_t a0, ___SCMOBJ out4) { if ((size_t)___U32VECTORSIZE(out4) < 4u) return 0; kont_kv_sink_plan_t p = kont_kv_plan_sink_paging(tot, ws, wt, a0); uint32_t *op = ___CAST(uint32_t*, ___BODY_AS(out4, ___tU32VECTOR)); op[0]=p.sink_pages; op[1]=p.middle_fp16; op[2]=p.middle_quant; op[3]=p.tail_pages; return 1; }"
    "static int32_t kont_sil_probe_u64_shim(___SCMOBJ out12) { if ((size_t)___U64VECTORSIZE(out12) < 12u) return 0; return kont_silicon_probe_u64(___CAST(uint64_t*, ___BODY_AS(out12, ___tU64VECTOR))); }"
    "static uint32_t kont_sil_choose_workers_shim(___SCMOBJ topo12, uint32_t lk, uint32_t wt, uint64_t wb) { if ((size_t)___U64VECTORSIZE(topo12) < 12u) return 1u; const uint64_t *tp = ___CAST(const uint64_t*, ___BODY_AS(topo12, ___tU64VECTOR)); kont_silicon_topo_t t = {(uint32_t)tp[0],(uint32_t)tp[1],(uint32_t)tp[2],(uint32_t)tp[3],(uint32_t)tp[4],(uint32_t)tp[5],(uint32_t)tp[6],0u,tp[7],tp[8],tp[9],tp[10],tp[11]}; return kont_silicon_choose_lane_workers(&t, lk, wt, wb); }"
    "static int32_t kont_h21_compact_shim(___SCMOBJ fv, uint32_t nf, ___SCMOBJ mv, uint32_t nm, uint32_t mw, ___SCMOBJ ow, ___SCMOBJ meta4) { if ((size_t)___U64VECTORSIZE(meta4) < 4u) return 0; const uint32_t *fp = (nf > 0u && (size_t)nf <= (size_t)___U32VECTORSIZE(fv)) ? ___CAST(const uint32_t*, ___BODY_AS(fv, ___tU32VECTOR)) : NULL; const uint32_t *mp = (nm > 0u && (size_t)nm <= (size_t)___U32VECTORSIZE(mv)) ? ___CAST(const uint32_t*, ___BODY_AS(mv, ___tU32VECTOR)) : NULL; uint32_t cap = (mw > KONT_SILICON_MAX_WAVE_DRAFT) ? KONT_SILICON_MAX_WAVE_DRAFT : mw; if ((size_t)cap > (size_t)___U32VECTORSIZE(ow)) return 0; kont_h21_compact_plan_t p = kont_h21_compact_draft(fp, fp ? nf : 0u, mp, mp ? nm : 0u, mw, ___CAST(uint32_t*, ___BODY_AS(ow, ___tU32VECTOR))); uint64_t *op = ___CAST(uint64_t*, ___BODY_AS(meta4, ___tU64VECTOR)); op[0]=p.wave_len; op[1]=p.forced_count; op[2]=p.memo_count; op[3]=p.forced_mask; return 1; }"
    "static uint32_t kont_h21_verify_shim(___SCMOBJ wv, ___SCMOBJ tv, uint32_t len) { if ((size_t)len > (size_t)___U32VECTORSIZE(wv) || (size_t)len > (size_t)___U32VECTORSIZE(tv)) return 0u; return kont_h21_verify_compacted(___CAST(const uint32_t*, ___BODY_AS(wv, ___tU32VECTOR)), ___CAST(const uint32_t*, ___BODY_AS(tv, ___tU32VECTOR)), len); }"
    "static uint32_t kont_smt_graft_batch_shim(kont_smt_index_t *x, uint64_t md, uint32_t qm, ___SCMOBJ t4b, uint32_t bs, uint32_t mw, ___SCMOBJ ot, ___SCMOBJ ol) { uint32_t cw = kont_m9_clamp_batch_w(mw); if (bs == 0u || bs > KONT_M9_MAX_BATCH || (size_t)bs * 4u > (size_t)___U32VECTORSIZE(t4b) || (size_t)bs * (size_t)cw > (size_t)___U32VECTORSIZE(ot) || (size_t)bs > (size_t)___U32VECTORSIZE(ol)) return 0u; return kont_smt_graft_batch(x, md, qm, ___CAST(const uint32_t*, ___BODY_AS(t4b, ___tU32VECTOR)), bs, mw, ___CAST(uint32_t*, ___BODY_AS(ot, ___tU32VECTOR)), ___CAST(uint32_t*, ___BODY_AS(ol, ___tU32VECTOR))); }"
    "static int32_t kont_shm_par_bar_stats_shim(___SCMOBJ out4) { if ((size_t)___U64VECTORSIZE(out4) < 4u) return 0; return kont_shm_par_barrier_stats(___CAST(uint64_t*, ___BODY_AS(out4, ___tU64VECTOR))); }"
    "static int32_t kont_m4_part_shim(uint32_t cnt, uint32_t w, uint32_t l2, ___SCMOBJ out4) { if ((size_t)___U32VECTORSIZE(out4) < 4u) return 0; kont_m4_dual_cluster_t p = kont_m4_partition_dual_cluster(cnt, w, l2); uint32_t *op = ___CAST(uint32_t*, ___BODY_AS(out4, ___tU32VECTOR)); op[0]=p.c0_lo; op[1]=p.c0_hi; op[2]=p.c1_lo; op[3]=p.c1_hi; return 1; }"
    "static int32_t kont_spsc_hash_shim(kont_spsc_pool_t *p, ___SCMOBJ inv, uint32_t cnt, uint32_t stride, ___SCMOBJ outv) { if ((size_t)cnt * (size_t)stride > (size_t)___U32VECTORSIZE(inv) || (size_t)cnt > (size_t)___U64VECTORSIZE(outv)) return 0; return kont_spsc_dispatch_hash_u32(p, ___CAST(const uint32_t*, ___BODY_AS(inv, ___tU32VECTOR)), cnt, stride, ___CAST(uint64_t*, ___BODY_AS(outv, ___tU64VECTOR))); }"
    "static uint32_t kont_spsc_graft_batch_shim(kont_spsc_pool_t *p, kont_smt_index_t *x, uint64_t md, uint32_t qm, ___SCMOBJ t4b, uint32_t bs, uint32_t mw, ___SCMOBJ ot, ___SCMOBJ ol) { uint32_t cw = kont_m9_clamp_batch_w(mw); if (bs == 0u || bs > KONT_M9_MAX_BATCH || (size_t)bs * 4u > (size_t)___U32VECTORSIZE(t4b) || (size_t)bs * (size_t)cw > (size_t)___U32VECTORSIZE(ot) || (size_t)bs > (size_t)___U32VECTORSIZE(ol)) return 0u; return kont_spsc_dispatch_memo_graft_batch(p, x, md, qm, ___CAST(const uint32_t*, ___BODY_AS(t4b, ___tU32VECTOR)), bs, mw, ___CAST(uint32_t*, ___BODY_AS(ot, ___tU32VECTOR)), ___CAST(uint32_t*, ___BODY_AS(ol, ___tU32VECTOR))); }"
    "static int32_t kont_spsc_stats_shim(kont_spsc_pool_t *p, ___SCMOBJ out4) { if ((size_t)___U64VECTORSIZE(out4) < 4u) return 0; return kont_spsc_pool_stats(p, ___CAST(uint64_t*, ___BODY_AS(out4, ___tU64VECTOR))); }"
    "static int32_t kont_m5b_alloc_shim(uint64_t want, ___SCMOBJ out2) { if ((size_t)___U64VECTORSIZE(out2) < 2u) return 0; uint64_t ab = 0ULL; void *ptr = kont_m5b_alloc_page_buf(want, &ab); if (!ptr) return 0; uint64_t *op = ___CAST(uint64_t*, ___BODY_AS(out2, ___tU64VECTOR)); op[0]=(uint64_t)(uintptr_t)ptr; op[1]=ab; return 1; }"
    "static void kont_m5b_free_shim(uint64_t addr) { kont_m5b_free_page_buf((void*)(uintptr_t)addr); }")
  (fns
    (c-kont-shm-ring-create           (nonnull-char-string unsigned-int32 unsigned-int32 unsigned-int32) kont_shm_ring_t* "kont_shm_ring_create")
    (c-kont-shm-ring-open             (nonnull-char-string) kont_shm_ring_t* "kont_shm_ring_open")
    (c-kont-shm-ring-close            (kont_shm_ring_t* int32) void "kont_shm_ring_close")
    (c-kont-shm-ring-region-id        (kont_shm_ring_t*) unsigned-int32 "kont_shm_ring_region_id")
    (c-kont-shm-ring-n-slots          (kont_shm_ring_t*) unsigned-int32 "kont_shm_ring_n_slots")
    (c-kont-shm-ring-slot-bytes       (kont_shm_ring_t*) unsigned-int32 "kont_shm_ring_slot_bytes")
    (c-kont-shm-ring-data-offset      (kont_shm_ring_t*) unsigned-int64 "kont_shm_ring_data_offset")
    (c-kont-shm-ring-slot-file-offset (kont_shm_ring_t* unsigned-int32) unsigned-int64 "kont_shm_ring_slot_file_offset")
    (c-kont-shm-ring-slot-ptr-addr    (kont_shm_ring_t* unsigned-int32) unsigned-int64 "kont_shm_slot_ptr_addr_shim")
    (c-kont-shm-ring-acquire-write    (kont_shm_ring_t* scheme-object) int32 "kont_shm_acquire_write_shim")
    (c-kont-shm-ring-write-seal       (kont_shm_ring_t* unsigned-int32 unsigned-int64 scheme-object unsigned-int32 unsigned-int32 unsigned-int32 int32 scheme-object) int32 "kont_shm_write_seal_shim")
    (c-kont-shm-ring-fill-seal        (kont_shm_ring_t* unsigned-int32 unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 int32 scheme-object) int32 "kont_shm_fill_seal_shim")
    (c-kont-shm-ring-seal-raw         (kont_shm_ring_t* unsigned-int32 unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 int32 scheme-object) int32 "kont_shm_seal_raw_shim")
    (c-kont-shm-ring-abort-write      (kont_shm_ring_t* unsigned-int32 unsigned-int64) int32 "kont_shm_ring_abort_write")
    (c-kont-shm-ring-try-pin          (kont_shm_ring_t* unsigned-int32 unsigned-int64) int32 "kont_shm_ring_try_pin")
    (c-kont-shm-ring-unpin            (kont_shm_ring_t* unsigned-int32 int32) int32 "kont_shm_ring_unpin")
    (c-kont-shm-ring-try-recycle      (kont_shm_ring_t* unsigned-int32) int32 "kont_shm_ring_try_recycle")
    (c-kont-shm-ring-reclaim-unpinned (kont_shm_ring_t*) unsigned-int32 "kont_shm_ring_reclaim_unpinned")
    (c-kont-shm-ring-read-copy        (kont_shm_ring_t* unsigned-int32 unsigned-int64 scheme-object unsigned-int32) int32 "kont_shm_read_copy_shim")
    (c-kont-shm-ring-verify-digest64  (kont_shm_ring_t* unsigned-int32 unsigned-int64 unsigned-int64 int32) int32 "kont_shm_ring_verify_digest64")
    (c-kont-shm-ring-slot-payload-len (kont_shm_ring_t* unsigned-int32) unsigned-int32 "kont_shm_ring_slot_payload_len")
    (c-kont-shm-ring-slot-word        (kont_shm_ring_t* unsigned-int32) unsigned-int64 "kont_shm_ring_slot_word")
    (c-kont-shm-digest64-u8           (scheme-object unsigned-int32) unsigned-int64 "kont_shm_digest64_u8_shim")
    (c-kont-shm-digest64-scalar-u8    (scheme-object unsigned-int32) unsigned-int64 "kont_shm_digest64_scalar_u8_shim")
    (c-kont-shm-digest-is-hw          () int32 "kont_shm_digest_is_hw")
    (c-kont-shm-four-domain-reclaimable (unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64) int32 "kont_shm_four_domain_reclaimable")
    (c-kont-shm-ring-stats            (kont_shm_ring_t* scheme-object) int32 "kont_shm_stats_shim")
    ;; H10a single-crossing batch SHM ops
    (c-kont-shm-seal-raw-batch        (kont_shm_ring_t* unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 int32 scheme-object) int32 "kont_shm_seal_raw_batch_shim")
    (c-kont-shm-fill-batch            (kont_shm_ring_t* unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 int32 scheme-object) int32 "kont_shm_fill_batch_shim")
    (c-kont-shm-consume-batch         (kont_shm_ring_t* unsigned-int32 scheme-object int32 int32) unsigned-int32 "kont_shm_consume_batch_shim")
    ;; H8 direct C11 off-heap striped TCP + OpenSSL 3 AES-256-GCM AEAD engine
    (c-kont-oh-aead-available         () int32 "kont_offheap_aead_available")
    (c-kont-oh-aead-version-num       () unsigned-int32 "kont_offheap_aead_version_num")
    (c-kont-oh-srv-create             (nonnull-char-string unsigned-int32 kont_shm_ring_t* scheme-object int32 int32 int32) kont_offheap_server_t* "kont_oh_srv_create_shim")
    (c-kont-oh-srv-port               (kont_offheap_server_t* unsigned-int32) unsigned-int16 "kont_offheap_server_port")
    (c-kont-oh-srv-n-lanes            (kont_offheap_server_t*) unsigned-int32 "kont_offheap_server_n_lanes")
    (c-kont-oh-srv-wait-recv          (kont_offheap_server_t* unsigned-int64 unsigned-int32) int32 "kont_offheap_server_wait_recv")
    (c-kont-oh-srv-stats              (kont_offheap_server_t* scheme-object) int32 "kont_oh_srv_stats_shim")
    (c-kont-oh-srv-destroy            (kont_offheap_server_t*) void "kont_offheap_server_destroy")
    (c-kont-oh-cli-connect            (nonnull-char-string scheme-object unsigned-int32 kont_shm_ring_t* scheme-object int32 int32) kont_offheap_client_t* "kont_oh_cli_conn_shim")
    (c-kont-oh-cli-send-batch         (kont_offheap_client_t* unsigned-int32 scheme-object unsigned-int32 int32) int32 "kont_oh_cli_send_batch_shim")
    (c-kont-oh-cli-flush              (kont_offheap_client_t* unsigned-int32) int32 "kont_offheap_client_flush")
    (c-kont-oh-cli-stats              (kont_offheap_client_t* scheme-object) int32 "kont_oh_cli_stats_shim")
    (c-kont-oh-cli-close              (kont_offheap_client_t*) void "kont_offheap_client_close")
    ;; H8b HKDF-SHA256 session KDF, CSPRNG, 3-tier selector & H5b-par multi-core batch ops
    (c-kont-oh-random-bytes           (scheme-object unsigned-int32) int32 "kont_oh_random_bytes_shim")
    (c-kont-oh-hkdf-sha256            (scheme-object scheme-object scheme-object scheme-object unsigned-int32) int32 "kont_oh_hkdf_shim")
    (c-kont-oh-derive-session-key     (scheme-object unsigned-int64 nonnull-char-string nonnull-char-string scheme-object scheme-object scheme-object) int32 "kont_oh_derive_key_shim")
    (c-kont-oh-hkdf-selftest          () int32 "kont_oh_hkdf_selftest")
    (c-kont-oh-select-tier            (int32 int32 int32 int32 int32 unsigned-int32 unsigned-int32) int32 "kont_oh_select_tier")
    (c-kont-shm-fill-batch-par        (kont_shm_ring_t* unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 int32 unsigned-int32 scheme-object) int32 "kont_shm_fill_batch_par_shim")
    (c-kont-shm-consume-batch-par     (kont_shm_ring_t* unsigned-int32 scheme-object int32 int32 unsigned-int32) unsigned-int32 "kont_shm_consume_batch_par_shim")
    (c-kont-shm-copy-from-addr-seal   (kont_shm_ring_t* unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32 int32 scheme-object) int32 "kont_shm_copy_from_addr_shim")
    (c-kont-shm-copy-to-addr          (kont_shm_ring_t* unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int32) int32 "kont_shm_ring_copy_to_addr")
    ;; H13a dynamic atomic work-stealing batch ops & adaptive worker governor
    (c-kont-oh-par-choose-workers     (unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) unsigned-int32 "kont_oh_par_choose_workers")
    (c-kont-shm-fill-batch-adaptive   (kont_shm_ring_t* unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32 int32 unsigned-int32 unsigned-int32 scheme-object) int32 "kont_shm_fill_batch_adaptive_shim")
    (c-kont-shm-consume-batch-adaptive (kont_shm_ring_t* unsigned-int32 scheme-object int32 int32 unsigned-int32 unsigned-int32) unsigned-int32 "kont_shm_consume_batch_adaptive_shim")
    (c-kont-shm-par-pool-stats        (scheme-object) int32 "kont_shm_par_pool_stats_shim")
    ;; H14a bi-temporal Causal Merkle KV-Prefix DAG primitives
    (c-kont-mkv-should-probe          (unsigned-int32) int32 "kont_merkle_kv_should_probe")
    (c-kont-mkv-compute-chain         (unsigned-int64 unsigned-int32 unsigned-int32 scheme-object scheme-object scheme-object) int32 "kont_mkv_compute_chain_shim")
    (c-kont-mkv-first-divergence      (scheme-object scheme-object unsigned-int32) unsigned-int32 "kont_mkv_first_div_shim")
    (c-kont-mkv-valid-prefix-len      (scheme-object scheme-object unsigned-int32 unsigned-int64 unsigned-int64) unsigned-int32 "kont_mkv_valid_prefix_shim")
    ;; H15 wait-free atomic 64-bit branch lease table & H14b suffix/peer helpers
    (c-kont-bs-table-create           (unsigned-int32) kont_bs_table_t* "kont_bs_table_create")
    (c-kont-bs-table-destroy          (kont_bs_table_t*) void "kont_bs_table_destroy")
    (c-kont-bs-table-n-slots          (kont_bs_table_t*) unsigned-int32 "kont_bs_table_n_slots")
    (c-kont-bs-slot-park              (kont_bs_table_t* unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int32 unsigned-int32 scheme-object scheme-object) int32 "kont_bs_park_shim")
    (c-kont-bs-slot-mark-dirty        (kont_bs_table_t* unsigned-int32) int32 "kont_bs_slot_mark_dirty")
    (c-kont-bs-slot-try-local-resume  (kont_bs_table_t* unsigned-int32 unsigned-int64 scheme-object) int32 "kont_bs_resume_shim")
    (c-kont-bs-slot-try-steal         (kont_bs_table_t* unsigned-int32 unsigned-int64 unsigned-int64 scheme-object scheme-object) int32 "kont_bs_steal_shim")
    (c-kont-bs-slot-accept-result     (kont_bs_table_t* unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 unsigned-int32 unsigned-int64 scheme-object) int32 "kont_bs_accept_shim")
    (c-kont-bs-slot-cancel-race       (kont_bs_table_t* unsigned-int32 unsigned-int64) int32 "kont_bs_slot_cancel_race")
    (c-kont-bs-table-reclaim-expired  (kont_bs_table_t* unsigned-int64) unsigned-int32 "kont_bs_table_reclaim_expired")
    (c-kont-bs-slot-word              (kont_bs_table_t* unsigned-int32) unsigned-int64 "kont_bs_slot_word")
    (c-kont-bs-table-stats            (kont_bs_table_t* scheme-object) int32 "kont_bs_stats_shim")
    (c-kont-bs-plan-suffix            (unsigned-int32 unsigned-int32 scheme-object) int32 "kont_bs_plan_suffix_shim")
    (c-kont-bs-select-best-peer       (unsigned-int32 scheme-object scheme-object scheme-object) int32 "kont_bs_select_peer_shim")
    ;; H17 single-flight continuation forest & H16a pluggable transport ABI
    (c-kont-sf-make-decode-flags      (int32 int32 unsigned-int32) unsigned-int32 "kont_sf_make_decode_flags")
    (c-kont-sf-eligible               (int32 int32) int32 "kont_sf_eligible")
    (c-kont-sf-valid-retraction       (unsigned-int64 unsigned-int64 unsigned-int64 unsigned-int64) int32 "kont_sf_valid_under_retraction")
    (c-kont-sf-compute-key            (scheme-object unsigned-int64 unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int64 unsigned-int64 scheme-object) int32 "kont_sf_compute_key_shim")
    (c-kont-tp-probe-host-caps        (scheme-object) int32 "kont_tp_probe_caps_shim")
    (c-kont-tp-select-driver          (int32 int32 scheme-object int32 unsigned-int32 unsigned-int32) int32 "kont_tp_select_driver_shim")
    (c-kont-tp-driver-name            (int32) nonnull-char-string "kont_tp_driver_name")
    ;; H19 algebraic speculative memo-tree & H20a attention-sink KV paging
    (c-kont-smt-create                (unsigned-int32 unsigned-int32) kont_smt_index_t* "kont_smt_create")
    (c-kont-smt-destroy               (kont_smt_index_t*) void "kont_smt_destroy")
    (c-kont-smt-record                (kont_smt_index_t* unsigned-int64 unsigned-int32 unsigned-int64 unsigned-int64 scheme-object unsigned-int32) int32 "kont_smt_record_shim")
    (c-kont-smt-graft                 (kont_smt_index_t* unsigned-int64 unsigned-int32 scheme-object unsigned-int32 scheme-object) unsigned-int32 "kont_smt_graft_shim")
    (c-kont-smt-retract               (kont_smt_index_t* unsigned-int64 unsigned-int64) unsigned-int32 "kont_smt_retract_zones")
    (c-kont-smt-stats                 (kont_smt_index_t* scheme-object) int32 "kont_smt_stats_shim")
    (c-kont-smt-choose-draft-len      (unsigned-int32 unsigned-int32 int32 unsigned-int64 unsigned-int64 unsigned-int32 unsigned-int32 unsigned-int32) unsigned-int32 "kont_smt_choose_draft_len")
    (c-kont-smt-verify-greedy         (scheme-object scheme-object unsigned-int32) unsigned-int32 "kont_smt_verify_shim")
    (c-kont-kv-plan-sink-paging       (unsigned-int32 unsigned-int32 unsigned-int32 int32 scheme-object) int32 "kont_kv_sink_plan_shim")
    ;; M1/M2/M3a Apple Silicon platform topology, QoS, H21 compaction & H22 cascade
    (c-kont-platform-name             () nonnull-char-string "kont_platform_name")
    (c-kont-silicon-align-up          (unsigned-int64 unsigned-int64) unsigned-int64 "kont_silicon_align_up")
    (c-kont-silicon-probe-u64         (scheme-object) int32 "kont_sil_probe_u64_shim")
    (c-kont-silicon-choose-workers    (scheme-object unsigned-int32 unsigned-int32 unsigned-int64) unsigned-int32 "kont_sil_choose_workers_shim")
    (c-kont-silicon-apply-lane-qos    (unsigned-int32) int32 "kont_silicon_apply_lane_qos")
    (c-kont-silicon-current-qos       () unsigned-int32 "kont_silicon_current_qos_class")
    (c-kont-h21-compact-draft         (scheme-object unsigned-int32 scheme-object unsigned-int32 unsigned-int32 scheme-object scheme-object) int32 "kont_h21_compact_shim")
    (c-kont-h21-verify-compacted      (scheme-object scheme-object unsigned-int32) unsigned-int32 "kont_h21_verify_shim")
    (c-kont-h22-select-cascade-stage  (int32 int32 unsigned-int32 unsigned-int32 unsigned-int32 unsigned-int32) unsigned-int32 "kont_h22_select_cascade_stage")
    ;; M4/M5a/M8/M9a adaptive spin-barrier, dual L2 partition, 16KiB bytesNoCopy & batch graft
    (c-kont-smt-graft-batch           (kont_smt_index_t* unsigned-int64 unsigned-int32 scheme-object unsigned-int32 unsigned-int32 scheme-object scheme-object) unsigned-int32 "kont_smt_graft_batch_shim")
    (c-kont-shm-par-barrier-stats     (scheme-object) int32 "kont_shm_par_bar_stats_shim")
    (c-kont-m4-partition-dual-cluster (unsigned-int32 unsigned-int32 unsigned-int32 scheme-object) int32 "kont_m4_part_shim")
    (c-kont-m4-pick-cluster-cursor    (unsigned-int32 unsigned-int32 unsigned-int32) int32 "kont_m4_pick_cluster_cursor")
    (c-kont-m5-bytes-nocopy-eligible  (unsigned-int64 unsigned-int64 unsigned-int64) int32 "kont_m5_bytes_nocopy_eligible")
    (c-kont-m8-triple-overlap-ns      (unsigned-int64 unsigned-int64 unsigned-int64) unsigned-int64 "kont_m8_triple_overlap_wave_ns")
    ;; M7 16KiB-page wait-free SPSC worker ring & M5b native page buffer
    (c-kont-spsc-pool-create          (unsigned-int32 unsigned-int32 unsigned-int32) kont_spsc_pool_t* "kont_spsc_pool_create")
    (c-kont-spsc-pool-destroy         (kont_spsc_pool_t*) void "kont_spsc_pool_destroy")
    (c-kont-spsc-pool-mailbox-addr    (kont_spsc_pool_t*) unsigned-int64 "kont_spsc_pool_mailbox_addr")
    (c-kont-spsc-pool-n-workers       (kont_spsc_pool_t*) unsigned-int32 "kont_spsc_pool_n_workers")
    (c-kont-spsc-dispatch-noop        (kont_spsc_pool_t*) int32 "kont_spsc_dispatch_noop")
    (c-kont-spsc-dispatch-hash-u32    (kont_spsc_pool_t* scheme-object unsigned-int32 unsigned-int32 scheme-object) int32 "kont_spsc_hash_shim")
    (c-kont-spsc-dispatch-memo-batch  (kont_spsc_pool_t* kont_smt_index_t* unsigned-int64 unsigned-int32 scheme-object unsigned-int32 unsigned-int32 scheme-object scheme-object) unsigned-int32 "kont_spsc_graft_batch_shim")
    (c-kont-spsc-pool-stats           (kont_spsc_pool_t* scheme-object) int32 "kont_spsc_stats_shim")
    (c-kont-m5b-alloc-page-buf        (unsigned-int64 scheme-object) int32 "kont_m5b_alloc_shim")
    (c-kont-m5b-free-page-buf         (unsigned-int64) void "kont_m5b_free_shim")
    (c-kont-m8-overlap-saved-ns       (unsigned-int64 unsigned-int64 unsigned-int64) unsigned-int64 "kont_m8_overlap_saved_ns")))
