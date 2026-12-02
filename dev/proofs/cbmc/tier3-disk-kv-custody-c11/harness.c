/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bit-Accurate C11 Verification Harness:
 *   Tier-3 Persistent Disk KV Custody Isolation, Fail-Closed SHA-256 Admission,
 *   Zero HBM Slab Leak on Corrupt Read, and Bounded LRU Byte Budget (`arena_disk.c`).
 *
 * CBMC_FLAGS: --bounds-check --pointer-check --signed-overflow-check --div-by-zero-check
 * CBMC_MUTANTS: MUTANT_SHARE_AUDIT_FAST_DOMAIN MUTANT_LEAK_SLAB_ON_CORRUPT_LOAD MUTANT_SKIP_PAYLOAD_DIGEST_CHECK MUTANT_EXCEED_LRU_BYTE_BUDGET
 */

#include <assert.h>
#include <stdint.h>

extern uint32_t nondet_uint32(void);
extern uint8_t  nondet_uint8(void);
extern int      nondet_int(void);

#define MAX_DISK_ENTRIES 4u
#define SLAB_BYTES       64u
#define MAX_DISK_BUDGET  (2u * SLAB_BYTES) /* max 2 slabs on disk */

typedef struct {
    uint8_t  used;
    uint8_t  custody;      /* 1 = Audit0ULP, 0 = FastCommodity */
    uint64_t domain_key;   /* Domain-separated Merkle prefix key */
    uint32_t payload_hash; /* Stored SHA-256 digest */
    uint32_t stored_data;  /* On-disk payload word */
    uint32_t lru_tick;
} disk_entry_t;

typedef struct {
    disk_entry_t entries[MAX_DISK_ENTRIES];
    uint32_t     used_bytes;
    uint32_t     tick;
    int32_t      live_hbm_slabs;
} tier3_model_t;

static uint64_t compute_domain_tag(uint8_t custody, uint32_t token_hash) {
#ifdef MUTANT_SHARE_AUDIT_FAST_DOMAIN
    (void)custody;
    return (uint64_t)token_hash;
#else
    return ((uint64_t)(custody & 1u) << 32) | (uint64_t)token_hash;
#endif
}

/* Bijective XOR+rotate permutation on uint32_t (SAT-fast collision-free model of SHA-256). */
static uint32_t compute_payload_digest(uint32_t data) {
    uint32_t x = data ^ 0x9e3779b9u;
    return (x << 7) | (x >> 25);
}

static void evict_for_budget(tier3_model_t *m, uint32_t reserve_bytes) {
#ifdef MUTANT_EXCEED_LRU_BYTE_BUDGET
    (void)m; (void)reserve_bytes;
#else
    for (uint32_t ev = 0u; ev < MAX_DISK_ENTRIES && m->used_bytes + reserve_bytes > MAX_DISK_BUDGET; ++ev) {
        uint32_t victim = MAX_DISK_ENTRIES;
        uint32_t oldest = 0xFFFFFFFFu;
        for (uint32_t i = 0u; i < MAX_DISK_ENTRIES; ++i) {
            if (m->entries[i].used && m->entries[i].lru_tick < oldest) {
                oldest = m->entries[i].lru_tick;
                victim = i;
            }
        }
        if (victim >= MAX_DISK_ENTRIES) break;
        m->entries[victim].used = 0u;
        assert(m->used_bytes >= SLAB_BYTES);
        m->used_bytes -= SLAB_BYTES;
    }
#endif
}

static int disk_put(tier3_model_t *m, uint8_t custody, uint32_t token_hash, uint32_t data) {
    uint64_t dtag = compute_domain_tag(custody, token_hash);
    /* Deduplicate existing matching key. */
    for (uint32_t i = 0u; i < MAX_DISK_ENTRIES; ++i) {
        if (m->entries[i].used && m->entries[i].domain_key == dtag) {
            m->entries[i].lru_tick = ++m->tick;
            return 1;
        }
    }
    evict_for_budget(m, SLAB_BYTES);
    uint32_t free_idx = MAX_DISK_ENTRIES;
    for (uint32_t i = 0u; i < MAX_DISK_ENTRIES; ++i) {
        if (!m->entries[i].used) { free_idx = i; break; }
    }
    if (free_idx >= MAX_DISK_ENTRIES) return 0;
    /* Atomic temp-file + POSIX rename visibility: populate fully before setting used = 1. */
    m->entries[free_idx].custody      = custody;
    m->entries[free_idx].domain_key   = dtag;
    m->entries[free_idx].stored_data  = data;
    m->entries[free_idx].payload_hash = compute_payload_digest(data);
    m->entries[free_idx].lru_tick     = ++m->tick;
    m->entries[free_idx].used         = 1u;
    m->used_bytes += SLAB_BYTES;
    return 1;
}

