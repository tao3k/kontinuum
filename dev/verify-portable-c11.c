/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Standalone Portable C11 & Tri-Backend Interconnect Header ABI Verifier
 * (`dev/verify-portable-c11.c`, strictly outside `csrc/` so `csrc/` keeps 0 `.c` files).
 *
 * Compiled twice by `just verify-portable-c11`:
 *   1. Portable zero-driver POSIX C11 (`-std=c11 -Wall -Wextra -Werror`)
 *   2. Real Verbs + Ascend P2P ABI (`-DKONTINUUM_HAVE_VERBS -DKONTINUUM_HAVE_ASCEND_P2P`
 *      linked against macOS `-lrdma` or Linux `-libverbs` when host headers are present).
 */

#include <assert.h>
#include <stdio.h>

#include "kont_container_bounds.h"
#include "kont_gpu_device.h"
#include "kont_gpu_dispatch.h"
#include "kont_hotpath_kernels.h"
#include "kont_interconnect_actuator.h"
#include "kont_proof_kernel_actuator.h"
#include "kont_silicon_concurrency.h"

_Static_assert(sizeof(kont_gpu_dispatch_t) == 256u, "256B blind GPU dispatch tape");
_Static_assert(sizeof(kont_ic_desc_t) == 16u, "16B blind interconnect descriptor");
_Static_assert(offsetof(kont_ic_ring_t, mmio_doorbells) == KONT_IC_RING_TELEM_OFF,
               "mmio_doorbells pinned at offset 384");
_Static_assert(offsetof(kont_ic_ring_t, rx_wrs_posted) == KONT_IC_RING_TELEM_OFF + 24u,
               "rx_wrs_posted pinned at offset 408");
_Static_assert(sizeof(kont_ic_qp_cmd_t) == 64u &&
                   offsetof(kont_ic_qp_mailbox_t, peer_cmds) == 160u,
               "QP mailbox layout");

