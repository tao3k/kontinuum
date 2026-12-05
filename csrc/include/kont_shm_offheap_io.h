/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever H10a (C11 Batch SHM Slab Operations) & Lever H8 (Direct C11 Off-Heap
 * Striped TCP + OpenSSL 3 AES-256-GCM AEAD Data Lanes)
 * (`csrc/include/kont_shm_offheap_io.h`).
 *
 * Grounded in `dev/proofs/lean/ActorOffheapBioAndShmBatchSafety.lean` (8/8)
 * and CBMC (`dev/proofs/cbmc/shm-offheap-io-c11/harness.c`).
 *
 * Zero Gambit GC heap bytes touch the H8 data plane: persistent C11 `pthread`
 * workers read/write directly against page-aligned `kont_shm_slab_ring_t`
 * pointers with hardware-accelerated OpenSSL 3 `EVP_aes_256_gcm()` loaded via
 * runtime `dlopen` (zero `-lcrypto` link requirement for `verify-portable-c11`).
 */

#ifndef KONT_SHM_OFFHEAP_IO_H
#define KONT_SHM_OFFHEAP_IO_H

#include "kont_shm_slab_ring.h"

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_SHM_MAX_BATCH         256u
#define KONT_OH_MAGIC              0x4B4F4831u /* "KOH1" */
#define KONT_OH_HDR_BYTES          48u
#define KONT_OH_KEY_BYTES          32u         /* AES-256-GCM */
#define KONT_OH_NONCE_BYTES        12u         /* 96-bit [lane:16 | dir:16 | seq:64] */
#define KONT_OH_TAG_BYTES          16u         /* 128-bit GCM authentication tag */
#define KONT_OH_MAX_LANES          16u

#define KONT_OH_FLAG_AEAD_GCM      1u
#define KONT_OH_FLAG_AUDIT_CRC64   2u

#define KONT_OH_DIR_C2S            0u
#define KONT_OH_DIR_S2C            1u
#define KONT_OH_MIN_OPENSSL3_VER   0x30000000u /* OpenSSL 3.0.0+; rejects BoringSSL/LibreSSL */
#define KONT_OH_EVP_SYM_COUNT      12u

/* --- Pure CBMC-verified protocol helpers (match Lean 4 Thms 4-6) --- */

static inline void kont_oh_write_u16_be(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)(v & 0xFFu);
}

static inline void kont_oh_write_u32_be(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)((v >> 16) & 0xFFu);
    p[2] = (uint8_t)((v >> 8) & 0xFFu);
    p[3] = (uint8_t)(v & 0xFFu);
}

static inline void kont_oh_write_u64_be(uint8_t *p, uint64_t v) {
    kont_oh_write_u32_be(p, (uint32_t)(v >> 32));
    kont_oh_write_u32_be(p + 4, (uint32_t)(v & 0xFFFFFFFFULL));
}

static inline uint16_t kont_oh_read_u16_be(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0] << 8) | (uint16_t)p[1]);
}

static inline uint32_t kont_oh_read_u32_be(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8)  | (uint32_t)p[3];
}

static inline uint64_t kont_oh_read_u64_be(const uint8_t *p) {
    return (((uint64_t)kont_oh_read_u32_be(p)) << 32) |
           (uint64_t)kont_oh_read_u32_be(p + 4);
}

/* Pack 96-bit GCM nonce `[lane_id:16 | dir:16 | seqno:64]` (globally injective). */
static inline void kont_oh_pack_nonce96(uint8_t out[KONT_OH_NONCE_BYTES],
                                        uint16_t lane_id, uint16_t dir, uint64_t seqno) {
#ifdef MUTANT_NONCE_DROP_LANE
    (void)lane_id;
    kont_oh_write_u16_be(out, 0u);
#else
    kont_oh_write_u16_be(out, lane_id);
#endif
    kont_oh_write_u16_be(out + 2, dir);
    kont_oh_write_u64_be(out + 4, seqno);
}