static int disk_load_into_hbm(tier3_model_t *m, uint8_t req_custody, uint32_t token_hash,
                              uint32_t *out_data) {
    uint64_t dtag = compute_domain_tag(req_custody, token_hash);
    uint32_t found = MAX_DISK_ENTRIES;
    for (uint32_t i = 0u; i < MAX_DISK_ENTRIES; ++i) {
        if (m->entries[i].used && m->entries[i].domain_key == dtag) {
            found = i;
            break;
        }
    }
    if (found >= MAX_DISK_ENTRIES) return 0;

    /* Allocate HBM slab prior to payload read; MUST release on any verification failure! */
    m->live_hbm_slabs += 1;
    uint32_t data = m->entries[found].stored_data;
    uint32_t expected = m->entries[found].payload_hash;
#ifndef MUTANT_SKIP_PAYLOAD_DIGEST_CHECK
    if (compute_payload_digest(data) != expected) {
#ifndef MUTANT_LEAK_SLAB_ON_CORRUPT_LOAD
        m->live_hbm_slabs -= 1;
#endif
        return 0;
    }
#endif
    /* Audit0ULP caller MUST NEVER consume a FastCommodity-written slab. */
    assert(!(req_custody == 1u && m->entries[found].custody == 0u));
    m->entries[found].lru_tick = ++m->tick;
    *out_data = data;
    return 1;
}

int main(void) {
    tier3_model_t st;
    for (uint32_t i = 0u; i < MAX_DISK_ENTRIES; ++i) {
        st.entries[i].used = 0u;
        st.entries[i].custody = 0u;
        st.entries[i].domain_key = 0ULL;
        st.entries[i].payload_hash = 0u;
        st.entries[i].stored_data = 0u;
        st.entries[i].lru_tick = 0u;
    }
    st.used_bytes = 0u;
    st.tick = 0u;
    st.live_hbm_slabs = 0;

    uint32_t tok0 = nondet_uint32();
    uint32_t dat0 = nondet_uint32();
    uint32_t tok1 = nondet_uint32();
    uint32_t tok2 = nondet_uint32();
    __CPROVER_assume(tok0 != tok1 && tok1 != tok2 && tok0 != tok2);

    /* 1. FastCommodity writes `tok0`; Audit0ULP load for same `tok0` MUST NOT cross-hit! */
    assert(disk_put(&st, 0u, tok0, dat0) == 1);
    assert(st.used_bytes <= MAX_DISK_BUDGET);
    uint32_t out_val = 0u;
    int audit_hit = disk_load_into_hbm(&st, 1u, tok0, &out_val);
    assert(audit_hit == 0);
    assert(st.live_hbm_slabs == 0);

    /* 2. Audit0ULP writes `tok1`, then disk bit-rot corrupts payload -> fail-closed & 0 slab leak! */
    assert(disk_put(&st, 1u, tok1, dat0) == 1);
    assert(st.used_bytes <= MAX_DISK_BUDGET);
    uint64_t dtag1 = compute_domain_tag(1u, tok1);
    for (uint32_t i = 0u; i < MAX_DISK_ENTRIES; ++i) {
        if (st.entries[i].used && st.entries[i].domain_key == dtag1) {
            st.entries[i].stored_data ^= 0x00010000u; /* inject 1-bit disk corruption */
        }
    }
    int corrupt_hit = disk_load_into_hbm(&st, 1u, tok1, &out_val);
    assert(corrupt_hit == 0);
    assert(st.live_hbm_slabs == 0);

    /* 3. Third insert triggers LRU eviction preserving strict `used_bytes <= MAX_DISK_BUDGET`. */
    assert(disk_put(&st, 1u, tok2, dat0) == 1);
    assert(st.used_bytes <= MAX_DISK_BUDGET);

    /* 4. Valid load succeeds and releasing HBM slab drains back to 0. */
    int ok_hit = disk_load_into_hbm(&st, 1u, tok2, &out_val);
    assert(ok_hit == 1);
    assert(out_val == dat0);
    assert(st.live_hbm_slabs == 1);
    st.live_hbm_slabs -= 1;
    assert(st.live_hbm_slabs == 0);
    return 0;
}
