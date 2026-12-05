/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Lever H17 (Composite Single-Flight SHA-256 Key) & Lever H16a (Pluggable
 * Kernel-Bypass Off-Heap Transport ABI Runtime Adapter)
 * (`csrc/core/single_flight_and_transport.c`).
 *
 * Pure POSIX C11 — reuses `kont_oh_sha256` and `kont_offheap_*` with zero
 * `-lcrypto` / `-luring` / `-libverbs` static link dependencies.
 */

#include "kont_single_flight.h"
#include "kont_shm_offheap_io.h"

#include <string.h>

int32_t kont_sf_compute_key(const uint8_t zone_root32[32], uint64_t edb_digest,
                            uint64_t model_digest, uint32_t quant_mode,
                            uint32_t decode_flags, uint64_t seed, uint64_t fact_kt,
                            uint8_t out_key32[32]) {
    if (!zone_root32 || !out_key32) {
        return 0;
    }
    static const uint8_t dom[10] = {
        'k', 'o', 'n', 't', '-', 's', 'f', '-', 'v', '1'
    };
    /* Fixed 82-byte domain-separated preimage: zero concatenation ambiguity. */
    uint8_t buf[82];
    memcpy(buf + 0u, dom, 10u);
    memcpy(buf + 10u, zone_root32, 32u);
    kont_oh_write_u64_be(buf + 42u, edb_digest);
    kont_oh_write_u64_be(buf + 50u, model_digest);
    kont_oh_write_u32_be(buf + 58u, quant_mode);
    kont_oh_write_u32_be(buf + 62u, decode_flags);
    kont_oh_write_u64_be(buf + 66u, seed);
    kont_oh_write_u64_be(buf + 74u, fact_kt);
    kont_oh_sha256(buf, sizeof(buf), out_key32);
    return 1;
}

/* --- Lever H16a: Built-in POSIX Striped TCP AES-256-GCM Transport Driver --- */

static int32_t posix_tcp_probe(kont_tp_caps_t *out) {
    if (!out) return 0;
    int32_t aead = kont_offheap_aead_available() ? 1 : 0;
    int32_t hkdf = kont_oh_hkdf_selftest() ? 1 : 0;
    out->present = 1;
    /* OpenSSL 3 single-image provenance & NIST SP 800-38D TC14 KAT are enforced
     * inside `kont_offheap_aead_available()`; standalone HKDF RFC A.1 KAT in `hkdf`. */
    out->provenance_ok = aead;
    out->kat_ok = (aead && hkdf) ? 1 : 0;
    out->aead_ok = aead;
    return 1;
}

static int32_t posix_tcp_reg_ring(kont_shm_ring_t *ring, void **out_mr) {
    if (!ring || !out_mr) return 0;
    *out_mr = (void *)ring;
    return 1;
}

static void posix_tcp_unreg_ring(void *mr) {
    (void)mr;
}

static int32_t posix_tcp_send_batch(void *conn, uint32_t count, const uint64_t *in_4n,
                                    uint32_t stream_id, int32_t unpin_mode) {
    return kont_offheap_client_send_batch((kont_offheap_client_t *)conn, count, in_4n,
                                          stream_id, unpin_mode);
}

static int32_t posix_tcp_flush(void *conn, uint32_t timeout_ms) {
    return kont_offheap_client_flush((kont_offheap_client_t *)conn, timeout_ms);
}

static const kont_oh_transport_ops_t g_posix_tcp_ops = {
    KONT_TP_ABI_VERSION,
    KONT_TP_POSIX_TCP_AEAD,
    "posix-striped-tcp-aes256gcm",
    posix_tcp_probe,
    posix_tcp_reg_ring,
    posix_tcp_unreg_ring,
    posix_tcp_send_batch,
    posix_tcp_flush
};

const kont_oh_transport_ops_t *kont_tp_posix_tcp_ops(void) {
    return &g_posix_tcp_ops;
}

int32_t kont_tp_probe_host_caps(int32_t out12[12]) {
    if (!out12) return 0;
    memset(out12, 0, 12u * sizeof(int32_t));
    /* Slots [0..3]: RDMA-over-TB5 / InfiniBand (explicit plugin required; never RTLD_DEFAULT). */
    /* Slots [4..7]: Linux io_uring + kTLS (not present on Darwin / unconfigured host). */
    /* Slots [8..11]: Built-in POSIX striped TCP + isolated OpenSSL 3 AES-256-GCM. */
    kont_tp_caps_t tcp = {0, 0, 0, 0};
    posix_tcp_probe(&tcp);
    out12[8]  = tcp.present;
    out12[9]  = tcp.provenance_ok;
    out12[10] = tcp.kat_ok;
    out12[11] = tcp.aead_ok;
    return 1;
}

const char *kont_tp_driver_name(int32_t driver_id) {
    switch (driver_id) {
        case KONT_TP_SHM_BATCH:      return "shm-batch";
        case KONT_TP_RDMA_TB5:       return "rdma-tb5";
        case KONT_TP_IO_URING_KTLS:  return "io-uring-ktls";
        case KONT_TP_POSIX_TCP_AEAD: return "posix-striped-tcp-aes256gcm";
        case KONT_TP_MTLS_BIT31:     return "mtls-bit31";
        default:                     return "reject-no-aead";
    }
}
