/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Stage XIX-1B (ADR-0070): Metal GPU Host Encoders for Depth-Parallel
 * Zero-Clone Parent-Indexed Hybrid-SSM + Ancestor-Masked GQA Speculative Tree
 * Execution (`csrc/backends/metal/metal_spec_tree.h`).
 *
 * Included exclusively by `csrc/backends/metal/metal_hybrid_ssm.m` so all
 * `csrc/` translation units remain strictly `< 800L`.
 */

#ifndef KONT_METAL_SPEC_TREE_H
#define KONT_METAL_SPEC_TREE_H

typedef struct {
    uint32_t n_depth_nodes;
    uint32_t base_pos;
    uint32_t depth_nodes[64];
    int32_t  parents[64];
} host_spec_tree_depth_params_t;

typedef struct {
    uint32_t B;
    uint32_t q_dim;
    uint32_t KV;
    uint32_t n_heads;
    uint32_t n_kv_heads;
    uint32_t head_dim;
    uint32_t tokens_per_block;
    uint32_t kv_stride_bytes;
    uint32_t slot_bytes;
    uint32_t max_blocks_per_seq;
    uint32_t has_bias;
    uint32_t rope_neox;
    float    rope_theta;
    uint32_t rope_dim;
    uint32_t kv_dtype;
    uint32_t base_pos;
    uint64_t ancestor_mask[64];
    uint32_t fork_star_trunk_len;
    uint32_t fork_star_n_branches;
    uint32_t fork_star_n_trees;
    uint32_t fork_star_trunk_off[9];
    uint32_t fork_star_branch_tree[64];
    uint32_t fork_star_branch_off[65];
} host_spec_tree_gqa_params_t;

static inline uint32_t kont_metal_fork_star_br_base(uint32_t n_trees) {
    uint32_t m = (n_trees > 0u) ? n_trees : 1u;
    return (m + 4u) & ~3u; /* 16-byte aligned uint32 index past trunk_off[0..m] */
}

static inline void kont_metal_fill_fork_star_chains(const kont_batch_ctx_t *bc, uint32_t B,
                                                    uint32_t *chain_offsets, uint32_t *chain_rows) {
    for (uint32_t i = 0u; i < B; ++i) chain_rows[i] = i;
    const uint32_t n_trees = (bc->fork_star_n_trees > 0u && bc->fork_star_n_trees <= 8u) ? bc->fork_star_n_trees : 1u;
    const uint32_t br_base = kont_metal_fork_star_br_base(n_trees);
    for (uint32_t i = 0u; i < br_base; ++i) chain_offsets[i] = 0u;
    if (bc->fork_star_n_trees > 1u && bc->fork_star_n_trees <= 8u) {
        for (uint32_t m = 0u; m <= n_trees; ++m) chain_offsets[m] = bc->fork_star_trunk_off[m];
    } else {
        chain_offsets[0] = 0u;
        chain_offsets[1] = bc->fork_star_trunk_len;
    }
    for (uint32_t k = 0u; k <= bc->fork_star_n_branches && k < 65u; ++k) {
        chain_offsets[br_base + k] = bc->fork_star_branch_off[k];
    }
}

static inline uint32_t metal_ssm_slot_for_cache_slot(const kont_model_t *m, uint32_t cache_slot) {
    const uint8_t *kinds = m->slot_kinds ? m->slot_kinds : m->layer_kinds;
    uint32_t cnt = 0u;
    for (uint32_t s = 0u; s < cache_slot; ++s) {
        if (kinds[s] == (uint8_t)KONT_LAYER_DELTANET_SSM) cnt++;
    }
    return cnt;
}

static inline uint32_t metal_gqa_slot_for_cache_slot(const kont_model_t *m, uint32_t cache_slot) {
    const uint32_t total = (m->logical_cache_slots > 0u) ? m->logical_cache_slots : m->n_layers;
    const uint8_t *kinds = m->slot_kinds ? m->slot_kinds : m->layer_kinds;
    uint32_t cnt = 0u;
    for (uint32_t s = 0u; s < cache_slot && s < total; ++s) {
        if (kinds[s] != (uint8_t)KONT_LAYER_DELTANET_SSM) cnt++;
    }
    return cnt;
}

