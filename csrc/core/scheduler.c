/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Fast-path C11 RadixTree prefix cache with Continuum tool-aware TTL pinning
 * and Autellix PLAS (Program-Level Attained Service) scheduler.
 */

#include "kont_internal.h"

#include <stdlib.h>

/* =========================================================================
 * 1. RadixTree Prefix Cache + Continuum Tool-Aware TTL Pinning
 * ========================================================================= */

typedef struct {
    int      occupied;
    uint64_t prefix_hash;
    int32_t  block_id;
    uint64_t last_access_ms;
    uint64_t ttl_expire_ms;
} kont_radix_entry_t;

struct kont_radix {
    kont_arena_t       *arena;
    uint32_t            capacity;
    uint32_t            live_entries;
    kont_radix_entry_t *entries;
};

kont_radix_t *kont_radix_create(kont_arena_t *arena, uint32_t capacity) {
    if (!arena || capacity == 0) return NULL;
    kont_radix_t *r = (kont_radix_t *)calloc(1, sizeof(kont_radix_t));
    if (!r) return NULL;
    r->entries = (kont_radix_entry_t *)calloc(capacity, sizeof(kont_radix_entry_t));
    if (!r->entries) { free(r); return NULL; }
    r->arena = arena;
    r->capacity = capacity;
    r->live_entries = 0;
    return r;
}

void kont_radix_destroy(kont_radix_t *r) {
    if (!r) return;
    for (uint32_t i = 0; i < r->capacity; ++i) {
        if (r->entries[i].occupied) {
            kont_slab_release(r->arena, r->entries[i].block_id);
        }
    }
    free(r->entries);
    free(r);
}

int32_t kont_radix_insert(kont_radix_t *r, uint64_t prefix_hash, int32_t block_id, uint64_t now_ms) {
    if (!r || block_id < 0) return 0;
    int32_t free_slot = -1;
    for (uint32_t i = 0; i < r->capacity; ++i) {
        if (r->entries[i].occupied) {
            if (r->entries[i].prefix_hash == prefix_hash) {
                r->entries[i].last_access_ms = now_ms;
                return 1;
            }
        } else if (free_slot < 0) {
            free_slot = (int32_t)i;
        }
    }
    if (free_slot < 0) return 0;
    if (kont_slab_retain(r->arena, block_id) < 0) return 0;
    kont_radix_entry_t *e = &r->entries[free_slot];
    e->occupied = 1;
    e->prefix_hash = prefix_hash;
    e->block_id = block_id;
    e->last_access_ms = now_ms;
    e->ttl_expire_ms = 0;
    r->live_entries++;
    return 1;
}

int32_t kont_radix_lookup(kont_radix_t *r, uint64_t prefix_hash, uint64_t now_ms) {
    if (!r) return -1;
    for (uint32_t i = 0; i < r->capacity; ++i) {
        if (r->entries[i].occupied && r->entries[i].prefix_hash == prefix_hash) {
            r->entries[i].last_access_ms = now_ms;
            return r->entries[i].block_id;
        }
    }
    return -1;
}

int32_t kont_radix_pin_ttl(kont_radix_t *r, uint64_t prefix_hash, uint64_t now_ms, uint64_t ttl_ms) {
    if (!r) return 0;
    for (uint32_t i = 0; i < r->capacity; ++i) {
        if (r->entries[i].occupied && r->entries[i].prefix_hash == prefix_hash) {
            /* ADR-0045 CBMC #14 fix: saturating addition prevents UINT64 wraparound
             * from silently disarming the Continuum tool-aware TTL eviction guard. */
            uint64_t exp = (ttl_ms > UINT64_MAX - now_ms) ? UINT64_MAX : (now_ms + ttl_ms);
            if (exp > r->entries[i].ttl_expire_ms) r->entries[i].ttl_expire_ms = exp;
            r->entries[i].last_access_ms = now_ms;
            return 1;
        }
    }
    return 0;
}

int32_t kont_radix_release(kont_radix_t *r, uint64_t prefix_hash) {
    if (!r) return 0;
    for (uint32_t i = 0; i < r->capacity; ++i) {
        kont_radix_entry_t *e = &r->entries[i];
        if (e->occupied && e->prefix_hash == prefix_hash) {
            kont_slab_release(r->arena, e->block_id);
            e->occupied = 0;
            r->live_entries--;
            return 1;
        }
    }
    return 0;
}

