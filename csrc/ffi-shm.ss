;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Domain-pure FFI bindings for Same-Host Zero-Copy POSIX `mmap`/SHM Off-Heap
;;; Arena Slab Ring (`csrc/ffi-shm.ss`, Lever H5, Lever E compliant).
;;; Imported exclusively by `:tao3k/kontinuum/server/actor-protocol/shm-slab-lane`
;;; so edits trigger zero rebuild cascade across engine/HTTP modules.

(import :tao3k/kontinuum/csrc/ffi-syntax)

(define-c-ffi "tao3k/kontinuum/csrc/ffi-shm#"
  (headers "kont_shm_slab_ring.h")
  (ptr-types kont_shm_ring_t)
  (decls
    "static int32_t kont_shm_acquire_write_shim(kont_shm_ring_t *r, ___SCMOBJ out_u64) { if ((size_t)___U64VECTORSIZE(out_u64) < 2u) return 0; uint32_t sl = 0u; uint64_t ep = 0ULL; int32_t ok = kont_shm_ring_acquire_write(r, &sl, &ep); uint64_t *op = ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR)); op[0] = (uint64_t)sl; op[1] = ep; return ok; }"
    "static int32_t kont_shm_write_seal_shim(kont_shm_ring_t *r, uint32_t slot, uint64_t epoch, ___SCMOBJ src_u8, uint32_t len, uint32_t sid, uint32_t bidx, int32_t digest, ___SCMOBJ out_u64) { if ((size_t)len > (size_t)___U8VECTORSIZE(src_u8) || (size_t)___U64VECTORSIZE(out_u64) < 1u) return 0; const uint8_t *sp = (len > 0u) ? ___CAST(const uint8_t*, ___BODY_AS(src_u8, ___tU8VECTOR)) : NULL; uint64_t dig = 0ULL; int32_t ok = kont_shm_ring_write_and_seal(r, slot, epoch, sp, len, sid, bidx, digest, &dig); ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))[0] = dig; return ok; }"
    "static int32_t kont_shm_fill_seal_shim(kont_shm_ring_t *r, uint32_t slot, uint64_t epoch, uint32_t seed, uint32_t len, uint32_t sid, uint32_t bidx, int32_t digest, ___SCMOBJ out_u64) { if ((size_t)___U64VECTORSIZE(out_u64) < 1u) return 0; uint64_t dig = 0ULL; int32_t ok = kont_shm_ring_fill_pattern_and_seal(r, slot, epoch, seed, len, sid, bidx, digest, &dig); ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))[0] = dig; return ok; }"
    "static int32_t kont_shm_seal_raw_shim(kont_shm_ring_t *r, uint32_t slot, uint64_t epoch, uint32_t len, uint32_t sid, uint32_t bidx, int32_t digest, ___SCMOBJ out_u64) { if ((size_t)___U64VECTORSIZE(out_u64) < 1u) return 0; uint64_t dig = 0ULL; int32_t ok = kont_shm_ring_seal_raw(r, slot, epoch, len, sid, bidx, digest, &dig); ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))[0] = dig; return ok; }"
    "static int32_t kont_shm_read_copy_shim(kont_shm_ring_t *r, uint32_t slot, uint64_t epoch, ___SCMOBJ dst_u8, uint32_t max_len) { if ((size_t)max_len > (size_t)___U8VECTORSIZE(dst_u8)) return -1; uint8_t *dp = (max_len > 0u) ? ___CAST(uint8_t*, ___BODY_AS(dst_u8, ___tU8VECTOR)) : NULL; uint32_t got = 0u; if (!kont_shm_ring_read_copy(r, slot, epoch, dp, max_len, &got)) return -1; return (int32_t)got; }"
    "static uint64_t kont_shm_digest64_u8_shim(___SCMOBJ src_u8, uint32_t len) { if ((size_t)len > (size_t)___U8VECTORSIZE(src_u8)) return 0ULL; const uint8_t *sp = (len > 0u) ? ___CAST(const uint8_t*, ___BODY_AS(src_u8, ___tU8VECTOR)) : NULL; return kont_shm_digest64_bytes(sp, (size_t)len); }"
    "static uint64_t kont_shm_digest64_scalar_u8_shim(___SCMOBJ src_u8, uint32_t len) { if ((size_t)len > (size_t)___U8VECTORSIZE(src_u8)) return 0ULL; const uint8_t *sp = (len > 0u) ? ___CAST(const uint8_t*, ___BODY_AS(src_u8, ___tU8VECTOR)) : NULL; return kont_shm_digest64_scalar_ref(sp, (size_t)len); }"
    "static int32_t kont_shm_stats_shim(kont_shm_ring_t *r, ___SCMOBJ out_u64) { if ((size_t)___U64VECTORSIZE(out_u64) < 6u) return 0; return kont_shm_ring_stats(r, ___CAST(uint64_t*, ___BODY_AS(out_u64, ___tU64VECTOR))); }"
    "static uint64_t kont_shm_slot_ptr_addr_shim(kont_shm_ring_t *r, uint32_t slot) { return (uint64_t)(uintptr_t)kont_shm_ring_slot_ptr(r, slot); }")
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
    (c-kont-shm-ring-stats            (kont_shm_ring_t* scheme-object) int32 "kont_shm_stats_shim")))
