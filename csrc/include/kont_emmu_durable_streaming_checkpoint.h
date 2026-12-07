/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-1 Pure C11 Single-Source Contract for ADR-0132:
 *   Crash-Resumable Dual-Slot Cryptographically-Sealed Streaming Silicon
 *   Checkpoints (`Runtime.emmu +durable-streaming-checkpoint`).
 *
 * Strictly zero policy bits (`policy_bits == 0`), zero `getenv()`, zero
 * OpenSSL/libcrypto linkage, zero Metal/CUDA shader edits. Composes directly
 * with `kont_emmu_streaming_silicon_fabric.h` (ADR-0119) for monotonic cursor
 * partition and zero-duplicate cross-restart SSE resumption.
 */

#ifndef KONT_EMMU_DURABLE_STREAMING_CHECKPOINT_H
#define KONT_EMMU_DURABLE_STREAMING_CHECKPOINT_H

#include <stddef.h>
#include <stdint.h>

#include "kont_emmu_streaming_silicon_fabric.h"

#ifdef __cplusplus
extern "C" {
#endif

#define KONT_DSC_MAGIC                 0x4B445343u /* "KDSC" */
#define KONT_DSC_SCHEMA_VERSION        1u
#define KONT_DSC_CANONICAL_BYTES       88u
#define KONT_DSC_SEAL_BYTES            32u

#define KONT_DSC_CAP_FIPS_SHA_SEAL     (1u << 0)
#define KONT_DSC_CAP_CT_DIGEST_VERIFY  (1u << 1)
#define KONT_DSC_CAP_DUAL_SLOT_AB      (1u << 2)
#define KONT_DSC_CAP_POISON_PROOF_ROT  (1u << 3)
#define KONT_DSC_CAP_QUARANTINE_LATCH  (1u << 4)
#define KONT_DSC_CAP_ALL               0x1Fu

typedef enum {
    KONT_DSC_SLOT_VALID             = 0,
    KONT_DSC_SLOT_ABSENT            = 1,
    KONT_DSC_SLOT_CORRUPT           = 2,
    KONT_DSC_SLOT_TAMPERED          = 3,
    KONT_DSC_SLOT_INVALID_SCHEMA    = 4,
    KONT_DSC_SLOT_TENANT_MISMATCH   = 5,
    KONT_DSC_SLOT_GEOMETRY_MISMATCH = 6,
    KONT_DSC_SLOT_EXPIRED           = 7
} kont_dsc_slot_status_t;

typedef enum {
    KONT_DSC_ORIGIN_NONE            = 0,
    KONT_DSC_ORIGIN_PRIMARY         = 1,
    KONT_DSC_ORIGIN_PREVIOUS        = 2
} kont_dsc_origin_t;

typedef enum {
    KONT_DSC_REC_OK                 = 0,
    KONT_DSC_REC_TENANT_DENIED      = 1,
    KONT_DSC_REC_EXPIRED            = 2,
    KONT_DSC_REC_GEOMETRY_MISMATCH  = 3,
    KONT_DSC_REC_BOTH_REJECTED      = 4,
    KONT_DSC_REC_CURSOR_CONFLICT    = 5
} kont_dsc_recovery_status_t;

typedef enum {
    KONT_DSC_ROTATE_SKIP_ABSENT     = 0,
    KONT_DSC_ROTATE_PROMOTE         = 1,
    KONT_DSC_ROTATE_SKIP_POISONED   = 2,
    KONT_DSC_ROTATE_REJECT_REGRESS  = 3
} kont_dsc_rotation_action_t;

typedef struct {
    uint32_t magic;
    uint32_t schema_version;
    uint32_t tenant_domain;
    uint32_t quarantine_latched;
    uint32_t audit_exact;
    uint64_t session_key_hash;
    uint64_t epoch_gen;
    uint64_t total_tokens;
    uint64_t committed_seq;
    uint64_t chunk_tokens;
    uint64_t slot_bytes;
    uint64_t created_ms;
    uint64_t ttl_ms;
    uint64_t geometry_digest;
} kont_dsc_record_t;

typedef struct {
    uint32_t admitted;
    uint32_t http_status;
    uint32_t recovery_status;
    uint32_t chosen_origin;
    uint32_t slot_a_status;
    uint32_t slot_b_status;
    uint32_t fallback_used;
    uint32_t self_heal_primary;
    uint32_t effective_quarantine;
    uint32_t effective_audit_exact;
    uint32_t force_full_restore;
    uint32_t allow_escape_compaction;
    uint32_t cursor_status;
    uint32_t is_done;
    uint64_t recovered_epoch_gen;
    uint64_t next_epoch_gen;
    uint64_t recovered_committed_seq;
    uint64_t emit_start;
    uint64_t emit_end;
    uint64_t emit_count;
    uint64_t next_committed_seq;
    uint64_t total_tokens;
    uint64_t chunk_tokens;
    uint64_t slot_bytes;
    uint64_t created_ms;
    uint64_t ttl_ms;
    uint64_t geometry_digest;
    uint32_t policy_bits;
} kont_dsc_recovery_plan_t;

typedef struct {
    uint32_t allow_write;
    uint32_t rotate_primary_to_prev;
    uint32_t rotation_action;
    uint32_t http_status;
    uint32_t policy_bits;
} kont_dsc_rotation_plan_t;

static inline void kont_dsc_put_le32(uint8_t *dst, uint32_t v) {
    dst[0] = (uint8_t)(v & 0xFFu);
    dst[1] = (uint8_t)((v >> 8) & 0xFFu);
    dst[2] = (uint8_t)((v >> 16) & 0xFFu);
    dst[3] = (uint8_t)((v >> 24) & 0xFFu);
}

static inline void kont_dsc_put_le64(uint8_t *dst, uint64_t v) {
    dst[0] = (uint8_t)(v & 0xFFu);
    dst[1] = (uint8_t)((v >> 8) & 0xFFu);
    dst[2] = (uint8_t)((v >> 16) & 0xFFu);
    dst[3] = (uint8_t)((v >> 24) & 0xFFu);
    dst[4] = (uint8_t)((v >> 32) & 0xFFu);
    dst[5] = (uint8_t)((v >> 40) & 0xFFu);
    dst[6] = (uint8_t)((v >> 48) & 0xFFu);
    dst[7] = (uint8_t)((v >> 56) & 0xFFu);
}

/* Deterministic 88-byte little-endian canonical serialization (zero struct
 * padding ambiguity across ARM64/x86_64 compilers). */
static inline void kont_dsc_canonical_serialize(
    const kont_dsc_record_t *rec,
    uint8_t out_buf[KONT_DSC_CANONICAL_BYTES])
{
    uint32_t flags = ((rec->quarantine_latched != 0u) ? 1u : 0u) |
                     ((rec->audit_exact != 0u) ? 2u : 0u);
    kont_dsc_put_le32(out_buf + 0u,  rec->magic);
    kont_dsc_put_le32(out_buf + 4u,  rec->schema_version);
    kont_dsc_put_le32(out_buf + 8u,  rec->tenant_domain);
    kont_dsc_put_le32(out_buf + 12u, flags);
    kont_dsc_put_le64(out_buf + 16u, rec->session_key_hash);
    kont_dsc_put_le64(out_buf + 24u, rec->epoch_gen);
    kont_dsc_put_le64(out_buf + 32u, rec->total_tokens);
    kont_dsc_put_le64(out_buf + 40u, rec->committed_seq);
    kont_dsc_put_le64(out_buf + 48u, rec->chunk_tokens);
    kont_dsc_put_le64(out_buf + 56u, rec->slot_bytes);
    kont_dsc_put_le64(out_buf + 64u, rec->created_ms);
    kont_dsc_put_le64(out_buf + 72u, rec->ttl_ms);
    kont_dsc_put_le64(out_buf + 80u, rec->geometry_digest);
}

/* Constant-time 32-byte digest comparison (no early-exit timing leak). */
static inline uint32_t kont_dsc_ct_eq_seal(
    const uint8_t a[KONT_DSC_SEAL_BYTES],
    const uint8_t b[KONT_DSC_SEAL_BYTES])
{
    uint32_t diff = 0u;
    for (uint32_t i = 0u; i < KONT_DSC_SEAL_BYTES; ++i) {
        diff |= (uint32_t)(a[i] ^ b[i]);
    }
    return (diff == 0u) ? 1u : 0u;
}

/* Structural validity check (pure numeric invariants, no I/O). */
static inline uint32_t kont_dsc_validate_structural(const kont_dsc_record_t *rec) {
    if (!rec) {
        return 0u;
    }
    if (rec->magic != KONT_DSC_MAGIC) {
        return 0u;
    }
    if (rec->schema_version != KONT_DSC_SCHEMA_VERSION) {
        return 0u;
    }
    if (rec->tenant_domain == 0u) {
        return 0u;
    }
    if (rec->session_key_hash == 0u) {
        return 0u;
    }
    if (rec->epoch_gen == 0u) {
        return 0u;
    }
    if (rec->total_tokens == 0u || rec->total_tokens > (uint64_t)KONT_SSF_MAX_TOTAL_TOKENS) {
        return 0u;
    }
    if (rec->committed_seq > rec->total_tokens) {
        return 0u;
    }
    if (rec->chunk_tokens == 0u || rec->chunk_tokens > (uint64_t)KONT_SSF_MAX_CHUNK_TOKENS) {
        return 0u;
    }
    if (rec->ttl_ms == 0u) {
        return 0u;
    }
    if (rec->geometry_digest == 0u) {
        return 0u;
    }
    if (rec->quarantine_latched > 1u || rec->audit_exact > 1u) {
        return 0u;
    }
    return 1u;
}

/* Evaluate one checkpoint slot (Slot A primary or Slot B previous) in strict
 * fail-closed security priority order. */
static inline uint32_t kont_dsc_evaluate_slot(
    uint32_t slot_present,
    uint32_t parse_ok,
    uint32_t seal_verified,
    const kont_dsc_record_t *rec,
    uint32_t req_tenant,
    uint64_t expected_session_hash,
    uint64_t expected_geom_digest,
    uint64_t now_ms)
{
    if (slot_present == 0u) {
        return (uint32_t)KONT_DSC_SLOT_ABSENT;
    }
    if (parse_ok == 0u || !rec) {
        return (uint32_t)KONT_DSC_SLOT_CORRUPT;
    }
    if (seal_verified == 0u) {
        return (uint32_t)KONT_DSC_SLOT_TAMPERED;
    }
    if (kont_dsc_validate_structural(rec) == 0u) {
        return (uint32_t)KONT_DSC_SLOT_INVALID_SCHEMA;
    }
    if (expected_session_hash == 0u || rec->session_key_hash != expected_session_hash) {
        return (uint32_t)KONT_DSC_SLOT_TAMPERED;
    }
    if (req_tenant == 0u || rec->tenant_domain != req_tenant) {
        return (uint32_t)KONT_DSC_SLOT_TENANT_MISMATCH;
    }
    if (expected_geom_digest == 0u || rec->geometry_digest != expected_geom_digest) {
        return (uint32_t)KONT_DSC_SLOT_GEOMETRY_MISMATCH;
    }
    if (now_ms < rec->created_ms) {
        return (uint32_t)KONT_DSC_SLOT_EXPIRED;
    }
    if ((now_ms - rec->created_ms) > rec->ttl_ms) {
        return (uint32_t)KONT_DSC_SLOT_EXPIRED;
    }
    return (uint32_t)KONT_DSC_SLOT_VALID;
}

/* Dual-Slot A/B cryptographic arbitration, primary self-heal planning,
 * monotonic quarantine latch preservation, and exact cursor partition. */
static inline void kont_dsc_plan_ab_recovery(
    uint32_t slot_a_present,
    uint32_t slot_a_parse_ok,
    uint32_t slot_a_seal_verified,
    const kont_dsc_record_t *slot_a,
    uint32_t slot_b_present,
    uint32_t slot_b_parse_ok,
    uint32_t slot_b_seal_verified,
    const kont_dsc_record_t *slot_b,
    uint32_t req_tenant,
    uint64_t expected_session_hash,
    uint64_t expected_geom_digest,
    uint64_t now_ms,
    uint64_t client_cursor,
    uint32_t live_firewall_quarantined,
    kont_dsc_recovery_plan_t *out)
{
    uint32_t sa = 0u;
    uint32_t sb = 0u;
    const kont_dsc_record_t *winner = (const kont_dsc_record_t *)0;

    if (!out) {
        return;
    }

    out->admitted                = 0u;
    out->http_status             = 409u;
    out->recovery_status         = (uint32_t)KONT_DSC_REC_BOTH_REJECTED;
    out->chosen_origin           = (uint32_t)KONT_DSC_ORIGIN_NONE;
    out->slot_a_status           = (uint32_t)KONT_DSC_SLOT_ABSENT;
    out->slot_b_status           = (uint32_t)KONT_DSC_SLOT_ABSENT;
    out->fallback_used           = 0u;
    out->self_heal_primary       = 0u;
    out->effective_quarantine    = (live_firewall_quarantined != 0u) ? 1u : 0u;
    out->effective_audit_exact   = (live_firewall_quarantined != 0u) ? 1u : 0u;
    out->force_full_restore      = (live_firewall_quarantined != 0u) ? 1u : 0u;
    out->allow_escape_compaction = (live_firewall_quarantined != 0u) ? 0u : 1u;
    out->cursor_status           = (uint32_t)KONT_SSF_CURSOR_INVALID;
    out->is_done                 = 0u;
    out->recovered_epoch_gen     = 0u;
    out->next_epoch_gen          = 0u;
    out->recovered_committed_seq = 0u;
    out->emit_start              = 0u;
    out->emit_end                = 0u;
    out->emit_count              = 0u;
    out->next_committed_seq      = 0u;
    out->total_tokens            = 0u;
    out->chunk_tokens            = 0u;
    out->slot_bytes              = 0u;
    out->created_ms              = 0u;
    out->ttl_ms                  = 0u;
    out->geometry_digest         = 0u;
    out->policy_bits             = 0u;

    if (req_tenant == 0u) {
        out->http_status     = 403u;
        out->recovery_status = (uint32_t)KONT_DSC_REC_TENANT_DENIED;
        return;
    }

    sa = kont_dsc_evaluate_slot(slot_a_present, slot_a_parse_ok, slot_a_seal_verified,
                                slot_a, req_tenant, expected_session_hash,
                                expected_geom_digest, now_ms);
    sb = kont_dsc_evaluate_slot(slot_b_present, slot_b_parse_ok, slot_b_seal_verified,
                                slot_b, req_tenant, expected_session_hash,
                                expected_geom_digest, now_ms);
    out->slot_a_status = sa;
    out->slot_b_status = sb;

    if (sa == (uint32_t)KONT_DSC_SLOT_VALID && sb == (uint32_t)KONT_DSC_SLOT_VALID) {
        if (slot_b->epoch_gen > slot_a->epoch_gen) {
            winner                 = slot_b;
            out->chosen_origin     = (uint32_t)KONT_DSC_ORIGIN_PREVIOUS;
            out->fallback_used     = 1u;
            out->self_heal_primary = 1u;
        } else {
            winner                 = slot_a;
            out->chosen_origin     = (uint32_t)KONT_DSC_ORIGIN_PRIMARY;
            out->fallback_used     = 0u;
            out->self_heal_primary = 0u;
        }
    } else if (sa == (uint32_t)KONT_DSC_SLOT_VALID) {
        winner                 = slot_a;
        out->chosen_origin     = (uint32_t)KONT_DSC_ORIGIN_PRIMARY;
        out->fallback_used     = 0u;
        out->self_heal_primary = 0u;
    } else if (sb == (uint32_t)KONT_DSC_SLOT_VALID) {
        winner                 = slot_b;
        out->chosen_origin     = (uint32_t)KONT_DSC_ORIGIN_PREVIOUS;
        out->fallback_used     = 1u;
        out->self_heal_primary = 1u;
    } else {
        if (sa == (uint32_t)KONT_DSC_SLOT_TENANT_MISMATCH ||
            sb == (uint32_t)KONT_DSC_SLOT_TENANT_MISMATCH) {
            out->http_status     = 403u;
            out->recovery_status = (uint32_t)KONT_DSC_REC_TENANT_DENIED;
        } else if (sa == (uint32_t)KONT_DSC_SLOT_EXPIRED ||
                   sb == (uint32_t)KONT_DSC_SLOT_EXPIRED) {
            out->http_status     = 410u;
            out->recovery_status = (uint32_t)KONT_DSC_REC_EXPIRED;
        } else if (sa == (uint32_t)KONT_DSC_SLOT_GEOMETRY_MISMATCH ||
                   sb == (uint32_t)KONT_DSC_SLOT_GEOMETRY_MISMATCH) {
            out->http_status     = 409u;
            out->recovery_status = (uint32_t)KONT_DSC_REC_GEOMETRY_MISMATCH;
        } else {
            out->http_status     = 409u;
            out->recovery_status = (uint32_t)KONT_DSC_REC_BOTH_REJECTED;
        }
        return;
    }

    /* Monotonic quarantine latch: restart can NEVER clear a latched Causal
     * Firewall quarantine, and live quarantine escalates immediately. */
    {
        uint32_t eff_q = (winner->quarantine_latched != 0u || live_firewall_quarantined != 0u) ? 1u : 0u;
        uint32_t eff_a = (winner->audit_exact != 0u || eff_q != 0u) ? 1u : 0u;
        uint32_t emit_s = 0u;
        uint32_t emit_e = 0u;
        uint32_t emit_c = 0u;
        uint32_t cur_st = 0u;

        out->effective_quarantine    = eff_q;
        out->effective_audit_exact   = eff_a;
        out->force_full_restore      = eff_q;
        out->allow_escape_compaction = (eff_q != 0u) ? 0u : 1u;
        out->recovered_epoch_gen     = winner->epoch_gen;
        out->recovered_committed_seq = winner->committed_seq;
        out->total_tokens            = winner->total_tokens;
        out->chunk_tokens            = winner->chunk_tokens;
        out->slot_bytes              = winner->slot_bytes;
        out->created_ms              = winner->created_ms;
        out->ttl_ms                  = winner->ttl_ms;
        out->geometry_digest         = winner->geometry_digest;

        cur_st = kont_ssf_validate_cursor(
            (uint32_t)winner->committed_seq,
            (client_cursor > (uint64_t)UINT32_MAX) ? UINT32_MAX : (uint32_t)client_cursor,
            (uint32_t)winner->total_tokens,
            (uint32_t)winner->chunk_tokens,
            &emit_s,
            &emit_e,
            &emit_c);

        out->cursor_status = cur_st;
        if ((cur_st != (uint32_t)KONT_SSF_CURSOR_OK &&
             cur_st != (uint32_t)KONT_SSF_CURSOR_DONE) ||
            client_cursor > (uint64_t)UINT32_MAX) {
            out->admitted        = 0u;
            out->http_status     = 409u;
            out->recovery_status = (uint32_t)KONT_DSC_REC_CURSOR_CONFLICT;
            return;
        }

        out->admitted           = 1u;
        out->http_status        = 200u;
        out->recovery_status    = (uint32_t)KONT_DSC_REC_OK;
        out->emit_start         = (uint64_t)emit_s;
        out->emit_end           = (uint64_t)emit_e;
        out->emit_count         = (uint64_t)emit_c;
        out->next_committed_seq = (uint64_t)emit_e;
        out->is_done            = (cur_st == (uint32_t)KONT_SSF_CURSOR_DONE ||
                                   emit_e >= (uint32_t)winner->total_tokens) ? 1u : 0u;
        out->next_epoch_gen     = (winner->epoch_gen < UINT64_MAX) ? (winner->epoch_gen + 1u) : UINT64_MAX;
    }
}

/* Poison-proof Dual-Slot A/B rotation guard:
 *   - NEVER rotates a corrupted, tampered, or schema-invalid primary into Slot B!
 *   - Fail-closed 409 if the incoming checkpoint regresses epoch_gen,
 *     committed_seq, tenant_domain, session_key_hash, or quarantine_latched! */
static inline void kont_dsc_allow_rotate_primary_to_prev(
    uint32_t primary_present,
    uint32_t primary_parse_ok,
    uint32_t primary_seal_verified,
    const kont_dsc_record_t *primary_rec,
    const kont_dsc_record_t *new_rec,
    kont_dsc_rotation_plan_t *out)
{
    if (!out) {
        return;
    }

    out->allow_write            = 0u;
    out->rotate_primary_to_prev = 0u;
    out->rotation_action        = (uint32_t)KONT_DSC_ROTATE_REJECT_REGRESS;
    out->http_status            = 409u;
    out->policy_bits            = 0u;

    if (kont_dsc_validate_structural(new_rec) == 0u) {
        return;
    }

    if (primary_present == 0u) {
        out->allow_write            = 1u;
        out->rotate_primary_to_prev = 0u;
        out->rotation_action        = (uint32_t)KONT_DSC_ROTATE_SKIP_ABSENT;
        out->http_status            = 200u;
        return;
    }

    if (primary_parse_ok == 0u ||
        primary_seal_verified == 0u ||
        kont_dsc_validate_structural(primary_rec) == 0u) {
        /* Existing primary is corrupted or tampered: allow overwriting primary
         * with the fresh cryptographically valid new_rec, but DO NOT rotate the
         * poisoned primary into Slot B (.prev)! */
        out->allow_write            = 1u;
        out->rotate_primary_to_prev = 0u;
        out->rotation_action        = (uint32_t)KONT_DSC_ROTATE_SKIP_POISONED;
        out->http_status            = 200u;
        return;
    }

    /* Existing primary is cryptographically valid: enforce strict identity and
     * monotonic epoch/cursor/quarantine progression before promoting it to Slot B. */
    if (primary_rec->tenant_domain != new_rec->tenant_domain ||
        primary_rec->session_key_hash != new_rec->session_key_hash ||
        primary_rec->geometry_digest != new_rec->geometry_digest ||
        new_rec->epoch_gen <= primary_rec->epoch_gen ||
        new_rec->committed_seq < primary_rec->committed_seq ||
        (primary_rec->quarantine_latched != 0u && new_rec->quarantine_latched == 0u)) {
        out->allow_write            = 0u;
        out->rotate_primary_to_prev = 0u;
        out->rotation_action        = (uint32_t)KONT_DSC_ROTATE_REJECT_REGRESS;
        out->http_status            = 409u;
        return;
    }

    out->allow_write            = 1u;
    out->rotate_primary_to_prev = 1u;
    out->rotation_action        = (uint32_t)KONT_DSC_ROTATE_PROMOTE;
    out->http_status            = 200u;
}

/* C ABI exports implemented in csrc/core/substrate_durable_streaming_checkpoint.c */
uint32_t kont_substrate_dsc_caps(void);

uint64_t kont_substrate_dsc_geometry_digest(
    uint32_t n_layers,
    uint32_t n_experts,
    uint32_t hidden_dim,
    uint32_t shared_ffn,
    uint32_t expert_ffn,
    uint32_t vocab_size,
    uint32_t top_k);

uint64_t kont_substrate_dsc_session_key_hash(
    const uint8_t *session_id_bytes,
    uint32_t session_id_len);

int32_t kont_substrate_dsc_seal_record(
    const uint64_t params[12],
    uint8_t out_seal[KONT_DSC_SEAL_BYTES]);

int32_t kont_substrate_dsc_verify_and_plan_recovery(
    const uint64_t slot_a_params[12],
    const uint8_t slot_a_seal[KONT_DSC_SEAL_BYTES],
    const uint64_t slot_b_params[12],
    const uint8_t slot_b_seal[KONT_DSC_SEAL_BYTES],
    const uint64_t req_params[8],
    uint64_t out_plan[16]);

int32_t kont_substrate_dsc_check_rotation(
    const uint64_t old_params[12],
    const uint8_t old_seal[KONT_DSC_SEAL_BYTES],
    const uint64_t new_params[12],
    uint32_t primary_present,
    uint32_t primary_parse_ok,
    uint32_t out_res[4]);

#ifdef __cplusplus
}
#endif

#endif /* KONT_EMMU_DURABLE_STREAMING_CHECKPOINT_H */