static inline id<MTLBuffer> kont_metal_ensure_spec_tree_kv_buf(id<MTLDevice> dev,
                                                               kont_metal_hybrid_ssm_ext_t *ext,
                                                               const kont_batch_ctx_t *bc) {
    if (!dev || !ext || !bc || !bc->spec_tree_kv_buf || bc->spec_tree_kv_cap_bytes == 0u) return nil;
    if (ext->cached_spec_tree_kv_ptr != bc->spec_tree_kv_buf ||
        ext->cached_spec_tree_kv_bytes != bc->spec_tree_kv_cap_bytes ||
        !ext->buf_spec_tree_kv) {
        ext->buf_spec_tree_kv = [dev newBufferWithBytesNoCopy:bc->spec_tree_kv_buf
                                                       length:bc->spec_tree_kv_cap_bytes
                                                      options:MTLResourceStorageModeShared
                                                  deallocator:nil];
        if (!ext->buf_spec_tree_kv) return nil;
        ext->cached_spec_tree_kv_ptr   = bc->spec_tree_kv_buf;
        ext->cached_spec_tree_kv_bytes = bc->spec_tree_kv_cap_bytes;
    }
    return ext->buf_spec_tree_kv;
}

static inline void kont_metal_encode_ssm_tree_layer(const metal_hybrid_layer_env_t *e,
                                                    const kont_metal_ssm_layer_t *sl,
                                                    const host_ssm_layer_params_t *spl,
                                                    id<MTLBuffer> ssm_state_buf,
                                                    NSUInteger ssm_layer_off,
                                                    NSUInteger ring_layer_off,
                                                    uint32_t D_qkv, uint32_t n_h) {
    kont_metal_hybrid_ssm_ext_t *ext = e->ext;
    const kont_batch_ctx_t *bc = e->bc;
    id<MTLComputeCommandEncoder> enc = e->enc;
    const uint32_t B = e->B;

    /* Phase 11: Unbounded Register-Resident ForkStar GDN (2-step trunk->branches in L2, 0 per-depth ring dumps!). */
    if (bc->fork_star_active) {
        const kont_model_t *m = e->mc->model;
        const uint32_t d_k = m->ssm_head_k_dim, d_v = m->ssm_head_v_dim;
        const int use_d128_reg = (d_k == 128u && d_v == 128u &&
                                  ext->pso_ssm_deltanet_chain_d128 != nil &&
                                  ext->pso_ssm_deltanet_chain_d128.maxTotalThreadsPerThreadgroup >= 256u);
        uint32_t dn_tg = use_d128_reg ? 256u : ((d_v <= 32u) ? 32u : ((d_v <= 64u) ? 64u : ((d_v <= 128u) ? 128u : 256u)));
        id<MTLComputePipelineState> pso_dn = use_d128_reg ? ext->pso_ssm_deltanet_chain_d128 : ext->pso_ssm_deltanet_chain;
        id<MTLBuffer> a_sc_buf = sl->a_scale ? sl->a_scale : e->mc->dummy_bias;
        NSUInteger a_sc_off = sl->a_scale ? (NSUInteger)sl->off_a_scale : 0u;

        const uint32_t n_trees = (bc->fork_star_n_trees > 0u && bc->fork_star_n_trees <= 8u) ? bc->fork_star_n_trees : 1u;
        const uint32_t layer_stride_f32 = (uint32_t)(e->ssm_layer_b / sizeof(float));
        if (bc->fork_star_trunk_len > 0u) {
            host_ssm_layer_params_t spt = *spl;
            spt.n_chains            = n_trees;
            spt.ring_capture        = 0u;
            spt.ring_row_stride_f32 = layer_stride_f32;
            spt.decoupled_ssm       = 3u; /* Read initial from ssm_state_buf, write trunk m tail to spec_ring[m] */
            [enc setComputePipelineState:ext->pso_ssm_conv1d_chain];
            [enc setBuffer:ext->buf_ssm_qkv                   offset:0                    atIndex:0];
            [enc setBuffer:sl->conv_w                         offset:(NSUInteger)sl->off_conv_w atIndex:1];
            [enc setBuffer:ext->buf_ssm_qkv_act               offset:0                    atIndex:2];
            [enc setBuffer:ssm_state_buf                      offset:ssm_layer_off        atIndex:3];
            [enc setBuffer:e->slot->buf_page_table            offset:0                    atIndex:4];
            [enc setBuffer:e->slot->buf_positions             offset:0                    atIndex:5];
            [enc setBuffer:ext->buf_chain_offsets[e->slot_id] offset:0                    atIndex:6];
            [enc setBuffer:ext->buf_chain_rows[e->slot_id]    offset:0                    atIndex:7];
            [enc setBuffer:ext->buf_ssm_conv_spill            offset:0                    atIndex:8];
            [enc setBytes:&spt length:sizeof(spt) atIndex:9];
            [enc setBuffer:e->spec_ring_buf                   offset:0                    atIndex:10];
            [enc setBuffer:e->slot->buf_ssm_slots             offset:0                    atIndex:11];
            [enc dispatchThreadgroups:MTLSizeMake((D_qkv + 63u) / 64u, n_trees, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

            [enc setComputePipelineState:pso_dn];
            [enc setBuffer:ext->buf_ssm_qkv_act               offset:0                    atIndex:0];
            [enc setBuffer:ext->buf_ssm_z                     offset:0                    atIndex:1];
            [enc setBuffer:ext->buf_ssm_a                     offset:0                    atIndex:2];
            [enc setBuffer:ext->buf_ssm_b                     offset:0                    atIndex:3];
            [enc setBuffer:sl->a_bias                         offset:(NSUInteger)sl->off_a_bias atIndex:4];
            [enc setBuffer:sl->norm_w                         offset:(NSUInteger)sl->off_norm_w atIndex:5];
            [enc setBuffer:ext->buf_ssm_o                     offset:0                    atIndex:6];
            [enc setBuffer:ssm_state_buf                      offset:ssm_layer_off        atIndex:7];
            [enc setBuffer:e->slot->buf_page_table            offset:0                    atIndex:8];
            [enc setBuffer:e->slot->buf_positions             offset:0                    atIndex:9];
            [enc setBuffer:ext->buf_chain_offsets[e->slot_id] offset:0                    atIndex:10];
            [enc setBuffer:ext->buf_chain_rows[e->slot_id]    offset:0                    atIndex:11];
            [enc setBuffer:ext->buf_ssm_S_spill               offset:0                    atIndex:12];
            [enc setBuffer:ext->buf_ssm_raw_o_spill           offset:0                    atIndex:13];
            [enc setBytes:&spt length:sizeof(spt) atIndex:14];
            [enc setBuffer:e->spec_ring_buf                   offset:0                    atIndex:15];
            [enc setBuffer:a_sc_buf                           offset:a_sc_off             atIndex:16];
            [enc setBuffer:e->slot->buf_ssm_slots             offset:0                    atIndex:17];
            [enc dispatchThreadgroups:MTLSizeMake(n_h, n_trees, 1) threadsPerThreadgroup:MTLSizeMake(dn_tg, 1, 1)];
        }
        {
            host_ssm_layer_params_t spb = *spl;
            spb.n_chains            = bc->fork_star_n_branches;
            spb.ring_capture        = 0u;
            spb.ring_row_stride_f32 = layer_stride_f32;
            spb.decoupled_ssm       = (bc->fork_star_trunk_len > 0u) ? 4u : 2u; /* Read trunk m tail from spec_ring[m] (or ssm_state_buf), 0 writeback */
            const NSUInteger br_off = (NSUInteger)(kont_metal_fork_star_br_base(n_trees) * sizeof(uint32_t));
            int32_t br_src[64];
            if (spb.decoupled_ssm == 4u) {
                for (uint32_t k = 0u; k < spb.n_chains && k < 64u; ++k) {
                    uint32_t m = (bc->fork_star_n_trees > 1u) ? bc->fork_star_branch_tree[k] : 0u;
                    uint32_t t_len = (bc->fork_star_n_trees > 1u)
                                     ? (bc->fork_star_trunk_off[m + 1u] - bc->fork_star_trunk_off[m])
                                     : bc->fork_star_trunk_len;
                    if (t_len > 0u) {
                        br_src[k] = (int32_t)m;
                    } else {
                        uint32_t row0 = bc->fork_star_branch_off[k];
                        int32_t sid = (row0 < B && bc->seqs[row0]) ? bc->seqs[row0]->ssm_slot_id : 0;
                        br_src[k] = -1 - sid;
                    }
                }
            }
            [enc setComputePipelineState:ext->pso_ssm_conv1d_chain];
            [enc setBuffer:ext->buf_ssm_qkv                   offset:0                    atIndex:0];
            [enc setBuffer:sl->conv_w                         offset:(NSUInteger)sl->off_conv_w atIndex:1];
            [enc setBuffer:ext->buf_ssm_qkv_act               offset:0                    atIndex:2];
            [enc setBuffer:ssm_state_buf                      offset:ssm_layer_off        atIndex:3];
            [enc setBuffer:e->slot->buf_page_table            offset:0                    atIndex:4];
            [enc setBuffer:e->slot->buf_positions             offset:0                    atIndex:5];
            [enc setBuffer:ext->buf_chain_offsets[e->slot_id] offset:br_off               atIndex:6];
            [enc setBuffer:ext->buf_chain_rows[e->slot_id]    offset:0                    atIndex:7];
            [enc setBuffer:ext->buf_ssm_conv_spill            offset:0                    atIndex:8];
            [enc setBytes:&spb length:sizeof(spb) atIndex:9];
            [enc setBuffer:e->spec_ring_buf                   offset:0                    atIndex:10];
            if (spb.decoupled_ssm == 4u)
                [enc setBytes:br_src length:(NSUInteger)spb.n_chains * sizeof(int32_t) atIndex:11];
            else
                [enc setBuffer:e->slot->buf_ssm_slots         offset:0                    atIndex:11];
            [enc dispatchThreadgroups:MTLSizeMake((D_qkv + 63u) / 64u, spb.n_chains, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

            [enc setComputePipelineState:pso_dn];
            [enc setBuffer:ext->buf_ssm_qkv_act               offset:0                    atIndex:0];
            [enc setBuffer:ext->buf_ssm_z                     offset:0                    atIndex:1];
            [enc setBuffer:ext->buf_ssm_a                     offset:0                    atIndex:2];
            [enc setBuffer:ext->buf_ssm_b                     offset:0                    atIndex:3];
            [enc setBuffer:sl->a_bias                         offset:(NSUInteger)sl->off_a_bias atIndex:4];
            [enc setBuffer:sl->norm_w                         offset:(NSUInteger)sl->off_norm_w atIndex:5];
            [enc setBuffer:ext->buf_ssm_o                     offset:0                    atIndex:6];
            [enc setBuffer:ssm_state_buf                      offset:ssm_layer_off        atIndex:7];
            [enc setBuffer:e->slot->buf_page_table            offset:0                    atIndex:8];
            [enc setBuffer:e->slot->buf_positions             offset:0                    atIndex:9];
            [enc setBuffer:ext->buf_chain_offsets[e->slot_id] offset:br_off               atIndex:10];
            [enc setBuffer:ext->buf_chain_rows[e->slot_id]    offset:0                    atIndex:11];
            [enc setBuffer:ext->buf_ssm_S_spill               offset:0                    atIndex:12];
            [enc setBuffer:ext->buf_ssm_raw_o_spill           offset:0                    atIndex:13];
            [enc setBytes:&spb length:sizeof(spb) atIndex:14];
            [enc setBuffer:e->spec_ring_buf                   offset:0                    atIndex:15];
            [enc setBuffer:a_sc_buf                           offset:a_sc_off             atIndex:16];
            if (spb.decoupled_ssm == 4u)
                [enc setBytes:br_src length:(NSUInteger)spb.n_chains * sizeof(int32_t) atIndex:17];
            else
                [enc setBuffer:e->slot->buf_ssm_slots         offset:0                    atIndex:17];
            [enc dispatchThreadgroups:MTLSizeMake(n_h, spb.n_chains, 1) threadsPerThreadgroup:MTLSizeMake(dn_tg, 1, 1)];
        }
        return;
    }

    host_spec_tree_depth_params_t tp;
    memset(&tp, 0, sizeof(tp));
    tp.base_pos = bc->spec_tree_base_pos;
    for (uint32_t i = 0u; i < B && i < 64u; ++i) tp.parents[i] = bc->spec_tree_parent[i];

    for (uint32_t d = 0u; d <= bc->spec_tree_max_depth; ++d) {
        uint32_t nd = 0u;
        for (uint32_t b = 0u; b < B && b < 64u; ++b) {
            if (bc->spec_tree_depth[b] == d) tp.depth_nodes[nd++] = b;
        }
        if (nd == 0u) continue;
        tp.n_depth_nodes = nd;

        [enc setComputePipelineState:ext->pso_ssm_conv1d_tree];
        [enc setBuffer:ext->buf_ssm_qkv        offset:0                    atIndex:0];
        [enc setBuffer:sl->conv_w              offset:(NSUInteger)sl->off_conv_w atIndex:1];
        [enc setBuffer:ext->buf_ssm_qkv_act    offset:0                    atIndex:2];
        [enc setBuffer:ssm_state_buf           offset:ssm_layer_off        atIndex:3];
        [enc setBuffer:e->slot->buf_page_table offset:0                    atIndex:4];
        [enc setBuffer:e->spec_ring_buf        offset:ring_layer_off       atIndex:5];
        [enc setBuffer:e->slot->buf_ssm_slots  offset:0                    atIndex:6];
        [enc setBytes:spl length:sizeof(*spl) atIndex:7];
        [enc setBytes:&tp length:sizeof(tp)   atIndex:8];
        [enc dispatchThreadgroups:MTLSizeMake((D_qkv + 63u) / 64u, nd, 1)
            threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

        [enc setComputePipelineState:ext->pso_ssm_deltanet_tree];
        [enc setBuffer:ext->buf_ssm_qkv_act    offset:0                    atIndex:0];
        [enc setBuffer:ext->buf_ssm_z          offset:0                    atIndex:1];
        [enc setBuffer:ext->buf_ssm_a          offset:0                    atIndex:2];
        [enc setBuffer:ext->buf_ssm_b          offset:0                    atIndex:3];
        [enc setBuffer:sl->a_bias              offset:(NSUInteger)sl->off_a_bias atIndex:4];
        [enc setBuffer:sl->norm_w              offset:(NSUInteger)sl->off_norm_w atIndex:5];
        [enc setBuffer:ext->buf_ssm_o          offset:0                    atIndex:6];
        [enc setBuffer:ssm_state_buf           offset:ssm_layer_off        atIndex:7];
        [enc setBuffer:e->slot->buf_page_table offset:0                    atIndex:8];
        [enc setBuffer:e->spec_ring_buf        offset:ring_layer_off       atIndex:9];
        [enc setBuffer:(sl->a_scale ? sl->a_scale : e->mc->dummy_bias)
                offset:(sl->a_scale ? (NSUInteger)sl->off_a_scale : 0u)    atIndex:10];
        [enc setBuffer:e->slot->buf_ssm_slots  offset:0                    atIndex:11];
        [enc setBytes:spl length:sizeof(*spl) atIndex:12];
        [enc setBytes:&tp length:sizeof(tp)   atIndex:13];
        [enc dispatchThreadgroups:MTLSizeMake(n_h, nd, 1)
            threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
    }
}

static inline void kont_metal_encode_gqa_tree_layer(const metal_hybrid_layer_env_t *e,
                                                    const kont_metal_layer_t *bl,
                                                    uint32_t cache_slot,
                                                    NSUInteger layer_off,
                                                    uint32_t q_dim) {
    kont_metal_ctx_t *mc = e->mc;
    kont_metal_hybrid_ssm_ext_t *ext = e->ext;
    const kont_model_t *m = mc->model;
    const kont_batch_ctx_t *bc = e->bc;
    id<MTLComputeCommandEncoder> enc = e->enc;
    const uint32_t B = e->B;
    const uint32_t kv_dt = kont_model_kv_dtype(m);
    const uint32_t slot_b = kont_kv_slot_bytes(m->kv_dim, kv_dt);
    const uint32_t gqa_idx = metal_gqa_slot_for_cache_slot(m, cache_slot);
    const NSUInteger tree_kv_off = (NSUInteger)((size_t)gqa_idx * (size_t)B * (size_t)slot_b);

    host_spec_tree_gqa_params_t gp;
    memset(&gp, 0, sizeof(gp));
    gp.B                  = B;
    gp.q_dim              = q_dim;
    gp.KV                 = m->kv_dim;
    gp.n_heads            = m->n_heads;
    gp.n_kv_heads         = m->n_kv_heads;
    gp.head_dim           = m->head_dim;
    gp.tokens_per_block   = m->tokens_per_block;
    gp.kv_stride_bytes    = mc->arena->bytes_per_block;
    gp.slot_bytes         = slot_b;
    gp.max_blocks_per_seq = mc->max_blocks_per_seq;
    gp.has_bias           = m->has_qkv_bias;
    gp.rope_neox          = m->rope_neox;
    gp.rope_theta         = m->rope_theta;
    gp.rope_dim           = m->rope_dim;
    /* Normalize KONT_DTYPE_{F32=0,F16=1,Q8_0=6} -> shader KV_MODE {0=F32,1=F16,2=Q8_0} (BUG H-4). */
    gp.kv_dtype           = (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) ? 2u
                          : ((kv_dt == (uint32_t)KONT_DTYPE_F16) ? 1u : 0u);
    gp.base_pos           = bc->spec_tree_base_pos;
    if (bc->fork_star_active) {
        gp.fork_star_trunk_len  = bc->fork_star_trunk_len;
        gp.fork_star_n_branches = bc->fork_star_n_branches;
        gp.fork_star_n_trees    = (bc->fork_star_n_trees > 0u && bc->fork_star_n_trees <= 8u) ? bc->fork_star_n_trees : 1u;
        if (bc->fork_star_n_trees > 1u && bc->fork_star_n_trees <= 8u) {
            for (uint32_t m = 0u; m <= gp.fork_star_n_trees; ++m) gp.fork_star_trunk_off[m] = bc->fork_star_trunk_off[m];
            for (uint32_t k = 0u; k < bc->fork_star_n_branches && k < 64u; ++k) gp.fork_star_branch_tree[k] = bc->fork_star_branch_tree[k];
        } else {
            gp.fork_star_trunk_off[0] = 0u;
            gp.fork_star_trunk_off[1] = bc->fork_star_trunk_len;
        }
        for (uint32_t k = 0u; k <= bc->fork_star_n_branches && k < 65u; ++k) {
            gp.fork_star_branch_off[k] = bc->fork_star_branch_off[k];
        }
    } else {
        for (uint32_t i = 0u; i < B && i < 64u; ++i) gp.ancestor_mask[i] = bc->spec_tree_ancestor_mask[i];
    }

    [enc setComputePipelineState:ext->pso_gqa_rope_tree_kv];
    [enc setBuffer:mc->buf_Q               offset:0            atIndex:0];
    [enc setBuffer:mc->buf_K               offset:0            atIndex:1];
    [enc setBuffer:mc->buf_V               offset:0            atIndex:2];
    [enc setBuffer:e->spec_tree_kv_buf     offset:tree_kv_off  atIndex:3];
    [enc setBuffer:e->slot->buf_positions  offset:0            atIndex:4];
    [enc setBuffer:(bl->bq ? bl->bq : mc->dummy_bias) offset:(bl->bq ? (NSUInteger)bl->bq_off : 0u) atIndex:5];
    [enc setBuffer:(bl->bk ? bl->bk : mc->dummy_bias) offset:(bl->bk ? (NSUInteger)bl->bk_off : 0u) atIndex:6];
    [enc setBuffer:(bl->bv ? bl->bv : mc->dummy_bias) offset:(bl->bv ? (NSUInteger)bl->bv_off : 0u) atIndex:7];
    [enc setBytes:&gp length:sizeof(gp) atIndex:8];
    [enc dispatchThreadgroups:MTLSizeMake(B, 1, 1) threadsPerThreadgroup:MTLSizeMake(64, 1, 1)];

    uint32_t n_q_per_kv = (m->n_kv_heads > 0u) ? (m->n_heads / m->n_kv_heads) : 1u;
    uint32_t q_tiles = (n_q_per_kv * B + 7u) / 8u;
    [enc setComputePipelineState:ext->pso_gqa_tree_attend];
    [enc setBuffer:mc->buf_Q               offset:0            atIndex:0];
    [enc setBuffer:mc->slab_buf            offset:layer_off    atIndex:1];
    [enc setBuffer:e->spec_tree_kv_buf     offset:tree_kv_off  atIndex:2];
    [enc setBuffer:e->slot->buf_page_table offset:0            atIndex:3];
    [enc setBuffer:mc->buf_XB              offset:0            atIndex:4];
    [enc setBytes:&gp length:sizeof(gp) atIndex:5];
    [enc dispatchThreadgroups:MTLSizeMake(m->n_kv_heads, q_tiles, 1) threadsPerThreadgroup:MTLSizeMake(256, 1, 1)];
}

#endif /* KONT_METAL_SPEC_TREE_H */
