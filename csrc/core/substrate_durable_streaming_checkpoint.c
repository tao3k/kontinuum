/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Plane-1 Pure C11 Implementation for ADR-0132:
 *   Crash-Resumable Dual-Slot Cryptographically-Sealed Streaming Silicon
 *   Checkpoints (`csrc/core/substrate_durable_streaming_checkpoint.c`).
 *
 * Uses pure C11 FIPS 180-4 SHA-256 (`csrc/core/kont_sha256.h`) directly with
 * ZERO OpenSSL/libcrypto linkage, ZERO `getenv()`, and `policy_bits == 0`.
 */

#include "kont_emmu_durable_streaming_checkpoint.h"
#include "kont_sha256.h"

#include <string.h>

static const uint8_t KONT_DSC_DOMAIN_TAG[24] = {
    'K','O','N','T','_','D','S','C','_',
    'S','T','R','E','A','M','_','C','K','P','T','_','V','1','\0'
};

static const uint8_t KONT_DSC_GEOM_TAG[20] = {
    'K','O','N','T','_','D','S','C','_','G','E','O','M','_','V','1','_','T','A','G'
};

static const uint8_t KONT_DSC_SESS_TAG[20] = {
    'K','O','N','T','_','D','S','C','_','S','E','S','S','_','V','1','_','T','A','G'
};

static uint64_t kont_dsc_load_le64(const uint8_t b[8]) {
    return ((uint64_t)b[0]) |
           ((uint64_t)b[1] << 8) |
           ((uint64_t)b[2] << 16) |
           ((uint64_t)b[3] << 24) |
           ((uint64_t)b[4] << 32) |
           ((uint64_t)b[5] << 40) |
           ((uint64_t)b[6] << 48) |
           ((uint64_t)b[7] << 56);
}

/* Decode 12-word uint64 ABI parameter array into a canonical kont_dsc_record_t:
 *   [0]  tenant_domain        (u32 in low 32 bits; high 32 must be 0)
 *   [1]  session_key_hash     (u64)
 *   [2]  epoch_gen            (u64)
 *   [3]  total_tokens         (u64)
 *   [4]  committed_seq        (u64)
 *   [5]  chunk_tokens         (u64)
 *   [6]  slot_bytes           (u64)
 *   [7]  created_ms           (u64)
 *   [8]  ttl_ms               (u64)
 *   [9]  quarantine_latched   (0 or 1)
 *   [10] audit_exact          (0 or 1)
 *   [11] geometry_digest      (u64)
 */
static int kont_dsc_unpack_params(const uint64_t params[12], kont_dsc_record_t *rec) {
    if (!params || !rec) {
        return 0;
    }
    if (params[0] > (uint64_t)UINT32_MAX || params[9] > 1u || params[10] > 1u) {
        return 0;
    }
    rec->magic              = KONT_DSC_MAGIC;
    rec->schema_version     = KONT_DSC_SCHEMA_VERSION;
    rec->tenant_domain      = (uint32_t)params[0];
    rec->session_key_hash   = params[1];
    rec->epoch_gen          = params[2];
    rec->total_tokens       = params[3];
    rec->committed_seq      = params[4];
    rec->chunk_tokens       = params[5];
    rec->slot_bytes         = params[6];
    rec->created_ms         = params[7];
    rec->ttl_ms             = params[8];
    rec->quarantine_latched = (uint32_t)params[9];
    rec->audit_exact        = (uint32_t)params[10];
    rec->geometry_digest    = params[11];
    return 1;
}

static void kont_dsc_compute_sha_seal(
    const kont_dsc_record_t *rec,
    uint8_t out_seal[KONT_DSC_SEAL_BYTES])
{
    uint8_t canon[KONT_DSC_CANONICAL_BYTES];
    kont_sha256_ctx_t ctx;
    kont_dsc_canonical_serialize(rec, canon);
    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, KONT_DSC_DOMAIN_TAG, sizeof(KONT_DSC_DOMAIN_TAG));
    kont_sha256_update(&ctx, canon, sizeof(canon));
    kont_sha256_final(&ctx, out_seal);
}

uint32_t kont_substrate_dsc_caps(void) {
    return KONT_DSC_CAP_ALL;
}

