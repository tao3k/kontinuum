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
  (headers "kont_shm_slab_ring.h" "kont_shm_offheap_io.h")
  (ptr-types kont_shm_ring_t kont_offheap_server_t kont_offheap_client_t)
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
    "static int32_t kont_oh_cli_stats_shim(kont_offheap_client_t *c, ___SCMOBJ out_u64) { if ((size_t)___U64VECTORSIZE(out_u64) < 4u) return 0; return kont_offheap_client_stats(c, ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))); }")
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
    (c-kont-oh-cli-close              (kont_offheap_client_t*) void "kont_offheap_client_close")))
