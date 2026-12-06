/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Phase H2: O(1) Bigram-Indexed Lineage-Shared Speculative Trajectory Pool
 * (Quint Spec #12 `lineage_trajectory_speculator.qnt` & Lean 4 Theorems 43-44).
 *
 * Guarantees:
 *   1. ZERO separate draft model weights and fixed bounded memory (`max_lineages
 *      * ring_cap`, default 32 * 4096 tokens = 1.5 MB).
 *   2. Strict tenant/lineage isolation: queries under `lineage_key == 0` never
 *      read or write the pool; queries under `K_A` never observe trajectories
 *      appended under `K_B != K_A`.
 *   3. O(1) bounded trailing-bigram hash lookup (`<= 64` probes), longest n-gram
 *      match first (`n in [min_ngram, 6]`), tie-breaking toward recent sibling
 *      committed output trajectories while letting strictly longer own-prompt
 *      matches win on request-specific values.
 *   4. Adversarial poison resilience: even garbage-poisoned pool drafts verify
 *      through 0-ULP target-model COW verification with bit-exact logits parity.
 */

#include "kont_internal.h"
#include "kont_spec_policy.h"
#include "kont_hotpath_kernels.h"

#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#define KONT_LP_HASH_SIZE  4096u
#define KONT_LP_HASH_MASK  (KONT_LP_HASH_SIZE - 1u)
#define KONT_LP_SEP        (-1)

typedef struct {
    _Atomic uint64_t  lineage_key;
    _Atomic uint64_t  lru_clock;
    _Atomic uint32_t  len;
    uint32_t          pad0;
    _Atomic int32_t  *tokens;
    _Atomic int32_t  *prev;
    _Atomic int32_t   head[KONT_LP_HASH_SIZE];
} kont_lineage_slot_t;

typedef struct {
    KONT_ALIGN_CACHELINE _Atomic uint64_t hits;
    _Atomic uint64_t                      probes;
    _Atomic uint64_t                      seq_retries;
    uint8_t pad[KONT_PLATFORM_CACHELINE_BYTES - 3u * sizeof(uint64_t)];
} kont_lp_stat_stripe_t;

_Static_assert(sizeof(kont_lp_stat_stripe_t) == KONT_PLATFORM_CACHELINE_BYTES,
               "kont_lp_stat_stripe_t must occupy one exclusive cacheline");

struct kont_lineage_pool {
    /* M12: Read-mostly Boehm C11 seqlock isolated on its own 128B cacheline! */
    KONT_ALIGN_CACHELINE _Atomic uint64_t seq;
    uint32_t                              max_lineages;
    uint32_t                              ring_cap;
    _Atomic uint64_t                      clock;
    _Atomic uint64_t                      appends;
    kont_lineage_slot_t                  *slots;

    /* Writer-only mutex isolated onto a separate 128B cacheline! */
    KONT_ALIGN_CACHELINE pthread_mutex_t  wr_mu;

    /* 16 x 128B per-thread read telemetry stripes (ZERO cross-core bounce!). */
    KONT_ALIGN_CACHELINE kont_lp_stat_stripe_t stripes[KONT_PLATFORM_STAT_STRIPES];
};

static _Atomic uint32_t g_lp_next_stripe = 0u;
static _Thread_local uint32_t tl_lp_stripe = 0u;
static _Thread_local int32_t  tl_lp_stripe_init = 0;

static inline uint32_t lp_my_stripe(void) {
    if (!tl_lp_stripe_init) {
        tl_lp_stripe = atomic_fetch_add_explicit(&g_lp_next_stripe, 1u, memory_order_relaxed)
                       & (KONT_PLATFORM_STAT_STRIPES - 1u);
        tl_lp_stripe_init = 1;
    }
    return tl_lp_stripe;
}

static inline uint64_t lp_wr_begin(kont_lineage_pool_t *pool) {
    pthread_mutex_lock(&pool->wr_mu);
    uint64_t s = atomic_load_explicit(&pool->seq, memory_order_relaxed);
    atomic_store_explicit(&pool->seq, s + 1ULL, memory_order_relaxed);
    atomic_thread_fence(memory_order_release);
    return s;
}
static inline void lp_wr_end(kont_lineage_pool_t *pool, uint64_t prev_even) {
    atomic_store_explicit(&pool->seq, prev_even + 2ULL, memory_order_release);
    pthread_mutex_unlock(&pool->wr_mu);
}
static inline uint32_t bigram_hash(int32_t a, int32_t b) {
    uint32_t x = (uint32_t)a * 2654435761u, y = (uint32_t)b * 2246822519u;
    return (x ^ (y >> 7u) ^ (x >> 13u)) & KONT_LP_HASH_MASK;
}
static void slot_clear_index(kont_lineage_slot_t *sl, uint32_t ring_cap) {
    for (uint32_t h = 0u; h < KONT_LP_HASH_SIZE; ++h) atomic_store_explicit(&sl->head[h], -1, memory_order_relaxed);
    if (sl->prev && ring_cap > 0u)
        for (uint32_t i = 0u; i < ring_cap; ++i) atomic_store_explicit(&sl->prev[i], -1, memory_order_relaxed);
}
static void slot_index_pos(kont_lineage_slot_t *sl, uint32_t pos) {
    int32_t a = atomic_load_explicit(&sl->tokens[pos], memory_order_relaxed);
    int32_t b = atomic_load_explicit(&sl->tokens[pos + 1u], memory_order_relaxed);
    if (a == KONT_LP_SEP || b == KONT_LP_SEP) { atomic_store_explicit(&sl->prev[pos], -1, memory_order_relaxed); return; }
    uint32_t h = bigram_hash(a, b);
    atomic_store_explicit(&sl->prev[pos], atomic_load_explicit(&sl->head[h], memory_order_relaxed), memory_order_relaxed);
    atomic_store_explicit(&sl->head[h], (int32_t)pos, memory_order_relaxed);
}
static void slot_rebuild_index(kont_lineage_slot_t *sl, uint32_t ring_cap) {
    slot_clear_index(sl, ring_cap);
    uint32_t len = atomic_load_explicit(&sl->len, memory_order_relaxed);
    for (uint32_t i = 0u; i + 1u < len; ++i) slot_index_pos(sl, i);
}

static kont_lineage_slot_t *find_slot_wr(kont_lineage_pool_t *pool, uint64_t key) {
    if (key == 0ULL) return NULL;
    for (uint32_t i = 0u; i < pool->max_lineages; ++i) {
        uint64_t sk = atomic_load_explicit(&pool->slots[i].lineage_key, memory_order_relaxed);
        if (kont_m12_lineage_key_matches(sk, key)) {
            uint64_t tick = atomic_fetch_add_explicit(&pool->clock, 1ULL, memory_order_relaxed) + 1ULL;
            atomic_store_explicit(&pool->slots[i].lru_clock, tick, memory_order_relaxed);
            return &pool->slots[i];
        }
    }
    return NULL;
}

static kont_lineage_slot_t *get_or_alloc_slot_locked(kont_lineage_pool_t *pool, uint64_t key) {
    kont_lineage_slot_t *hit = find_slot_wr(pool, key);
    if (hit) return hit;

    uint32_t victim = 0u;
    uint64_t best_lru = UINT64_MAX;
    for (uint32_t i = 0u; i < pool->max_lineages; ++i) {
        uint64_t sk = atomic_load_explicit(&pool->slots[i].lineage_key, memory_order_relaxed);
        if (sk == 0ULL) {
            victim = i;
            break;
        }
        uint64_t lc = atomic_load_explicit(&pool->slots[i].lru_clock, memory_order_relaxed);
        if (lc < best_lru) {
            best_lru = lc;
            victim = i;
        }
    }
    kont_lineage_slot_t *sl = &pool->slots[victim];
    atomic_store_explicit(&sl->lineage_key, key, memory_order_relaxed);
    uint64_t tick = atomic_fetch_add_explicit(&pool->clock, 1ULL, memory_order_relaxed) + 1ULL;
    atomic_store_explicit(&sl->lru_clock, tick, memory_order_relaxed);
    atomic_store_explicit(&sl->len, 0u, memory_order_relaxed);
    slot_clear_index(sl, pool->ring_cap);
    return sl;
}

kont_lineage_pool_t *kont_lineage_pool_create(uint32_t max_lineages, uint32_t ring_cap) {
    if (max_lineages == 0u) max_lineages = 32u;
    if (ring_cap < 32u) ring_cap = 32u;
    void *raw = NULL;
    size_t psz = (sizeof(kont_lineage_pool_t) + KONT_PLATFORM_CACHELINE_BYTES - 1u)
                 & ~(size_t)(KONT_PLATFORM_CACHELINE_BYTES - 1u);
    if (posix_memalign(&raw, KONT_PLATFORM_CACHELINE_BYTES, psz) != 0 || !raw) return NULL;
    memset(raw, 0, psz);
    kont_lineage_pool_t *pool = (kont_lineage_pool_t *)raw;
    if (pthread_mutex_init(&pool->wr_mu, NULL) != 0) {
        free(pool);
        return NULL;
    }
    atomic_init(&pool->seq, 0ULL);
    atomic_init(&pool->clock, 0ULL);
    atomic_init(&pool->appends, 0ULL);
    pool->max_lineages = max_lineages;
    pool->ring_cap     = ring_cap;
    pool->slots = (kont_lineage_slot_t *)calloc(max_lineages, sizeof(kont_lineage_slot_t));
    if (!pool->slots) {
        pthread_mutex_destroy(&pool->wr_mu);
        free(pool);
        return NULL;
    }
    for (uint32_t i = 0u; i < max_lineages; ++i) {
        atomic_init(&pool->slots[i].lineage_key, 0ULL);
        atomic_init(&pool->slots[i].lru_clock, 0ULL);
        atomic_init(&pool->slots[i].len, 0u);
        pool->slots[i].tokens = (_Atomic int32_t *)malloc((size_t)ring_cap * sizeof(_Atomic int32_t));
        pool->slots[i].prev   = (_Atomic int32_t *)malloc((size_t)ring_cap * sizeof(_Atomic int32_t));
        if (!pool->slots[i].tokens || !pool->slots[i].prev) {
            kont_lineage_pool_destroy(pool);
            return NULL;
        }
        for (uint32_t k = 0u; k < ring_cap; ++k) {
            atomic_init(&pool->slots[i].tokens[k], KONT_LP_SEP);
            atomic_init(&pool->slots[i].prev[k], -1);
        }
        slot_clear_index(&pool->slots[i], ring_cap);
    }
    return pool;
}

void kont_lineage_pool_destroy(kont_lineage_pool_t *pool) {
    if (!pool) return;
    if (pool->slots) {
        for (uint32_t i = 0u; i < pool->max_lineages; ++i) {
            free(pool->slots[i].tokens);
            free(pool->slots[i].prev);
        }
        free(pool->slots);
    }
    pthread_mutex_destroy(&pool->wr_mu);
    free(pool);
}

void kont_lineage_pool_clear_all(kont_lineage_pool_t *pool) {
    if (!pool) return;
    uint64_t s = lp_wr_begin(pool);
    for (uint32_t i = 0u; i < pool->max_lineages; ++i) {
        atomic_store_explicit(&pool->slots[i].lineage_key, 0ULL, memory_order_relaxed);
        atomic_store_explicit(&pool->slots[i].lru_clock, 0ULL, memory_order_relaxed);
        atomic_store_explicit(&pool->slots[i].len, 0u, memory_order_relaxed);
        slot_clear_index(&pool->slots[i], pool->ring_cap);
    }
    atomic_store_explicit(&pool->clock, 0ULL, memory_order_relaxed);
    for (uint32_t st = 0u; st < KONT_PLATFORM_STAT_STRIPES; ++st) {
        atomic_store_explicit(&pool->stripes[st].hits, 0ULL, memory_order_relaxed);
        atomic_store_explicit(&pool->stripes[st].probes, 0ULL, memory_order_relaxed);
        atomic_store_explicit(&pool->stripes[st].seq_retries, 0ULL, memory_order_relaxed);
    }
    atomic_store_explicit(&pool->appends, 0ULL, memory_order_relaxed);
    lp_wr_end(pool, s);
}

void kont_lineage_pool_evict(kont_lineage_pool_t *pool, uint64_t lineage_key) {
    if (!pool || lineage_key == 0ULL) return;
    uint64_t s = lp_wr_begin(pool);
    for (uint32_t i = 0u; i < pool->max_lineages; ++i) {
        uint64_t sk = atomic_load_explicit(&pool->slots[i].lineage_key, memory_order_relaxed);
        if (kont_m12_lineage_key_matches(sk, lineage_key)) {
            atomic_store_explicit(&pool->slots[i].lineage_key, 0ULL, memory_order_relaxed);
            atomic_store_explicit(&pool->slots[i].lru_clock, 0ULL, memory_order_relaxed);
            atomic_store_explicit(&pool->slots[i].len, 0u, memory_order_relaxed);
            slot_clear_index(&pool->slots[i], pool->ring_cap);
            break;
        }
    }
    lp_wr_end(pool, s);
}

int32_t kont_lineage_pool_append(kont_lineage_pool_t *pool,
                                 uint64_t lineage_key,
                                 const int32_t *tokens,
                                 uint32_t n_tokens,
                                 int32_t insert_sep) {
    if (!pool || lineage_key == 0ULL || !tokens || n_tokens == 0u) return 0;
    uint64_t s = lp_wr_begin(pool);
    kont_lineage_slot_t *sl = get_or_alloc_slot_locked(pool, lineage_key);

    /* If incoming sequence alone exceeds ring_cap, retain its newest suffix. */
    if (n_tokens >= pool->ring_cap) {
        const int32_t *src = tokens + (n_tokens - pool->ring_cap);
        uint32_t written = 0u;
        for (uint32_t i = 0u; i < pool->ring_cap; ++i) {
            if (src[i] >= 0) {
                atomic_store_explicit(&sl->tokens[written++], src[i], memory_order_relaxed);
            }
        }
        atomic_store_explicit(&sl->len, written, memory_order_relaxed);
        slot_rebuild_index(sl, pool->ring_cap);
        atomic_fetch_add_explicit(&pool->appends, (uint64_t)written, memory_order_relaxed);
        lp_wr_end(pool, s);
        return (int32_t)written;
    }

    uint32_t cur_len = atomic_load_explicit(&sl->len, memory_order_relaxed);
    uint32_t need_sep = (insert_sep && cur_len > 0u &&
                         atomic_load_explicit(&sl->tokens[cur_len - 1u], memory_order_relaxed) != KONT_LP_SEP)
                            ? 1u : 0u;
    uint32_t add_need = n_tokens + need_sep;
    if (cur_len + add_need > pool->ring_cap) {
        uint32_t min_drop = (cur_len + add_need) - pool->ring_cap;
        uint32_t quarter  = pool->ring_cap / 4u;
        uint32_t drop     = (min_drop < quarter && quarter <= cur_len) ? quarter : min_drop;
        if (drop > cur_len) drop = cur_len;
        uint32_t keep = cur_len - drop;
        for (uint32_t k = 0u; k < keep; ++k) {
            int32_t tv = atomic_load_explicit(&sl->tokens[drop + k], memory_order_relaxed);
            atomic_store_explicit(&sl->tokens[k], tv, memory_order_relaxed);
        }
        cur_len = keep;
        atomic_store_explicit(&sl->len, cur_len, memory_order_relaxed);
        slot_rebuild_index(sl, pool->ring_cap);
        need_sep = (insert_sep && cur_len > 0u &&
                    atomic_load_explicit(&sl->tokens[cur_len - 1u], memory_order_relaxed) != KONT_LP_SEP)
                       ? 1u : 0u;
    }

    if (need_sep && cur_len < pool->ring_cap) {
        atomic_store_explicit(&sl->tokens[cur_len], KONT_LP_SEP, memory_order_relaxed);
        atomic_store_explicit(&sl->prev[cur_len], -1, memory_order_relaxed);
        cur_len++;
        atomic_store_explicit(&sl->len, cur_len, memory_order_relaxed);
    }

    uint32_t written = 0u;
    for (uint32_t i = 0u; i < n_tokens && cur_len < pool->ring_cap; ++i) {
        int32_t tid = tokens[i];
        if (tid < 0) continue;
        uint32_t idx = cur_len;
        atomic_store_explicit(&sl->tokens[idx], tid, memory_order_relaxed);
        atomic_store_explicit(&sl->prev[idx], -1, memory_order_relaxed);
        cur_len++;
        atomic_store_explicit(&sl->len, cur_len, memory_order_relaxed);
        written++;
        if (idx > 0u) {
            slot_index_pos(sl, idx - 1u);
        }
    }
    atomic_fetch_add_explicit(&pool->appends, (uint64_t)written, memory_order_relaxed);
    lp_wr_end(pool, s);
    return (int32_t)written;
}

typedef struct {
    uint32_t match_len;
    uint32_t draft_len;
    int32_t  from_pool;
    int32_t  tokens[KONT_SPEC_ALLOC_STRIDE];
} lp_cand_t;

static void insert_cand(lp_cand_t *cands, uint32_t *count, uint32_t max_b,
                        uint32_t match_len, uint32_t draft_len, int32_t from_pool,
                        const int32_t *src_toks) {
    if (draft_len == 0u || max_b == 0u) return;
    if (draft_len > KONT_SPEC_ALLOC_MAX_W) draft_len = KONT_SPEC_ALLOC_MAX_W;
    int32_t lead = src_toks[0];

    /* Deduplicate by leading token (`invUniqueOracleWinner`), keeping higher match_len
     * and breaking exact ties in favor of sibling lineage committed trajectories. */
    for (uint32_t i = 0u; i < *count; ++i) {
        if (cands[i].tokens[0] == lead) {
            if (match_len > cands[i].match_len ||
                (match_len == cands[i].match_len && from_pool && !cands[i].from_pool) ||
                (match_len == cands[i].match_len && from_pool == cands[i].from_pool && draft_len > cands[i].draft_len)) {
                cands[i].match_len = match_len;
                cands[i].draft_len = draft_len;
                cands[i].from_pool = from_pool;
                memcpy(cands[i].tokens, src_toks, (size_t)draft_len * sizeof(int32_t));
            }
            return;
        }
    }

    lp_cand_t nc;
    nc.match_len = match_len;
    nc.draft_len = draft_len;
    nc.from_pool = from_pool;
    memcpy(nc.tokens, src_toks, (size_t)draft_len * sizeof(int32_t));

    if (*count < max_b) {
        cands[(*count)++] = nc;
    } else {
        /* Replace worst existing candidate if strictly better. */
        uint32_t worst = 0u;
        for (uint32_t i = 1u; i < *count; ++i) {
            if (cands[i].match_len < cands[worst].match_len ||
                (cands[i].match_len == cands[worst].match_len && !cands[i].from_pool && cands[worst].from_pool)) {
                worst = i;
            }
        }
        if (nc.match_len > cands[worst].match_len ||
            (nc.match_len == cands[worst].match_len && nc.from_pool && !cands[worst].from_pool)) {
            cands[worst] = nc;
        }
    }
}

static void sort_cands(lp_cand_t *cands, uint32_t count) {
    for (uint32_t i = 1u; i < count; ++i) {
        lp_cand_t key = cands[i];
        uint32_t j = i;
        while (j > 0u &&
               (key.match_len > cands[j - 1u].match_len ||
                (key.match_len == cands[j - 1u].match_len && key.from_pool > cands[j - 1u].from_pool))) {
            cands[j] = cands[j - 1u];
            --j;
        }
        cands[j] = key;
    }
}

static void collect_own_history_cands(const int32_t *history, uint32_t hist_len,
                                      uint32_t max_w, uint32_t min_ngram,
                                      uint32_t max_ngram_cfg, uint32_t max_own_scans,
                                      uint32_t max_b, lp_cand_t *cands, uint32_t *count) {
    if (!history || hist_len < 4u) return;
    uint32_t max_n = (hist_len > max_ngram_cfg + 1u) ? max_ngram_cfg : (hist_len - 2u);
    if (max_n < min_ngram) return;

    int32_t last0 = history[hist_len - 2u];
    int32_t last1 = history[hist_len - 1u];
    uint32_t found_own = 0u;
    for (int64_t p = (int64_t)hist_len - 4; p >= 0; --p) {
        if (history[p] != last0 || history[p + 1] != last1) continue;
        uint32_t start = (uint32_t)p + 2u;
        uint32_t avail = hist_len - start;
        if (avail == 0u) continue;
        uint32_t mlen = 2u;
        while (mlen < max_n && (int64_t)p - (int64_t)(mlen - 1u) >= 0) {
            if (history[p - (int64_t)(mlen - 1u)] != history[hist_len - 1u - mlen]) break;
            mlen++;
        }
        if (mlen < min_ngram) continue;
        uint32_t take = (avail < max_w) ? avail : max_w;
        insert_cand(cands, count, max_b, mlen, take, 0, history + start);
        found_own++;
        if (max_b == 1u && mlen == max_n && take == max_w) break;
        if (found_own >= max_own_scans) break;
    }
}

static int32_t propose_tree_core(kont_lineage_pool_t *pool,
                                 uint64_t lineage_key,
                                 const int32_t *history,
                                 uint32_t hist_len,
                                 uint32_t max_w,
                                 uint32_t min_ngram,
                                 uint32_t max_branches,
                                 int32_t *out_branch_tokens,
                                 uint32_t *out_branch_lens,
                                 uint32_t *out_top_match_len,
                                 int32_t *out_from_pool) {
    if (out_from_pool) *out_from_pool = 0;
    if (out_top_match_len) *out_top_match_len = 0u;
    if (!history || !out_branch_tokens || !out_branch_lens || max_w == 0u || max_branches == 0u || hist_len < 2u) {
        return 0;
    }
    kont_spec_policy_t sp;
    kont_spec_policy_active(&sp);
    if (max_branches > 4u) max_branches = 4u;
    if (max_w > sp.max_w) max_w = sp.max_w;
    if (min_ngram < sp.min_ngram) min_ngram = sp.min_ngram;

    lp_cand_t cands[4];
    uint32_t count = 0u;
    uint32_t max_n = (hist_len >= sp.max_ngram) ? sp.max_ngram : hist_len;

    /* 1. M12: Wait-free Boehm C11 optimistic seqlock probe (0 shared writes!). */
    if (pool && lineage_key != 0ULL && max_n >= min_ngram) {
        int32_t last0 = history[hist_len - 2u];
        int32_t last1 = history[hist_len - 1u];
        uint32_t h = bigram_hash(last0, last1);
        uint32_t stripe = lp_my_stripe();
        atomic_fetch_add_explicit(&pool->stripes[stripe].probes, 1ULL, memory_order_relaxed);

        for (uint32_t attempt = 0u; attempt < KONT_LP_MAX_SEQ_RETRIES; ++attempt) {
            uint64_t s0 = atomic_load_explicit(&pool->seq, memory_order_acquire);
            if ((s0 & 1ULL) != 0ULL) {
                atomic_fetch_add_explicit(&pool->stripes[stripe].seq_retries, 1ULL, memory_order_relaxed);
                kont_platform_cpu_pause();
                continue;
            }
            lp_cand_t snap_cands[4];
            uint32_t snap_cnt = 0u;
            kont_lineage_slot_t *hit_slot = NULL;
            for (uint32_t si = 0u; si < pool->max_lineages; ++si) {
                uint64_t sk = atomic_load_explicit(&pool->slots[si].lineage_key, memory_order_relaxed);
                if (kont_m12_lineage_key_matches(sk, lineage_key)) {
                    hit_slot = &pool->slots[si];
                    break;
                }
            }
            if (hit_slot) {
                uint32_t sl_len = atomic_load_explicit(&hit_slot->len, memory_order_relaxed);
                if (sl_len > pool->ring_cap) sl_len = pool->ring_cap;
                if (sl_len >= 3u) {
                    int32_t cur = atomic_load_explicit(&hit_slot->head[h], memory_order_relaxed);
                    uint32_t probes = 0u;
                    int32_t tmp_toks[KONT_SPEC_ALLOC_STRIDE];
                    while (cur >= 0 && (uint32_t)cur < pool->ring_cap && probes < sp.hash_probes) {
                        uint32_t p = (uint32_t)cur;
                        cur = atomic_load_explicit(&hit_slot->prev[p], memory_order_relaxed);
                        probes++;
                        if (p + 2u >= sl_len) continue;
                        if (atomic_load_explicit(&hit_slot->tokens[p], memory_order_relaxed) != last0 ||
                            atomic_load_explicit(&hit_slot->tokens[p + 1u], memory_order_relaxed) != last1) {
                            continue;
                        }
                        uint32_t start = p + 2u;
                        if (atomic_load_explicit(&hit_slot->tokens[start], memory_order_relaxed) == KONT_LP_SEP) {
                            continue;
                        }
                        uint32_t mlen = 2u;
                        while (mlen < max_n && p >= (mlen - 1u)) {
                            int32_t tok = atomic_load_explicit(&hit_slot->tokens[p - (mlen - 1u)], memory_order_relaxed);
                            if (tok == KONT_LP_SEP || tok != history[hist_len - 1u - mlen]) break;
                            mlen++;
                        }
                        if (mlen < min_ngram) continue;

                        uint32_t take = 0u;
                        uint32_t cap_t = (max_w > KONT_SPEC_ALLOC_MAX_W) ? KONT_SPEC_ALLOC_MAX_W : max_w;
                        while (take < cap_t && (start + take) < sl_len) {
                            int32_t tk = atomic_load_explicit(&hit_slot->tokens[start + take], memory_order_relaxed);
                            if (tk == KONT_LP_SEP) break;
                            tmp_toks[take++] = tk;
                        }
                        if (take == 0u) continue;
                        insert_cand(snap_cands, &snap_cnt, max_branches, mlen, take, 1, tmp_toks);
                        if (max_branches == 1u && mlen == max_n && take == cap_t) break;
                    }
                }
            }
            atomic_thread_fence(memory_order_acquire);
            uint64_t s1 = atomic_load_explicit(&pool->seq, memory_order_relaxed);
            if (kont_m12_seqlock_consistent(s0, s1)) {
                for (uint32_t i = 0u; i < snap_cnt; ++i) cands[i] = snap_cands[i];
                count = snap_cnt;
                if (hit_slot) {
                    uint64_t cur_clk = atomic_load_explicit(&pool->clock, memory_order_relaxed);
                    uint64_t sl_lru = atomic_load_explicit(&hit_slot->lru_clock, memory_order_relaxed);
                    if (kont_m12_should_touch_lru(sl_lru, cur_clk)) {
                        atomic_store_explicit(&hit_slot->lru_clock, cur_clk, memory_order_relaxed);
                    }
                }
                break;
            }
            atomic_fetch_add_explicit(&pool->stripes[stripe].seq_retries, 1ULL, memory_order_relaxed);
            kont_platform_cpu_pause();
        }
    }

    /* 2. Merge with own prompt/output history (strictly longer own match wins!). */
    collect_own_history_cands(history, hist_len, max_w, min_ngram, sp.max_ngram, sp.own_scans, max_branches, cands, &count);
    if (count == 0u) return 0;

    sort_cands(cands, count);
    int32_t top_from_pool = cands[0].from_pool;
    for (uint32_t i = 0u; i < count; ++i) {
        out_branch_lens[i] = cands[i].draft_len;
        memcpy(out_branch_tokens + (size_t)i * max_w,
               cands[i].tokens, (size_t)cands[i].draft_len * sizeof(int32_t));
    }
    if (out_top_match_len) *out_top_match_len = cands[0].match_len;
    if (out_from_pool) *out_from_pool = top_from_pool;
    if (top_from_pool && pool) {
        atomic_fetch_add_explicit(&pool->stripes[lp_my_stripe()].hits, 1ULL, memory_order_relaxed);
    }
    return (int32_t)count;
}

int32_t kont_lineage_pool_propose_tree(kont_lineage_pool_t *pool,
                                       uint64_t lineage_key,
                                       const int32_t *history,
                                       uint32_t hist_len,
                                       uint32_t max_w,
                                       uint32_t min_ngram,
                                       uint32_t max_branches,
                                       int32_t *out_branch_tokens,
                                       uint32_t *out_branch_lens,
                                       int32_t *out_from_pool) {
    return propose_tree_core(pool, lineage_key, history, hist_len, max_w, min_ngram,
                             max_branches, out_branch_tokens, out_branch_lens,
                             NULL, out_from_pool);
}

int32_t kont_lineage_pool_propose_ex(kont_lineage_pool_t *pool,
                                     uint64_t lineage_key,
                                     const int32_t *history,
                                     uint32_t hist_len,
                                     uint32_t max_w,
                                     uint32_t min_ngram,
                                     int32_t *out_drafts,
                                     uint32_t *out_match_len,
                                     int32_t *out_from_pool) {
    uint32_t blen = 0u;
    int32_t nb = propose_tree_core(pool, lineage_key, history, hist_len,
                                   max_w, min_ngram, 1u,
                                   out_drafts, &blen, out_match_len, out_from_pool);
    return (nb > 0) ? (int32_t)blen : 0;
}

int32_t kont_lineage_pool_propose_ngram(kont_lineage_pool_t *pool,
                                        uint64_t lineage_key,
                                        const int32_t *history,
                                        uint32_t hist_len,
                                        uint32_t max_w,
                                        uint32_t min_ngram,
                                        int32_t *out_drafts,
                                        int32_t *out_from_pool) {
    return kont_lineage_pool_propose_ex(pool, lineage_key, history, hist_len,
                                        max_w, min_ngram, out_drafts, NULL, out_from_pool);
}

uint64_t kont_lineage_pool_hits(const kont_lineage_pool_t *pool) {
    if (!pool) return 0ULL;
    const kont_lineage_pool_t *mp = pool;
    uint64_t sum = 0ULL;
    for (uint32_t st = 0u; st < KONT_PLATFORM_STAT_STRIPES; ++st) {
        sum += atomic_load_explicit(&((kont_lineage_pool_t *)mp)->stripes[st].hits, memory_order_relaxed);
    }
    return sum;
}

uint64_t kont_lineage_pool_appends(const kont_lineage_pool_t *pool) {
    if (!pool) return 0ULL;
    return atomic_load_explicit(&((kont_lineage_pool_t *)pool)->appends, memory_order_acquire);
}

uint32_t kont_lineage_pool_active_lineages(const kont_lineage_pool_t *pool) {
    if (!pool) return 0u;
    kont_lineage_pool_t *mp = (kont_lineage_pool_t *)pool;
    for (uint32_t attempt = 0u; attempt < KONT_LP_MAX_SEQ_RETRIES; ++attempt) {
        uint64_t s0 = atomic_load_explicit(&mp->seq, memory_order_acquire);
        if ((s0 & 1ULL) != 0ULL) { kont_platform_cpu_pause(); continue; }
        uint32_t n = 0u;
        for (uint32_t i = 0u; i < mp->max_lineages; ++i) {
            uint64_t sk = atomic_load_explicit(&mp->slots[i].lineage_key, memory_order_relaxed);
            uint32_t ln = atomic_load_explicit(&mp->slots[i].len, memory_order_relaxed);
            if (sk != 0ULL && ln > 0u) n++;
        }
        atomic_thread_fence(memory_order_acquire);
        uint64_t s1 = atomic_load_explicit(&mp->seq, memory_order_relaxed);
        if (kont_m12_seqlock_consistent(s0, s1)) return n;
        kont_platform_cpu_pause();
    }
    return 0u;
}

/* =========================================================================
 * Automated C Conformance Oracle: Tenant Isolation, Ring Wrap, and
 * Adversarial-Poison 0-ULP Target-Model Equivalence (Quint #12 / Lean Thm 43)
 * ========================================================================= */

int32_t kont_verify_lineage_pool_isolation_and_0ulp(const char *backend_name) {
    if (!backend_name || !kont_backend_available(backend_name)) return 0;

    /* 1. Isolation, separator boundary, ring wraparound, and tie-break checks. */
    kont_lineage_pool_t *pool = kont_lineage_pool_create(4u, 32u);
    if (!pool) return 0;

    const int32_t t_a[8] = {10, 20, 30, 40, 50, 60, 70, 80};
    const int32_t q_a[3] = {10, 20, 30};
    int32_t drafts[8] = {0};
    int32_t from_pool = 0;

    /* Key 0 must never write or read. */
    if (kont_lineage_pool_append(pool, 0ULL, t_a, 8u, 1) != 0) { kont_lineage_pool_destroy(pool); return 0; }
    if (kont_lineage_pool_active_lineages(pool) != 0u) { kont_lineage_pool_destroy(pool); return 0; }

    /* Tenant A writes; Tenant B must get ZERO hits. */
    if (kont_lineage_pool_append(pool, 101ULL, t_a, 8u, 1) != 8) { kont_lineage_pool_destroy(pool); return 0; }
    int32_t d_b = kont_lineage_pool_propose_ngram(pool, 202ULL, q_a, 3u, 4u, 2u, drafts, &from_pool);
    if (d_b != 0 || from_pool != 0) { kont_lineage_pool_destroy(pool); return 0; }

    /* Tenant A gets exact sibling trajectory `[40, 50, 60, 70]` with exact `match_len == 3`. */
    uint32_t mlen_a = 0u;
    int32_t d_a = kont_lineage_pool_propose_ex(pool, 101ULL, q_a, 3u, 4u, 2u, drafts, &mlen_a, &from_pool);
    if (d_a != 4 || mlen_a != 3u || from_pool != 1 || drafts[0] != 40 || drafts[1] != 50 || drafts[2] != 60 || drafts[3] != 70) {
        kont_lineage_pool_destroy(pool); return 0;
    }

    /* Phase I2: Verify w=15 long-trajectory proposal & exact match_len == 5. */
    const int32_t long_traj[20] = {1,2,3,4,5, 11,12,13,14,15,16,17,18,19,20,21,22,23,24,25};
    const int32_t q_long[5] = {1,2,3,4,5};
    int32_t drafts15[16] = {0};
    uint32_t mlen_15 = 0u;
    kont_lineage_pool_append(pool, 303ULL, long_traj, 20u, 1);
    int32_t d_15 = kont_lineage_pool_propose_ex(pool, 303ULL, q_long, 5u, 15u, 2u, drafts15, &mlen_15, &from_pool);
    if (d_15 != 15 || mlen_15 != 5u || from_pool != 1 || drafts15[0] != 11 || drafts15[14] != 25) {
        kont_lineage_pool_destroy(pool); return 0;
    }
    kont_lineage_pool_evict(pool, 303ULL);

    /* Strictly longer own-prompt match (4 tokens) beats shorter pool match (2 tokens). */
    const int32_t own_hist[12] = {1, 2, 20, 30, 91, 92, 93, 94, 1, 2, 20, 30};
    int32_t d_own = kont_lineage_pool_propose_ngram(pool, 101ULL, own_hist, 12u, 4u, 2u, drafts, &from_pool);
    if (d_own != 4 || from_pool != 0 || drafts[0] != 91 || drafts[3] != 94) {
        kont_lineage_pool_destroy(pool); return 0;
    }

    /* Separator boundary + wraparound stability across 10 chunks into cap=32. */
    for (int32_t c = 0; c < 10; ++c) {
        int32_t chunk[6] = {100 + c, 200 + c, 300 + c, 400 + c, 500 + c, 600 + c};
        kont_lineage_pool_append(pool, 101ULL, chunk, 6u, 1);
    }
    const int32_t q_last[2] = {109, 209};
    int32_t d_wrap = kont_lineage_pool_propose_ngram(pool, 101ULL, q_last, 2u, 4u, 2u, drafts, &from_pool);
    if (d_wrap != 4 || from_pool != 1 || drafts[0] != 309 || drafts[3] != 609) {
        kont_lineage_pool_destroy(pool); return 0;
    }
    /* Query ending at chunk tail `(509, 609)` must NOT cross separator/end! */
    const int32_t q_tail[2] = {509, 609};
    if (kont_lineage_pool_propose_ngram(pool, 101ULL, q_tail, 2u, 4u, 2u, drafts, &from_pool) != 0) {
        kont_lineage_pool_destroy(pool); return 0;
    }

    /* Evict & Clear zeroing. */
    kont_lineage_pool_evict(pool, 101ULL);
    if (kont_lineage_pool_active_lineages(pool) != 0u) { kont_lineage_pool_destroy(pool); return 0; }
    kont_lineage_pool_clear_all(pool);
    if (kont_lineage_pool_hits(pool) != 0ULL || kont_lineage_pool_appends(pool) != 0ULL) {
        kont_lineage_pool_destroy(pool); return 0;
    }

    /* 2. Adversarial Poison 0-ULP Equivalence on real backend (`cpu` or `metal`). */
    kont_model_t *m = kont_model_create(2u, 64u, 4u, 2u, 128u, 64u, 4u, 2026u);
    if (!m) { kont_lineage_pool_destroy(pool); return 0; }
    size_t bsz = kont_model_kv_block_bytes(m);
    kont_arena_t *arena = kont_arena_create(64u, bsz);
    kont_engine_t *eng  = arena ? kont_engine_create(backend_name, m, arena, 16u, 64u) : NULL;
    kont_batch_ctx_t *bc = eng ? kont_batch_ctx_create(m, 16u, 64u) : NULL;
    kont_seq_t *s_ref  = bc ? kont_seq_create(arena, 16u) : NULL;
    kont_seq_t *s_spec = s_ref ? kont_seq_create(arena, 16u) : NULL;
    if (!s_spec) {
        if (s_ref) kont_seq_release_all(s_ref);
        if (bc) kont_batch_ctx_destroy(bc);
        if (eng) kont_engine_destroy(eng);
        if (arena) kont_arena_destroy(arena);
        kont_model_destroy(m);
        kont_lineage_pool_destroy(pool);
        return 0;
    }

    const int32_t prompt[6] = {3, 7, 11, 15, 19, 23};
    int32_t ref_toks[12] = {0};
    uint64_t ref_hashes[12] = {0};
    int ok = 1;

    /* Reference serial B=1 greedy run. */
    int32_t cur_tok = prompt[5];
    for (uint32_t p = 0u; p < 5u; ++p) {
        kont_batch_reset(bc);
        kont_batch_push(bc, s_ref, p, prompt[p], NULL);
        if (kont_engine_batch_exec(eng, bc, 1, 0) != 1) ok = 0;
    }
    for (uint32_t s = 0u; s < 12u && ok; ++s) {
        kont_batch_reset(bc);
        kont_batch_push(bc, s_ref, 5u + s, cur_tok, NULL);
        if (kont_engine_batch_exec(eng, bc, 1, 1) != 1) { ok = 0; break; }
        ref_toks[s]   = kont_batch_result_token(bc, 0u);
        ref_hashes[s] = kont_engine_batch_logits_fnv64(eng, 0u);
        cur_tok       = ref_toks[s];
    }

    /* Poison lineage key 777 with deliberate garbage continuations matching prompt & ref prefix! */
    int32_t poison[12] = {19, 23, 61, 62, 63, 60, ref_toks[0], ref_toks[1], 55, 56, 57, 58};
    kont_lineage_pool_append(pool, 777ULL, poison, 12u, 1);

    /* Run speculative verify reading from poisoned pool + appending verified tokens. */
    int32_t hist[24];
    memcpy(hist, prompt, 6u * sizeof(int32_t));
    uint32_t hlen = 6u;
    for (uint32_t p = 0u; p < 5u && ok; ++p) {
        kont_batch_reset(bc);
        kont_batch_push(bc, s_spec, p, prompt[p], NULL);
        if (kont_engine_batch_exec(eng, bc, 1, 0) != 1) ok = 0;
    }
    uint32_t gen = 0u;
    int32_t spec_cur = prompt[5];
    while (gen < 12u && ok) {
        uint32_t max_w = (12u - gen > 4u) ? 4u : (12u - gen);
        int32_t btoks[8] = {0};
        uint32_t blens[1] = {0};
        int32_t nb = kont_lineage_pool_propose_tree(pool, 777ULL, hist, hlen, max_w, 2u, 1u,
                                                    btoks, blens, &from_pool);
        int32_t out_acc[8] = {0};
        int32_t win_b = -1;
        uint64_t out_h[8] = {0};
        int32_t acc = kont_engine_spec_tree_verify_step(eng, bc, s_spec, 5u + gen, spec_cur,
                                                        btoks, blens, (uint32_t)nb, max_w,
                                                        NULL, 1, 1, out_acc, &win_b, out_h);
        if (acc <= 0) { ok = 0; break; }
        for (int32_t k = 0; k < acc && gen < 12u; ++k) {
            if (out_acc[k] != ref_toks[gen] || out_h[k] != ref_hashes[gen]) { ok = 0; break; }
            hist[hlen++] = out_acc[k];
            spec_cur     = out_acc[k];
            gen++;
        }
    }

    kont_seq_release_all(s_ref);
    kont_seq_release_all(s_spec);
    if (kont_arena_live_blocks(arena) != 0u) ok = 0;
    kont_batch_ctx_destroy(bc);
    kont_engine_destroy(eng);
    kont_arena_destroy(arena);
    kont_model_destroy(m);
    kont_lineage_pool_destroy(pool);
    return ok ? 1 : 0;
}