uint64_t kont_substrate_dsc_geometry_digest(
    uint32_t n_layers,
    uint32_t n_experts,
    uint32_t hidden_dim,
    uint32_t shared_ffn,
    uint32_t expert_ffn,
    uint32_t vocab_size,
    uint32_t top_k)
{
    kont_sha256_ctx_t ctx;
    uint8_t digest[32];
    uint64_t v = 0u;
    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, KONT_DSC_GEOM_TAG, sizeof(KONT_DSC_GEOM_TAG));
    kont_sha256_update_le32(&ctx, n_layers);
    kont_sha256_update_le32(&ctx, n_experts);
    kont_sha256_update_le32(&ctx, hidden_dim);
    kont_sha256_update_le32(&ctx, shared_ffn);
    kont_sha256_update_le32(&ctx, expert_ffn);
    kont_sha256_update_le32(&ctx, vocab_size);
    kont_sha256_update_le32(&ctx, top_k);
    kont_sha256_final(&ctx, digest);
    v = kont_dsc_load_le64(digest);
    return (v == 0u) ? 1u : v;
}

uint64_t kont_substrate_dsc_session_key_hash(
    const uint8_t *session_id_bytes,
    uint32_t session_id_len)
{
    kont_sha256_ctx_t ctx;
    uint8_t digest[32];
    uint64_t v = 0u;
    if (!session_id_bytes || session_id_len == 0u) {
        return 0u;
    }
    kont_sha256_init(&ctx);
    kont_sha256_update(&ctx, KONT_DSC_SESS_TAG, sizeof(KONT_DSC_SESS_TAG));
    kont_sha256_update_le32(&ctx, session_id_len);
    kont_sha256_update(&ctx, session_id_bytes, (size_t)session_id_len);
    kont_sha256_final(&ctx, digest);
    v = kont_dsc_load_le64(digest);
    return (v == 0u) ? 1u : v;
}

int32_t kont_substrate_dsc_seal_record(
    const uint64_t params[12],
    uint8_t out_seal[KONT_DSC_SEAL_BYTES])
{
    kont_dsc_record_t rec;
    if (!params || !out_seal) {
        return -1;
    }
    memset(out_seal, 0, KONT_DSC_SEAL_BYTES);
    if (!kont_dsc_unpack_params(params, &rec)) {
        return -2;
    }
    if (kont_dsc_validate_structural(&rec) == 0u) {
        return -3;
    }
    kont_dsc_compute_sha_seal(&rec, out_seal);
    return 0;
}

/* req_params[8]:
 *   [0] req_tenant (u32; high 32 must be 0 -> else 403)
 *   [1] expected_session_hash
 *   [2] expected_geom_digest
 *   [3] now_ms
 *   [4] client_cursor
 *   [5] live_firewall_quarantined (0/1)
 *   [6] slot_a_flags (bit 0 = present, bit 1 = parse_ok)
 *   [7] slot_b_flags (bit 0 = present, bit 1 = parse_ok)
 *
 * out_plan[16]:
 *   [0]  admitted
 *   [1]  http_status
 *   [2]  recovery_status
 *   [3]  chosen_origin
 *   [4]  slot_a_status
 *   [5]  slot_b_status
 *   [6]  fallback_used
 *   [7]  self_heal_primary
 *   [8]  effective_quarantine
 *   [9]  effective_audit_exact
 *   [10] cursor_status
 *   [11] is_done
 *   [12] recovered_epoch_gen
 *   [13] next_epoch_gen
 *   [14] emit_start
 *   [15] emit_end
 */
