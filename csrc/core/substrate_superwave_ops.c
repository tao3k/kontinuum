/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stateless C11 Whole-Layer Super-Wave Unification Substrate Operations
 * (`csrc/core/substrate_superwave_ops.c`, `ADR-0109`, `policy_bits == 0`):
 *   - Exact 0-ULP Subgroup/Tree Radix Merkle Super-Wave Compaction (`B <= 1024`)
 *   - Live C11 `ATTN-3` Head-Role Physical Split (`retrieval_head_mask`) over
 *     1,024x Mixed-KV 2D SMMLA Super32 Attention
 *   - Live Hardware Available-RAM Probe (`host_statistics64` / `/proc/meminfo`)
 *     + Power-Proportional TDP E-Core Pacing QoS Actuator (`REQ-EMMU-60..61`)
 */

#include "kont_simd_emmu_superwave_unify.h"
#include "kont_silicon_concurrency.h"

#if defined(__APPLE__)
#include <mach/mach.h>
#include <mach/mach_host.h>
#include <sys/sysctl.h>
#include <pthread.h>
#include <pthread/qos.h>
#elif defined(__linux__)
#include <stdio.h>
#include <unistd.h>
#endif

extern uint64_t kont_substrate_host_total_ram_bytes(void);

uint32_t kont_substrate_emmu_superwave_unify_caps(void) {
    uint32_t caps = KONT_SUPERWAVE_CAP_MERKLE_COMPACT_0ULP |
                    KONT_SUPERWAVE_CAP_ATTN3_HEAD_ROLE_SPLIT |
                    KONT_SUPERWAVE_CAP_TDP_ECORE_PACED;
#if defined(__APPLE__)
    caps |= KONT_SUPERWAVE_CAP_METAL_2BANK_BRIDGE;
#endif
    return caps;
}

uint64_t kont_substrate_live_avail_ram_bytes(void) {
#if defined(__APPLE__)
    vm_size_t page_sz = 0u;
    if (host_page_size(mach_host_self(), &page_sz) != KERN_SUCCESS || page_sz == 0u) {
        return 0ULL;
    }
    vm_statistics64_data_t vm;
    mach_msg_type_number_t cnt = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64,
                          (host_info64_t)&vm, &cnt) != KERN_SUCCESS) {
        return 0ULL;
    }
    uint64_t avail_pages = (uint64_t)vm.free_count +
                           (uint64_t)vm.inactive_count +
                           (uint64_t)vm.purgeable_count;
    return avail_pages * (uint64_t)page_sz;
#elif defined(__linux__)
    FILE *fp = fopen("/proc/meminfo", "r");
    if (!fp) return 0ULL;
    char line[256];
    uint64_t avail_kb = 0ULL;
    while (fgets(line, sizeof(line), fp)) {
        if (sscanf(line, "MemAvailable: %llu kB", (unsigned long long *)&avail_kb) == 1) {
            break;
        }
    }
    fclose(fp);
    return avail_kb * 1024ULL;
#else
    return 0ULL;
#endif
}

uint32_t kont_substrate_live_os_pressure_level(uint32_t *out_avail_pct) {
    uint64_t total = kont_substrate_host_total_ram_bytes();
    uint64_t avail = kont_substrate_live_avail_ram_bytes();
    uint32_t pct   = 0u;
    if (total > 0ULL) {
        uint64_t p64 = (avail * 100ULL) / total;
        pct = (p64 > 100ULL) ? 100u : (uint32_t)p64;
    }
    if (out_avail_pct) *out_avail_pct = pct;
    if (pct >= 25u) return 0u; /* nominal */
    if (pct >= 15u) return 1u; /* warn */
    return 2u;                 /* critical */
}

int32_t kont_substrate_tdp_live_ram_admit(uint64_t model_bytes,
                                          uint64_t min_headroom_bytes) {
    uint32_t pct = 0u;
    uint32_t plvl = kont_substrate_live_os_pressure_level(&pct);
    uint64_t avail = kont_substrate_live_avail_ram_bytes();
    (void)pct;
    return (int32_t)kont_residency_live_avail_admit_ok(model_bytes, avail,
                                                       min_headroom_bytes, plvl);
}

uint32_t kont_substrate_tdp_select_qos_tier(uint64_t cpu_e_core_us,
                                            uint64_t gpu_ffn_us,
                                            uint32_t reserve_p_cores_for_os) {
    return kont_hetero_select_tdp_qos_tier(cpu_e_core_us, gpu_ffn_us,
                                           reserve_p_cores_for_os);
}

