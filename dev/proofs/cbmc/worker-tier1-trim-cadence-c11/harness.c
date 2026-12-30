/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * CBMC Bounded C11 Verification Harness for:
 *   - WTC-1: Worker-hosted Tier-1 cross-vocab probe admission & biased u32 margin codec
 *   - WTC-2: Monotonic worker-to-coordinator cold-expert trim telemetry merge
 *   - WTC-3: Live multi-turn Bucket-3 Split-Merkle cadence driving & tail bound
 *
 * Supports 6 intentional mutation flags (`-DMUTANT_1 .. -DMUTANT_6`) for 100%
 * mutant-kill verification.
 */

#include <assert.h>
#include <stdbool.h>
#include <stdint.h>

#ifdef __CPROVER__
extern uint32_t nondet_uint32(void);
extern int32_t  nondet_int32(void);
extern bool     nondet_bool(void);
#else
static uint32_t nondet_uint32(void) { return 0; }
static int32_t  nondet_int32(void)  { return 0; }
static bool     nondet_bool(void)   { return false; }
#endif

#define KGS4_MARGIN_BIAS 1000000u
#define WTC_MAX_PROMPT_BYTES 4096u
#define WTC_MAX_LEMMA_BYTES  256u

static uint32_t worker_tier1_probe_admission(
    bool shutting_down, bool slot_loaded, bool prog_ready,
    uint32_t active_turns, uint32_t vm_pressure,
    uint32_t prompt_bytes, uint32_t lemma_bytes,
    uint32_t max_prompt_bytes, uint32_t max_lemma_bytes) {
#ifdef MUTANT_1
    /* Mutant 1: ignores active_turns > 0 (foreground interference!) */
    (void)active_turns;
    if (shutting_down || !slot_loaded || !prog_ready ||
        vm_pressure > 0u ||
        prompt_bytes == 0u || lemma_bytes == 0u ||
        prompt_bytes > max_prompt_bytes || lemma_bytes > max_lemma_bytes) {
        return 0u;
    }
    return 1u;
#elif defined(MUTANT_2)
    /* Mutant 2: ignores slot_loaded == false (unsolicited multi-GB cold load!) */
    (void)slot_loaded;
    if (shutting_down || !prog_ready ||
        active_turns > 0u || vm_pressure > 0u ||
        prompt_bytes == 0u || lemma_bytes == 0u ||
        prompt_bytes > max_prompt_bytes || lemma_bytes > max_lemma_bytes) {
        return 0u;
    }
    return 1u;
#else
    if (shutting_down || !slot_loaded || !prog_ready ||
        active_turns > 0u || vm_pressure > 0u ||
        prompt_bytes == 0u || lemma_bytes == 0u ||
        prompt_bytes > max_prompt_bytes || lemma_bytes > max_lemma_bytes) {
        return 0u;
    }
    return 1u;
#endif
}

static uint32_t encode_biased_margin_u32(int32_t margin_milli) {
#ifdef MUTANT_3
    /* Mutant 3: omits floor clamp -> underflows uint32 on large negative margin */
    return (uint32_t)(margin_milli + (int32_t)KGS4_MARGIN_BIAS);
#else
    int64_t sum = (int64_t)margin_milli + (int64_t)KGS4_MARGIN_BIAS;
    if (sum < 0) return 0u;
    if (sum > 2000000) return 2000000u;
    return (uint32_t)sum;
#endif
}

static int32_t decode_biased_margin_i32(uint32_t biased) {
    if (biased > 2000000u) biased = 2000000u;
    return (int32_t)biased - (int32_t)KGS4_MARGIN_BIAS;
}

static bool worker_trim_snapshot_accept(
    uint32_t prev_trims, uint32_t prev_bytes, uint32_t prev_spans,
    uint32_t cand_trims, uint32_t cand_async, uint32_t cand_sync,
    uint32_t cand_urgent, uint32_t cand_bytes, uint32_t cand_spans) {
#ifdef MUTANT_4
    /* Mutant 4: allows regressing trims (out-of-order RPC rollback!) */
    return ((uint64_t)cand_async + (uint64_t)cand_sync == (uint64_t)cand_trims) &&
           (cand_urgent <= cand_sync) &&
           (prev_bytes <= cand_bytes) &&
           (prev_spans <= cand_spans);
#elif defined(MUTANT_5)
    /* Mutant 5: drops async + sync == trims conservation check */
    (void)cand_async;
    return (cand_urgent <= cand_sync) &&
           (prev_trims <= cand_trims) &&
           (prev_bytes <= cand_bytes) &&
           (prev_spans <= cand_spans);
#else
    return ((uint64_t)cand_async + (uint64_t)cand_sync == (uint64_t)cand_trims) &&
           (cand_urgent <= cand_sync) &&
           (prev_trims <= cand_trims) &&
           (prev_bytes <= cand_bytes) &&
           (prev_spans <= cand_spans);
#endif
}