/* Strict monotonic per-lane sequence check (rejects replays & reorder). */
static inline int32_t kont_oh_accept_seq(uint64_t *expected_seq, uint64_t pkt_seq) {
    if (!expected_seq) {
        return 0;
    }
#ifdef MUTANT_ALLOW_REPLAY
    if (pkt_seq <= *expected_seq) {
        if (pkt_seq == *expected_seq && *expected_seq < UINT64_MAX) {
            *expected_seq += 1ULL;
        }
        return 1;
    }
    return 0;
#else
    if (pkt_seq != *expected_seq || *expected_seq == UINT64_MAX) {
        return 0;
    }
    *expected_seq = pkt_seq + 1ULL;
    return 1;
#endif
}

/* Fail-closed receiver seal decision (`1` = seal slot, `0` = abort to FREE epoch+1). */
static inline int32_t kont_oh_rx_should_seal(int32_t require_aead, int32_t crypto_ready,
                                             int32_t tag_ok, int32_t digest_ok) {
#ifdef MUTANT_SEAL_BAD_TAG
    (void)tag_ok;
    if (require_aead && !crypto_ready) return 0;
    return digest_ok ? 1 : 0;
#else
    if (require_aead && (!crypto_ready || !tag_ok)) {
        return 0;
    }
    return digest_ok ? 1 : 0;
#endif
}

/* Fail-closed OpenSSL 3 EVP vtable admission (Lean 4 Thms 9-11).
 * Rejects flat global `RTLD_DEFAULT` lookup, pre-OpenSSL-3 versions (BoringSSL
 * 0x1010107f, LibreSSL 0x20000000), mixed `dladdr.dli_fbase` image provenance,
 * and failed NIST SP 800-38D AES-256-GCM Known-Answer Self-Tests (KAT). */
static inline int32_t kont_oh_evp_admit_meta(int32_t used_flat_global,
                                             uint32_t version_num,
                                             int32_t has_boringssl_sym,
                                             int32_t is_openssl3_banner,
                                             const uintptr_t sym_bases[KONT_OH_EVP_SYM_COUNT],
                                             int32_t kat_enc_ok,
                                             int32_t kat_dec_ok,
                                             int32_t kat_bad_tag_rejected) {
    if (!sym_bases) {
        return 0;
    }
#ifndef MUTANT_EVP_ALLOW_FLAT_GLOBAL
    if (used_flat_global) {
        return 0;
    }
#else
    (void)used_flat_global;
#endif
#ifndef MUTANT_EVP_ALLOW_PRE_OPENSSL3
    if (version_num < KONT_OH_MIN_OPENSSL3_VER || has_boringssl_sym || !is_openssl3_banner) {
        return 0;
    }
#else
    (void)version_num;
    (void)has_boringssl_sym;
    (void)is_openssl3_banner;
#endif
    uintptr_t base = sym_bases[0];
    if (base == (uintptr_t)0) {
        return 0;
    }
#ifndef MUTANT_EVP_ALLOW_MIXED_IMAGE
    for (uint32_t i = 1u; i < KONT_OH_EVP_SYM_COUNT; ++i) {
        if (sym_bases[i] != base) {
            return 0;
        }
    }
#endif
#ifndef MUTANT_EVP_SKIP_KAT
    if (!kat_enc_ok || !kat_dec_ok || !kat_bad_tag_rejected) {
        return 0;
    }
#else
    (void)kat_enc_ok;
    (void)kat_dec_ok;
    (void)kat_bad_tag_rejected;
#endif
    return 1;
}

/* Least-privilege RX EVP init gate (Lean 4 Thm 12). */
static inline int32_t kont_oh_rx_needs_evp(int32_t require_aead, int32_t pkt_is_aead) {
#ifdef MUTANT_EVP_INIT_ON_RAW
    (void)require_aead;
    (void)pkt_is_aead;
    return 1;
#else
    return (require_aead || pkt_is_aead) ? 1 : 0;
#endif
}