int main(void) {
    /* 1. Bounds, proof-kernel bitmask gates & container-capacity C11 contracts */
    assert(kont_pk_obl_affected_fx(6, 4) == 1 && kont_pk_obl_affected_fx(6, 8) == 0);
    assert(kont_pk_close_pending_fx(0xF, 0xF, 0x8, 0x8) == 0xF);
    assert(kont_pk_close_pending_fx(0xF, 0xF, 0x8, 0x0) == 0);
    uint64_t pk_words[4] = {1u, 6u, 4u, 8u};
    assert(kont_pk_pending_u64v_fx(pk_words, 4, 4) == 6);
    assert(kont_gguf_cursor_can_advance(16, 64, 48) == 1);
    assert(kont_gguf_cursor_can_advance(16, 64, 49) == 0);
    assert(kont_m16_bpe_heap_cap_sufficient(32, 93) == 1);
    assert(kont_m16_bpe_heap_cap_sufficient(32, 10) == 0);

    /* 2. 32:1 C11 chained-WR deferred doorbell & monotonic QP mailbox state machine */
    kont_ic_handle_t *h = kont_ic_open(KONT_IC_PROV_STILL_LOOPBACK, "", 10);
    assert(h != NULL);
    for (uint32_t i = 0u; i < 31u; ++i) {
        assert(kont_ic_post_tx(h, KONT_IC_POST_DEFER_DOORBELL, 0u, 0x100000u, 4096u, i) == KONT_IC_OK);
    }
    assert(atomic_load(&h->ring->mmio_doorbells) == 0u &&
           atomic_load(&h->ring->wrs_posted) == 31u);
    assert(kont_ic_post_tx(h, 0u, 0u, 0x100000u, 4096u, 31u) == KONT_IC_OK);
    assert(atomic_load(&h->ring->mmio_doorbells) == 1u &&
           atomic_load(&h->ring->wrs_posted) == 32u &&
           atomic_load(&h->ring->coalesced_flushes) == 1u);
    /* Verify bounded <=32 CQE harvest preserves all 32 ticket IDs + 10-QP & bounds gates. */
    uint32_t tkts[32], sts[32];
    assert(kont_ic_harvest_cq(h, 32, tkts, sts) == 32);
    for (uint32_t i = 0u; i < 32u; ++i) {
        assert(tkts[i] == i && sts[i] == KONT_IC_OK);
    }
    assert(kont_ic_post_tx(h, 0u, KONT_IC_MAX_UC_QPS, 0x100000u, 4096u, 99u) ==
           KONT_IC_ERR_QP_CAP_EVICT);
    assert(kont_ic_post_tx(h, 0u, 0u, KONT_IC_ARENA_TOTAL_BYTES, 4096u, 100u) ==
           KONT_IC_ERR_INTEGRITY);
    /* Verify two-sided UC exact-bucket RX refill (`TX_len == RX_len`, 0 new FFI exports). */
    assert(kont_ic_post_tx(h, KONT_IC_POST_RX_REFILL | 0u, 0u, 0x180000u, 4096u, 1u) == KONT_IC_OK);
    assert(kont_ic_post_tx(h, KONT_IC_POST_RX_REFILL | 1u, 0u, 0x600000u, 65536u, 2u) == KONT_IC_OK);
    assert(kont_ic_post_tx(h, KONT_IC_POST_RX_REFILL | 2u, 0u, 0xD00000u, 1048576u, 3u) == KONT_IC_OK);
    assert(kont_ic_post_tx(h, KONT_IC_POST_RX_REFILL | 3u, 0u, 0x1800000u, 8388608u, 4u) == KONT_IC_OK);
    assert(atomic_load(&h->ring->rx_wrs_posted) == 4u);
    /* Mismatched RX frame length (4095 != 4096) & >=10 QP overflow must fail closed. */
    assert(kont_ic_post_tx(h, KONT_IC_POST_RX_REFILL | 0u, 0u, 0x180000u, 4095u, 5u) ==
           KONT_IC_ERR_INTEGRITY);
    assert(kont_ic_post_tx(h, KONT_IC_POST_RX_REFILL | 0u, KONT_IC_MAX_UC_QPS, 0x180000u, 4096u, 6u) ==
           KONT_IC_ERR_QP_CAP_EVICT);
    assert(atomic_load(&h->ring->rx_wrs_posted) == 4u);

    kont_ic_qp_cmd_t cmd;
    memset(&cmd, 0, sizeof(cmd));
    cmd.magic         = KONT_IC_QP_CMD_MAGIC;
    cmd.remote_qpn    = 0x201u;
    cmd.remote_psn    = 7u;
    cmd.path_mtu      = 5u;
    cmd.connect_epoch = 1u;
    cmd.target_state  = KONT_IC_QP_STATE_RTS;
    assert(kont_ic_write_slice(h, KONT_IC_QP_MBOX_OFF + 160u, (const uint8_t *)&cmd, 64u) == 0);
    /* Direct RESET -> RTS transition must be rejected Fail-Closed. */
    assert(kont_ic_post_tx(h, KONT_IC_POST_QP_CONNECT, 0u, KONT_IC_QP_MBOX_OFF + 160u, 64u, 0u) ==
           KONT_IC_ERR_INTEGRITY);
    for (uint32_t st = KONT_IC_QP_STATE_INIT; st <= KONT_IC_QP_STATE_RTS; ++st) {
        cmd.target_state = st;
        assert(kont_ic_write_slice(h, KONT_IC_QP_MBOX_OFF + 160u, (const uint8_t *)&cmd, 64u) == 0);
        assert(kont_ic_post_tx(h, KONT_IC_POST_QP_CONNECT, 0u, KONT_IC_QP_MBOX_OFF + 160u, 64u, 0u) ==
               KONT_IC_OK);
    }
    uint32_t cur_st = 0u;
    assert(kont_ic_read_slice(h, KONT_IC_QP_MBOX_OFF + 112u, (uint8_t *)&cur_st, 4u) == 0 &&
           cur_st == KONT_IC_QP_STATE_RTS);
    kont_ic_close(h);

#if defined(KONTINUUM_HAVE_VERBS) && defined(KONTINUUM_HAVE_ASCEND_P2P)
    /* 3. Real Verbs (macOS librdma / Linux libibverbs) & Ascend P2P capability probe */
    uint8_t probe_buf[512];
    int32_t pn = kont_ic_probe_caps(probe_buf, (uint32_t)sizeof(probe_buf));
    assert(pn >= 8 && probe_buf[0] == 'K' && (probe_buf[5] & 3u) == 3u);
    kont_ic_handle_t *vh = kont_ic_open(KONT_IC_PROV_IBVERBS_UC, "", 10);
    assert(vh != NULL);
    kont_ic_close(vh);
    puts("TRI_BACKEND_VERBS_AND_ASCEND_HEADER_ABI_OK");
#else
    puts("PORTABLE_C11_HEADERS_AND_BOUNDARY_OK (0 .c files in csrc/, 256B GPU tape, 32:1 C11 chained-WR, QP mailbox & bounds verified)");
#endif
    return 0;
}