int32_t kont_substrate_apply_tdp_qos_self(uint32_t tdp_qos_tier) {
#if defined(__APPLE__)
    qos_class_t qc = QOS_CLASS_UTILITY;
    if (tdp_qos_tier == KONT_TDP_QOS_EFFICIENCY_BG) {
        qc = QOS_CLASS_BACKGROUND;
    } else if (tdp_qos_tier == KONT_TDP_QOS_UTILITY_PACED) {
        qc = QOS_CLASS_UTILITY;
    } else if (tdp_qos_tier == KONT_TDP_QOS_INTERACTIVE_P) {
        qc = QOS_CLASS_USER_INTERACTIVE;
    } else {
        return 0;
    }
    return (pthread_set_qos_class_self_np(qc, 0) == 0) ? 1 : 0;
#else
    (void)tdp_qos_tier;
    return 1;
#endif
}

int32_t kont_substrate_superwave_plan_valid(uint32_t batch_tokens,
                                            uint32_t n_experts,
                                            uint32_t top_k,
                                            uint32_t hidden_dim,
                                            uint32_t ffn_dim,
                                            uint32_t group_cap) {
    return (int32_t)kont_superwave_plan_ok(batch_tokens, n_experts, top_k,
                                           hidden_dim, ffn_dim, group_cap);
}

int32_t kont_substrate_async_cb_overlap_valid(uint64_t submit_epoch,
                                              uint64_t await_epoch,
                                              uint32_t n_slots) {
    return (int32_t)kont_async_cb_overlap_safe(submit_epoch, await_epoch, n_slots);
}

int32_t kont_substrate_emmu_merkle_compact_sw(
    const uint32_t *tok_ids, const uint32_t *req_domains, const uint64_t *policy_hashes64,
    uint32_t n_reqs, uint32_t seq_len,
    uint32_t *out_gather_idx, uint32_t *out_scatter_map, uint64_t *out_unique_hashes,
    uint32_t *out_unique_count, uint32_t *out_saved_tokens) {
    return kont_emmu_merkle_compact_superwave(
        tok_ids, req_domains, policy_hashes64, n_reqs, seq_len,
        out_gather_idx, out_scatter_map, out_unique_hashes,
        out_unique_count, out_saved_tokens);
}

int32_t kont_substrate_emmu_sw_gather_f32(
    const float *x_logical, const uint32_t *gather_idx,
    uint32_t b_logical, uint32_t b_unique, uint32_t hidden_dim, float *x_unique) {
    return kont_emmu_superwave_gather_f32(
        x_logical, gather_idx, b_logical, b_unique, hidden_dim, x_unique);
}

int32_t kont_substrate_emmu_sw_scatter_f32(
    const float *y_unique, const uint32_t *scatter_map,
    uint32_t b_logical, uint32_t b_unique, uint32_t hidden_dim, float *y_logical) {
    return kont_emmu_superwave_scatter_f32(
        y_unique, scatter_map, b_logical, b_unique, hidden_dim, y_logical);
}

int32_t kont_substrate_emmu_attn3_head_role_qpair_range(
    const float *q_batch, const uint16_t *k_min_fp16, const uint16_t *k_max_fp16,
    const uint32_t *block_domain, const uint32_t *block_seq_ver, const uint8_t *block_tier,
    const int8_t *k_slab_q8, const float *k_scales_q8, const int8_t *v_slab_q8, const float *v_scales_q8,
    const uint8_t *k_slab_q4, const float *k_scales_q4, const uint8_t *v_slab_q4, const float *v_scales_q4,
    const uint32_t *req_domains,
    uint32_t B, uint32_t n_q_heads, uint32_t n_kv_heads, uint32_t pair_lo, uint32_t pair_hi,
    uint32_t n_blocks, uint32_t blk_tokens, uint32_t head_dim,
    uint32_t wave_domain, uint32_t n_sink, uint32_t n_local,
    float threshold, uint64_t retrieval_head_mask,
    float *out_batch, uint32_t *out_retrieval_heads_ran,
    uint32_t *out_local_heads_ran, uint32_t *out_blocks_evaluated) {
    return kont_emmu_s32_attn3_head_role_qpair_range(
        q_batch, k_min_fp16, k_max_fp16, block_domain, block_seq_ver, block_tier,
        k_slab_q8, k_scales_q8, v_slab_q8, v_scales_q8,
        k_slab_q4, k_scales_q4, v_slab_q4, v_scales_q4,
        req_domains, B, n_q_heads, n_kv_heads, pair_lo, pair_hi,
        n_blocks, blk_tokens, head_dim, wave_domain, n_sink, n_local,
        threshold, retrieval_head_mask, out_batch,
        out_retrieval_heads_ran, out_local_heads_ran, out_blocks_evaluated);
}