/* --- Lever H10a: Single-FFI-crossing batch SHM slab operations ---
 * Flat `uint64_t[4 * count]` record layout per slot `i`:
 *   [4*i + 0] = epoch (48-bit)
 *   [4*i + 1] = ((uint64_t)slot_idx << 32) | (uint64_t)byte_len
 *   [4*i + 2] = digest64 (4-lane hardware CRC32C-64)
 *   [4*i + 3] = block_idx
 */
int32_t kont_shm_ring_acquire_seal_raw_batch(kont_shm_ring_t *ring, uint32_t count,
                                             uint32_t byte_len, uint32_t stream_id,
                                             uint32_t base_block_idx, int32_t compute_digest,
                                             uint64_t *out_4n);
int32_t kont_shm_ring_fill_seal_batch(kont_shm_ring_t *ring, uint32_t count,
                                      uint32_t seed_base, uint32_t byte_len,
                                      uint32_t stream_id, uint32_t base_block_idx,
                                      int32_t compute_digest, uint64_t *out_4n);
uint32_t kont_shm_ring_pin_verify_unpin_batch(kont_shm_ring_t *ring, uint32_t count,
                                              const uint64_t *in_4n, int32_t require_0ulp,
                                              int32_t unpin_mode);

/* --- Lever H8: Direct C11 Off-Heap Striped TCP + AES-256-GCM AEAD Engine --- */
typedef struct kont_offheap_server kont_offheap_server_t;
typedef struct kont_offheap_client kont_offheap_client_t;

int32_t  kont_offheap_aead_available(void);
uint32_t kont_offheap_aead_version_num(void);

kont_offheap_server_t *kont_offheap_server_create(const char *bind_ip, uint32_t n_lanes,
                                                  kont_shm_ring_t *dst_ring,
                                                  const uint8_t key32[KONT_OH_KEY_BYTES],
                                                  int32_t require_aead, int32_t require_0ulp,
                                                  int32_t auto_recycle_rx);
uint16_t kont_offheap_server_port(const kont_offheap_server_t *srv, uint32_t lane_idx);
uint32_t kont_offheap_server_n_lanes(const kont_offheap_server_t *srv);
int32_t  kont_offheap_server_wait_recv(kont_offheap_server_t *srv, uint64_t target_count,
                                       uint32_t timeout_ms);
/* out5 = [recv_slabs, recv_bytes, auth_failures, digest_failures, io_errors]. */
int32_t  kont_offheap_server_stats(const kont_offheap_server_t *srv, uint64_t out5[5]);
void     kont_offheap_server_destroy(kont_offheap_server_t *srv);

kont_offheap_client_t *kont_offheap_client_connect(const char *host_ip, const uint16_t *ports,
                                                   uint32_t n_lanes, kont_shm_ring_t *src_ring,
                                                   const uint8_t key32[KONT_OH_KEY_BYTES],
                                                   int32_t use_aead, int32_t compute_0ulp);
/* Enqueue `count` sealed slots striped by `block_idx % n_lanes` (pins before I/O,
 * unconditionally unpins with `unpin_mode` after `writev` completes or errors). */
int32_t  kont_offheap_client_send_batch(kont_offheap_client_t *cli, uint32_t count,
                                        const uint64_t *in_4n, uint32_t stream_id,
                                        int32_t unpin_mode);
int32_t  kont_offheap_client_flush(kont_offheap_client_t *cli, uint32_t timeout_ms);
/* out4 = [sent_slabs, sent_bytes, tx_errors, unpinned_slabs]. */
int32_t  kont_offheap_client_stats(const kont_offheap_client_t *cli, uint64_t out4[4]);
void     kont_offheap_client_close(kont_offheap_client_t *cli);

#ifdef __cplusplus
}
#endif

#endif /* KONT_SHM_OFFHEAP_IO_H */