uint32_t kont_radix_evict_lru(kont_radix_t *r, uint64_t now_ms, uint32_t max_evict) {
    if (!r || max_evict == 0) return 0;
    uint32_t evicted = 0;
    while (evicted < max_evict) {
        int32_t victim = -1;
        uint64_t oldest = UINT64_MAX;
        for (uint32_t i = 0; i < r->capacity; ++i) {
            kont_radix_entry_t *e = &r->entries[i];
            if (!e->occupied) continue;
            /* Continuum TTL Guard: NEVER evict a block pinned for an active tool call! */
            if (now_ms < e->ttl_expire_ms) continue;
            if (e->last_access_ms < oldest) {
                oldest = e->last_access_ms;
                victim = (int32_t)i;
            }
        }
        if (victim < 0) break;
        kont_slab_release(r->arena, r->entries[victim].block_id);
        r->entries[victim].occupied = 0;
        r->live_entries--;
        evicted++;
    }
    return evicted;
}

uint32_t kont_radix_live_entries(const kont_radix_t *r) {
    return r ? r->live_entries : 0;
}

/* ADR-0045 stateless chained 64-bit FNV-1a prefix-block Merkle hash leaf:
 * maps `[0 .. (n_toks / tpb) - 1]` full blocks of `tpb` token IDs under
 * `scope_salt` into `out_hashes[0 .. n_blks - 1]`. Safe for concurrent
 * zero-allocation Gambit-SMP dispatch across disjoint request slots. */
int32_t kont_prefix_block_hashes_s32(const int32_t *toks, uint32_t n_toks,
                                     uint32_t tpb, uint64_t scope_salt,
                                     uint64_t *out_hashes) {
    if (!toks || !out_hashes || tpb == 0u) return -1;
    uint32_t n_blks = n_toks / tpb;
    uint64_t h = 0xcbf29ce484222325ULL ^ scope_salt;
    for (uint32_t b = 0u; b < n_blks; ++b) {
        h ^= (uint64_t)b;
        h *= 0x100000001b3ULL;
        const int32_t *blk = toks + (size_t)b * (size_t)tpb;
        for (uint32_t i = 0u; i < tpb; ++i) {
            uint64_t tv = (uint64_t)(uint32_t)blk[i];
            h ^= tv;
            h *= 0x100000001b3ULL;
        }
        out_hashes[b] = h;
    }
    return (int32_t)n_blks;
}

/* =========================================================================
 * 2. Autellix PLAS (Program-Level Attained Service) Fast-Path Scheduler
 * ========================================================================= */

typedef struct {
    int      active;
    uint32_t prog_id;
    uint32_t attained_tokens;
    uint32_t remaining_tokens;
    uint64_t arrival_step;
} kont_prog_entry_t;

struct kont_plas {
    uint32_t           max_programs;
    uint32_t           last_picked_count;
    uint32_t          *last_picked;
    kont_prog_entry_t *progs;
};

kont_plas_t *kont_plas_create(uint32_t max_programs) {
    if (max_programs == 0) return NULL;
    kont_plas_t *s = (kont_plas_t *)calloc(1, sizeof(kont_plas_t));
    if (!s) return NULL;
    s->progs = (kont_prog_entry_t *)calloc(max_programs, sizeof(kont_prog_entry_t));
    s->last_picked = (uint32_t *)calloc(max_programs, sizeof(uint32_t));
    if (!s->progs || !s->last_picked) {
        free(s->progs); free(s->last_picked); free(s);
        return NULL;
    }
    s->max_programs = max_programs;
    return s;
}

void kont_plas_destroy(kont_plas_t *s) {
    if (!s) return;
    free(s->progs);
    free(s->last_picked);
    free(s);
}

int32_t kont_plas_submit(kont_plas_t *s, uint32_t prog_id, uint32_t remaining_tokens, uint64_t arrival_step) {
    if (!s || remaining_tokens == 0) return 0;
    for (uint32_t i = 0; i < s->max_programs; ++i) {
        if (!s->progs[i].active) {
            s->progs[i].active = 1;
            s->progs[i].prog_id = prog_id;
            s->progs[i].attained_tokens = 0;
            s->progs[i].remaining_tokens = remaining_tokens;
            s->progs[i].arrival_step = arrival_step;
            return 1;
        }
    }
    return 0;
}