int32_t kont_substrate_dsc_verify_and_plan_recovery(
    const uint64_t slot_a_params[12],
    const uint8_t slot_a_seal[KONT_DSC_SEAL_BYTES],
    const uint64_t slot_b_params[12],
    const uint8_t slot_b_seal[KONT_DSC_SEAL_BYTES],
    const uint64_t req_params[8],
    uint64_t out_plan[16])
{
    kont_dsc_record_t rec_a;
    kont_dsc_record_t rec_b;
    kont_dsc_recovery_plan_t plan;
    uint32_t sa_present = 0u;
    uint32_t sa_parse   = 0u;
    uint32_t sa_seal_ok = 0u;
    uint32_t sb_present = 0u;
    uint32_t sb_parse   = 0u;
    uint32_t sb_seal_ok = 0u;
    uint32_t req_tenant = 0u;

    if (!req_params || !out_plan) {
        return -1;
    }
    memset(out_plan, 0, sizeof(uint64_t) * 16u);
    memset(&rec_a, 0, sizeof(rec_a));
    memset(&rec_b, 0, sizeof(rec_b));

    sa_present = ((req_params[6] & 1u) != 0u) ? 1u : 0u;
    sa_parse   = ((req_params[6] & 2u) != 0u) ? 1u : 0u;
    sb_present = ((req_params[7] & 1u) != 0u) ? 1u : 0u;
    sb_parse   = ((req_params[7] & 2u) != 0u) ? 1u : 0u;

    if (sa_present && sa_parse && slot_a_params && slot_a_seal) {
        if (kont_dsc_unpack_params(slot_a_params, &rec_a)) {
            uint8_t expected[KONT_DSC_SEAL_BYTES];
            kont_dsc_compute_sha_seal(&rec_a, expected);
            sa_seal_ok = kont_dsc_ct_eq_seal(expected, slot_a_seal);
        } else {
            sa_parse = 0u;
        }
    }

    if (sb_present && sb_parse && slot_b_params && slot_b_seal) {
        if (kont_dsc_unpack_params(slot_b_params, &rec_b)) {
            uint8_t expected[KONT_DSC_SEAL_BYTES];
            kont_dsc_compute_sha_seal(&rec_b, expected);
            sb_seal_ok = kont_dsc_ct_eq_seal(expected, slot_b_seal);
        } else {
            sb_parse = 0u;
        }
    }

    req_tenant = (req_params[0] > (uint64_t)UINT32_MAX) ? 0u : (uint32_t)req_params[0];

    kont_dsc_plan_ab_recovery(
        sa_present, sa_parse, sa_seal_ok, &rec_a,
        sb_present, sb_parse, sb_seal_ok, &rec_b,
        req_tenant,
        req_params[1],
        req_params[2],
        req_params[3],
        req_params[4],
        (req_params[5] != 0u) ? 1u : 0u,
        &plan);

    out_plan[0]  = (uint64_t)plan.admitted;
    out_plan[1]  = (uint64_t)plan.http_status;
    out_plan[2]  = (uint64_t)plan.recovery_status;
    out_plan[3]  = (uint64_t)plan.chosen_origin;
    out_plan[4]  = (uint64_t)plan.slot_a_status;
    out_plan[5]  = (uint64_t)plan.slot_b_status;
    out_plan[6]  = (uint64_t)plan.fallback_used;
    out_plan[7]  = (uint64_t)plan.self_heal_primary;
    out_plan[8]  = (uint64_t)plan.effective_quarantine;
    out_plan[9]  = (uint64_t)plan.effective_audit_exact;
    out_plan[10] = (uint64_t)plan.cursor_status;
    out_plan[11] = (uint64_t)plan.is_done;
    out_plan[12] = plan.recovered_epoch_gen;
    out_plan[13] = plan.next_epoch_gen;
    out_plan[14] = plan.emit_start;
    out_plan[15] = plan.emit_end;
    return 0;
}

int32_t kont_substrate_dsc_check_rotation(
    const uint64_t old_params[12],
    const uint8_t old_seal[KONT_DSC_SEAL_BYTES],
    const uint64_t new_params[12],
    uint32_t primary_present,
    uint32_t primary_parse_ok,
    uint32_t out_res[4])
{
    kont_dsc_record_t old_rec;
    kont_dsc_record_t new_rec;
    kont_dsc_rotation_plan_t rplan;
    uint32_t old_seal_ok = 0u;
    uint32_t old_parse   = primary_parse_ok ? 1u : 0u;

    if (!new_params || !out_res) {
        return -1;
    }
    memset(out_res, 0, sizeof(uint32_t) * 4u);
    memset(&old_rec, 0, sizeof(old_rec));
    memset(&new_rec, 0, sizeof(new_rec));

    if (!kont_dsc_unpack_params(new_params, &new_rec)) {
        out_res[0] = 0u;
        out_res[1] = 0u;
        out_res[2] = (uint32_t)KONT_DSC_ROTATE_REJECT_REGRESS;
        out_res[3] = 409u;
        return 0;
    }

    if (primary_present && old_parse && old_params && old_seal) {
        if (kont_dsc_unpack_params(old_params, &old_rec)) {
            uint8_t expected[KONT_DSC_SEAL_BYTES];
            kont_dsc_compute_sha_seal(&old_rec, expected);
            old_seal_ok = kont_dsc_ct_eq_seal(expected, old_seal);
        } else {
            old_parse = 0u;
        }
    }

    kont_dsc_allow_rotate_primary_to_prev(
        primary_present ? 1u : 0u,
        old_parse,
        old_seal_ok,
        &old_rec,
        &new_rec,
        &rplan);

    out_res[0] = rplan.allow_write;
    out_res[1] = rplan.rotate_primary_to_prev;
    out_res[2] = rplan.rotation_action;
    out_res[3] = rplan.http_status;
    return 0;
}