static uint64_t gateway_bucket3_cadence_step(
    uint32_t tokens_before, uint32_t cut_interval,
    uint32_t tail_limit, uint32_t emitted_tokens) {
    if (cut_interval == 0u || tail_limit <= cut_interval || tail_limit > 256u) {
        return 0u;
    }
    uint64_t total = (uint64_t)tokens_before + (uint64_t)emitted_tokens;
    uint64_t cuts_added = total / (uint64_t)cut_interval;
#ifdef MUTANT_6
    /* Mutant 6: fails to wrap tokens modulo cut_interval -> breaches tail_limit */
    uint64_t toks_after = total;
#else
    uint64_t toks_after = total % (uint64_t)cut_interval;
#endif
    return ((cuts_added * 512u + toks_after) * 2u) + 1u;
}

int main(void) {
    /* 1. Verify WTC-1 admission safety */
    bool sd = nondet_bool();
    bool loaded = nondet_bool();
    bool ready = nondet_bool();
    uint32_t active = nondet_uint32();
    uint32_t vmp = nondet_uint32();
    uint32_t plen = nondet_uint32();
    uint32_t llen = nondet_uint32();
    if (active <= 8u && vmp <= 3u && plen <= 8192u && llen <= 512u) {
        uint32_t act = worker_tier1_probe_admission(
            sd, loaded, ready, active, vmp, plen, llen,
            WTC_MAX_PROMPT_BYTES, WTC_MAX_LEMMA_BYTES);
        if (active > 0u) assert(act == 0u);
        if (!loaded) assert(act == 0u);
        if (vmp > 0u) assert(act == 0u);
        if (plen == 0u || llen == 0u || plen > WTC_MAX_PROMPT_BYTES || llen > WTC_MAX_LEMMA_BYTES) {
            assert(act == 0u);
        }
        if (!sd && loaded && ready && active == 0u && vmp == 0u &&
            plen >= 1u && plen <= WTC_MAX_PROMPT_BYTES &&
            llen >= 1u && llen <= WTC_MAX_LEMMA_BYTES) {
            assert(act == 1u);
        }
    }

    /* 2. Verify signed <-> biased u32 margin roundtrip and clamping */
    int32_t m = nondet_int32();
    if (m >= -2000000 && m <= 2000000) {
        uint32_t enc = encode_biased_margin_u32(m);
        assert(enc <= 2000000u);
        int32_t dec = decode_biased_margin_i32(enc);
        if (m >= -1000000 && m <= 1000000) {
            assert(dec == m);
        } else if (m < -1000000) {
            assert(enc == 0u && dec == -1000000);
        } else {
            assert(enc == 2000000u && dec == 1000000);
        }
    }

    /* 3. Verify WTC-2 monotonic trim snapshot merge */
    uint32_t pt = nondet_uint32();
    uint32_t pb = nondet_uint32();
    uint32_t ps = nondet_uint32();
    uint32_t ct = nondet_uint32();
    uint32_t ca = nondet_uint32();
    uint32_t cs = nondet_uint32();
    uint32_t cu = nondet_uint32();
    uint32_t cb = nondet_uint32();
    uint32_t csp = nondet_uint32();
    if (pt <= 1000u && pb <= 100000u && ps <= 100000u &&
        ct <= 1000u && ca <= 1000u && cs <= 1000u && cu <= 1000u &&
        cb <= 100000u && csp <= 100000u) {
        bool acc = worker_trim_snapshot_accept(pt, pb, ps, ct, ca, cs, cu, cb, csp);
        if (ct < pt) assert(!acc);
        if (ca + cs != ct) assert(!acc);
        if (acc) {
            assert(ct >= pt && cb >= pb && csp >= ps);
            assert(ca + cs == ct && cu <= cs);
        }
    }

    /* 4. Verify WTC-3 live Bucket-3 cadence step */
    uint32_t tb = nondet_uint32();
    uint32_t ci = nondet_uint32();
    uint32_t tl = nondet_uint32();
    uint32_t em = nondet_uint32();
    if (tb <= 256u && ci <= 64u && tl <= 300u && em <= 512u) {
        uint64_t packed = gateway_bucket3_cadence_step(tb, ci, tl, em);
        if (ci == 0u || tl <= ci || tl > 256u) {
            assert(packed == 0u);
        } else {
            assert((packed & 1u) == 1u);
            uint64_t toks_after = (packed >> 1u) % 512u;
            uint64_t cuts_added = (packed >> 1u) / 512u;
            assert(toks_after < (uint64_t)ci);
            assert(toks_after < (uint64_t)tl);
            assert(cuts_added == ((uint64_t)tb + (uint64_t)em) / (uint64_t)ci);
            assert(toks_after == ((uint64_t)tb + (uint64_t)em) % (uint64_t)ci);
        }
    }
    return 0;
}