int32_t kont_plas_step(kont_plas_t *s, uint32_t token_budget, int32_t use_plas) {
    if (!s || token_budget == 0) return 0;
    s->last_picked_count = 0;
    uint8_t *chosen = (uint8_t *)calloc(s->max_programs, 1);
    if (!chosen) return 0;

    for (uint32_t slot = 0; slot < token_budget; ++slot) {
        int32_t best = -1;
        for (uint32_t i = 0; i < s->max_programs; ++i) {
            if (!s->progs[i].active || chosen[i]) continue;
            if (best < 0) {
                best = (int32_t)i;
            } else if (use_plas) {
                if (s->progs[i].attained_tokens < s->progs[best].attained_tokens ||
                    (s->progs[i].attained_tokens == s->progs[best].attained_tokens &&
                     s->progs[i].arrival_step < s->progs[best].arrival_step)) {
                    best = (int32_t)i;
                }
            } else {
                if (s->progs[i].arrival_step < s->progs[best].arrival_step) {
                    best = (int32_t)i;
                }
            }
        }
        if (best < 0) break;
        chosen[best] = 1;
        s->last_picked[s->last_picked_count++] = s->progs[best].prog_id;
        s->progs[best].attained_tokens++;
        s->progs[best].remaining_tokens--;
        if (s->progs[best].remaining_tokens == 0) {
            s->progs[best].active = 0;
        }
    }
    free(chosen);
    return (int32_t)s->last_picked_count;
}

uint32_t kont_plas_last_picked_count(const kont_plas_t *s) {
    return s ? s->last_picked_count : 0;
}

uint32_t kont_plas_last_picked_at(const kont_plas_t *s, uint32_t idx) {
    if (!s || idx >= s->last_picked_count) return 0;
    return s->last_picked[idx];
}

static int cmp_u32(const void *a, const void *b) {
    uint32_t va = *(const uint32_t *)a;
    uint32_t vb = *(const uint32_t *)b;
    return (va > vb) - (va < vb);
}

static uint32_t run_plas_sim_p95(uint32_t n_monoliths, uint32_t n_short_agents,
                                 uint32_t budget, int32_t use_plas) {
    uint32_t total = n_monoliths + n_short_agents;
    kont_plas_t *sched = kont_plas_create(total + 8);
    uint32_t *short_lat = (uint32_t *)calloc(n_short_agents, sizeof(uint32_t));
    uint32_t *short_done = (uint32_t *)calloc(n_short_agents, sizeof(uint32_t));
    if (!sched || !short_lat || !short_done) {
        kont_plas_destroy(sched); free(short_lat); free(short_done);
        return 1;
    }
    for (uint32_t i = 0; i < n_monoliths; ++i) {
        kont_plas_submit(sched, 1000u + i, 256u, 0);
    }
    uint32_t short_submitted = 0;
    uint32_t short_completed = 0;
    uint32_t step = 0;
    while (short_completed < n_short_agents && step < 100000u) {
        while (short_submitted < n_short_agents && step >= 20u + short_submitted) {
            kont_plas_submit(sched, short_submitted, 12u, step);
            short_submitted++;
        }
        int32_t picked = kont_plas_step(sched, budget, use_plas);
        if (picked == 0 && short_submitted == n_short_agents) break;
        step++;
        for (uint32_t k = 0; k < (uint32_t)picked; ++k) {
            uint32_t pid = kont_plas_last_picked_at(sched, k);
            if (pid < n_short_agents) {
                short_done[pid]++;
                if (short_done[pid] == 12u) {
                    short_lat[pid] = step - (20u + pid);
                    short_completed++;
                }
            }
        }
    }
    qsort(short_lat, n_short_agents, sizeof(uint32_t), cmp_u32);
    uint32_t p95_idx = (uint32_t)((n_short_agents * 95u) / 100u);
    if (p95_idx >= n_short_agents) p95_idx = n_short_agents - 1u;
    uint32_t p95 = short_lat[p95_idx];
    kont_plas_destroy(sched);
    free(short_lat);
    free(short_done);
    return p95 > 0 ? p95 : 1u;
}

uint32_t kont_plas_bench_vs_fifo_x100(uint32_t n_monoliths, uint32_t n_short_agents, uint32_t budget) {
    if (n_monoliths == 0 || n_short_agents == 0 || budget == 0) return 100;
    uint32_t p95_fifo = run_plas_sim_p95(n_monoliths, n_short_agents, budget, 0);
    uint32_t p95_plas = run_plas_sim_p95(n_monoliths, n_short_agents, budget, 1);
    return (uint32_t)(((uint64_t)p95_fifo * 100ULL) / (uint64_t)p95_plas);
}
