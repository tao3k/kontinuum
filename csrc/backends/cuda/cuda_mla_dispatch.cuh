/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * NVIDIA CUDA Modular Attention Layer Dispatch Helpers (`cuda_mla_dispatch.cuh`):
 *   Isolates MLA (Lineage-Batched COW4/COW8, Split-8 Flash-MLA, Dense/DSA
 *   Flash-MLA) and GQA (Lineage-Batched COW4/COW8, Split-8 Flash-GQA, Dense
 *   Flash-GQA) per-layer projection + scatter + attention launches so
 *   `cuda_exec.cuh` remains compact and cleanly structured.
 */

#ifndef KONT_CUDA_MLA_DISPATCH_CUH
#define KONT_CUDA_MLA_DISPATCH_CUH

static inline uint32_t cu_kdt_select_ssm_state_mode(uint32_t B, uint32_t state_elems,
                                                    const kont_dag_desc_t *dag,
                                                    int32_t deterministic_gemm) {
    if (deterministic_gemm) return KONT_CU_SSM_STATE_F32;
    const uint32_t fb =
        (kont_dag_cuda_gdn_state_q8_allowed(dag, deterministic_gemm) && ((state_elems & 31u) == 0u))
            ? (uint32_t)KONT_KSLOT_CU_SSM_GDN_Q8_FAST
            : (kont_dag_cuda_gdn_state_f16_allowed(dag, deterministic_gemm)
                   ? (uint32_t)KONT_KSLOT_CU_SSM_GDN_F16_FAST
                   : (uint32_t)KONT_KSLOT_CU_SSM_GDN_F32_0ULP);
    const uint32_t slot = kont_kernel_dispatch_active_select(
        (uint16_t)KONT_KOP_DELTANET_SSM, (uint16_t)KONT_KDTYPE_ANY,
        (uint8_t)KONT_KREGIME_FAST, B, state_elems, 0u, fb);
    if (slot == (uint32_t)KONT_KSLOT_CU_SSM_GDN_Q8_FAST && ((state_elems & 31u) == 0u) &&
        kont_dag_cuda_gdn_state_q8_allowed(dag, deterministic_gemm)) {
        return KONT_CU_SSM_STATE_Q8;
    }
    if (slot == (uint32_t)KONT_KSLOT_CU_SSM_GDN_F16_FAST &&
        kont_dag_cuda_gdn_state_f16_allowed(dag, deterministic_gemm)) {
        return KONT_CU_SSM_STATE_F16;
    }
    return KONT_CU_SSM_STATE_F32;
}

static inline void cu_exec_mla_attention_layer(
    kont_cuda_ctx_t *cc, cudaStream_t stream,
    const kont_model_t *m, const kont_layer_weights_t *lw,
    uint32_t l, uint32_t B, uint32_t H, uint32_t slot_b, uint32_t kv_dt,
    uint32_t max_pos, int use_lineage_mla, uint32_t lin_tg_rows, uint32_t lin_n_groups,
    int32_t deterministic_gemm) {
    uint32_t q_hd = m->mla_qk_nope_dim + m->mla_qk_rope_dim;
    uint32_t dt_q, dt_dkv, dt_kr, dt_uk, dt_uv;
    uint64_t off_q, off_dkv, off_kr, off_uk, off_uv;
    const uint8_t *w_q   = cu_wt_ptr_and_meta(cc, &lw->wt_mla_q,   lw->mla_w_q,   m->n_heads * q_hd, H, &dt_q, &off_q);
    const uint8_t *w_dkv = cu_wt_ptr_and_meta(cc, &lw->wt_mla_dkv, lw->mla_w_dkv, m->mla_kv_lora_rank, H, &dt_dkv, &off_dkv);
    const uint8_t *w_kr  = cu_wt_ptr_and_meta(cc, &lw->wt_mla_kr,  lw->mla_w_kr,  m->mla_qk_rope_dim, H, &dt_kr, &off_kr);
    const uint8_t *w_uk  = cu_wt_ptr_and_meta(cc, &lw->wt_mla_uk,  lw->mla_w_uk,  m->n_heads * m->mla_qk_nope_dim, m->mla_kv_lora_rank, &dt_uk, &off_uk);
    const uint8_t *w_uv  = cu_wt_ptr_and_meta(cc, &lw->wt_mla_uv,  lw->mla_w_uv,  m->n_heads * m->mla_v_head_dim,  m->mla_kv_lora_rank, &dt_uv, &off_uv);
    kont_cu_mla_params_t mp = {
        off_dkv, off_kr, off_uk, off_uv,
        B, H, m->n_heads, m->mla_kv_lora_rank, m->mla_qk_nope_dim, m->mla_qk_rope_dim,
        m->mla_v_head_dim, m->mla_latent_dim, l, m->tokens_per_block, cc->max_blks,
        cc->arena->bytes_per_block, slot_b, kv_dt, m->rope_neox, m->mla_sparse_topk_blocks,
        dt_dkv, dt_kr, dt_uk, dt_uv, m->rope_theta, m->rms_eps
    };
    const uint8_t *mla_Ws[3] = { w_q, w_dkv, w_kr };
    float         *mla_Cs[3] = { cc->d_mla_q, cc->d_mla_ckv, cc->d_mla_kpe };
    const uint32_t mla_Ns[3] = { m->n_heads * q_hd, m->mla_kv_lora_rank, m->mla_qk_rope_dim };
    const uint32_t mla_ds[3] = { dt_q, dt_dkv, dt_kr };
    const uint64_t mla_os[3] = { off_q, off_dkv, off_kr };
    cu_launch_multi_proj_9dt(stream, cc->d_XB, 3u, mla_Ws, mla_Cs, mla_Ns, mla_ds, mla_os, B, H);
    cu_launch_mla_q_rope_inplace_0ulp(stream, cc->d_mla_q, cc->d_positions, B, m->n_heads,
                                      m->mla_qk_nope_dim, m->mla_qk_rope_dim, m->rope_neox, m->rope_theta);
    cu_launch_mla_norm_rope_scatter_0ulp(stream, cc->d_mla_ckv, lw->mla_kv_norm, cc->d_mla_kpe,
                                         cc->d_positions, cc->d_page_table, cc->arena->slab_mem,
                                         cc->d_mla_lat, mp);
    /* Layer-4 Bare-Device-Pointer External Attention Provider hook (FlashInfer / cuDNN SDPA),
     * governed by POO KDT (`KONT_KSLOT_CU_EXT_ATTN_PROV`) and strictly fail-closed under Audit0ULP. */
    const uint32_t ak_bit = (m->mla_sparse_topk_blocks >= 2u) ? KONT_ATTN_KIND_BIT_DSA_MLA : KONT_ATTN_KIND_BIT_MLA;
    const uint32_t mla_kdt_slot = cu_kdt_select_attn(
        use_lineage_mla ? (uint16_t)KONT_KOP_LINEAGE_GQA : (uint16_t)KONT_KOP_FLASH_GQA,
        B, m->mla_latent_dim, deterministic_gemm,
        deterministic_gemm ? (uint32_t)KONT_KSLOT_GENESIS_0ULP : (uint32_t)KONT_KSLOT_CU_EXT_ATTN_PROV);
    const kont_attn_provider_ops_t *ext_attn = kont_attn_get_external();
    if (ext_attn && ext_attn->encode_attn && ext_attn->device_backend == KONT_BACKEND_CUDA &&
        ext_attn->available && ext_attn->available() == 1 &&
        (ext_attn->attn_kind_mask & ak_bit) != 0u &&
        (ext_attn->kv_dtype_mask & KONT_LINEAR_DTYPE_BIT(kv_dt)) != 0u &&
        (deterministic_gemm ? ext_attn->supports_audit_0ulp
                            : (mla_kdt_slot == (uint32_t)KONT_KSLOT_CU_EXT_ATTN_PROV ||
                               kont_kernel_dispatch_active_rule_count() == 0u))) {
        kont_attn_provider_desc_t adesc = {
            (void *)stream, (void *)cc->d_mla_q, (void *)cc->arena->slab_mem,
            (void *)cc->d_page_table, (void *)cc->d_positions, (void *)cc->d_XB,
            (void *)w_uk, (void *)w_uv, B, m->n_heads, m->n_heads, m->mla_latent_dim,
            l, m->tokens_per_block, cc->max_blks, cc->arena->bytes_per_block, slot_b,
            ak_bit, kv_dt,
            deterministic_gemm ? KONT_LINEAR_MODE_AUDIT_0ULP : KONT_LINEAR_MODE_FAST_COMMODITY
        };
        if (ext_attn->encode_attn(&adesc) == 1) return;
    }
    if (use_lineage_mla) {
        cu_launch_flash_mla_lineage_0ulp(stream, cc->d_mla_q, w_uk, w_uv, cc->d_positions, cc->d_page_table,
                                         cc->arena->slab_mem, cc->d_lin_rows, cc->d_lin_sh_blks,
                                         cc->d_XB, cc->d_mla_qabs, cc->d_mla_olat,
                                         lin_tg_rows, lin_n_groups, mp);
    } else if (cc->d_gqa_split_O && cc->d_gqa_split_MS &&
               !(deterministic_gemm && m->tokens_per_block == 16u &&
                 (cc->active_dag.flags & KONT_DAG_CUDA_LINEAGE_MLA) != 0u) &&
               kont_dag_cuda_splitk_mla(&cc->active_dag, max_pos, m->mla_sparse_topk_blocks)) {
        cu_launch_flash_mla_split8_0ulp(stream, cc->d_mla_q, w_uk, w_uv, cc->d_positions, cc->d_page_table,
                                        cc->arena->slab_mem, cc->d_XB, cc->d_mla_qabs, cc->d_mla_olat,
                                        cc->d_gqa_split_O, cc->d_gqa_split_MS, mp);
    } else {
        cu_launch_flash_mla_dsa_0ulp(stream, cc->d_mla_q, w_uk, w_uv, cc->d_positions, cc->d_page_table,
                                     cc->arena->slab_mem, cc->d_XB, cc->d_mla_qabs, cc->d_mla_olat,
                                     cc->d_mla_blk_scores, cc->d_mla_blk_sel, mp);
    }
}

static inline void cu_exec_gqa_attention_layer(
    kont_cuda_ctx_t *cc, cudaStream_t stream,
    const kont_model_t *m, const kont_layer_weights_t *lw,
    uint32_t l, uint32_t cache_slot, uint32_t B, uint32_t H, uint32_t KV, uint32_t slot_b, uint32_t kv_dt,
    int is_ssm, int use_lineage_gqa, int use_splitk_gqa, uint32_t lin_tg_rows, uint32_t lin_n_groups,
    int32_t deterministic_gemm, const float *x_in,
    kont_cuda_looped_ext_t *lp_ext, const kont_cuda_layer_lora_t *ll, int32_t lora_p_idx) {
    uint8_t *gqa_slab = is_ssm ? (cc->arena->slab_mem + m->layer_slab_offsets[cache_slot]) : cc->arena->slab_mem;
    uint32_t gqa_layer = is_ssm ? 0u : cache_slot;
    const uint32_t qdim = kont_model_q_dim(m);
    const int use_q_gate = (m->has_attn_q_gate != 0u && lp_ext != NULL && lp_ext->d_q_full != NULL && lp_ext->d_q_gate != NULL);
    const uint32_t q_out_dim = use_q_gate ? (2u * qdim) : qdim;
    float *q_dst = use_q_gate ? lp_ext->d_q_full : cc->d_Q;
    (void)l;
    uint32_t dt_q, dt_k, dt_v; uint64_t off_q, off_k, off_v;
    const uint8_t *wq = cu_wt_ptr_and_meta_legacy(cc, &lw->wt_q, lw->wq, lw->wq_f16, lw->wq_q4, q_out_dim, H, &dt_q, &off_q);
    const uint8_t *wk = cu_wt_ptr_and_meta_legacy(cc, &lw->wt_k, lw->wk, lw->wk_f16, lw->wk_q4, KV,        H, &dt_k, &off_k);
    const uint8_t *wv = cu_wt_ptr_and_meta_legacy(cc, &lw->wt_v, lw->wv, lw->wv_f16, lw->wv_q4, KV,        H, &dt_v, &off_v);
    const uint8_t *qkv_Ws[3] = { wq, wk, wv };
    float         *qkv_Cs[3] = { q_dst, cc->d_K, cc->d_V };
    const uint32_t qkv_Ns[3] = { q_out_dim, KV, KV };
    const uint32_t qkv_ds[3] = { dt_q, dt_k, dt_v };
    const uint64_t qkv_os[3] = { off_q, off_k, off_v };
    cu_launch_multi_proj_9dt(stream, x_in ? x_in : cc->d_XB, 3u, qkv_Ws, qkv_Cs, qkv_Ns, qkv_ds, qkv_os, B, H);
    if (ll && lp_ext) {
        cuda_looped_encode_lora_add(lp_ext, stream, &ll->q, lora_p_idx, cc->d_XB, q_dst,   B);
        cuda_looped_encode_lora_add(lp_ext, stream, &ll->k, lora_p_idx, cc->d_XB, cc->d_K, B);
        cuda_looped_encode_lora_add(lp_ext, stream, &ll->v, lora_p_idx, cc->d_XB, cc->d_V, B);
    }
    if (use_q_gate) {
        cu_launch_split_qg_0ulp(stream, lp_ext->d_q_full, cc->d_Q, lp_ext->d_q_gate, B, m->n_heads, m->head_dim);
    }
    cu_launch_gqa_rope_scatter_0ulp(stream, cc->d_Q, cc->d_K, cc->d_V, gqa_slab,
                                    cc->d_page_table, cc->d_positions,
                                    lw->bq, lw->bk, lw->bv, lw->q_norm, lw->k_norm,
                                    B, qdim, KV, m->n_heads, m->n_kv_heads, m->head_dim,
                                    gqa_layer, m->tokens_per_block, cc->arena->bytes_per_block, slot_b,
                                    cc->max_blks, kv_dt, m->has_qkv_bias, m->has_qk_norm,
                                    m->rope_neox, m->rope_theta, m->rms_eps, m->rope_dim);
    /* Layer-4 Bare-Device-Pointer External Attention Provider hook (FlashInfer / cuDNN SDPA),
     * governed by POO KDT (`KONT_KSLOT_CU_EXT_ATTN_PROV` / `LINEAGE_GQA` / `FLASH_GQA_SPLIT8`). */
    const uint32_t gqa_kdt_slot = cu_kdt_select_attn(
        use_lineage_gqa ? (uint16_t)KONT_KOP_LINEAGE_GQA : (uint16_t)KONT_KOP_FLASH_GQA,
        B, qdim, deterministic_gemm,
        use_lineage_gqa ? (uint32_t)KONT_KSLOT_CU_LINEAGE_GQA_0ULP
                        : (use_splitk_gqa ? (uint32_t)KONT_KSLOT_CU_FLASH_GQA_SPLIT8
                                          : (uint32_t)KONT_KSLOT_CU_EXT_ATTN_PROV));
    const kont_attn_provider_ops_t *ext_attn = kont_attn_get_external();
    int handled_ext = 0;
    if (ext_attn && ext_attn->encode_attn && ext_attn->device_backend == KONT_BACKEND_CUDA &&
        ext_attn->available && ext_attn->available() == 1 &&
        (ext_attn->attn_kind_mask & KONT_ATTN_KIND_BIT_GQA) != 0u &&
        (ext_attn->kv_dtype_mask & KONT_LINEAR_DTYPE_BIT(kv_dt)) != 0u &&
        (deterministic_gemm ? ext_attn->supports_audit_0ulp
                            : (gqa_kdt_slot == (uint32_t)KONT_KSLOT_CU_EXT_ATTN_PROV ||
                               kont_kernel_dispatch_active_rule_count() == 0u))) {
        kont_attn_provider_desc_t adesc = {
            (void *)stream, (void *)cc->d_Q, (void *)gqa_slab,
            (void *)cc->d_page_table, (void *)cc->d_positions, (void *)cc->d_XB,
            NULL, NULL, B, m->n_heads, m->n_kv_heads, m->head_dim,
            gqa_layer, m->tokens_per_block, cc->max_blks, cc->arena->bytes_per_block, slot_b,
            KONT_ATTN_KIND_BIT_GQA, kv_dt,
            deterministic_gemm ? KONT_LINEAR_MODE_AUDIT_0ULP : KONT_LINEAR_MODE_FAST_COMMODITY
        };
        handled_ext = (ext_attn->encode_attn(&adesc) == 1);
    }
    if (!handled_ext) {
        if (use_lineage_gqa) {
            cu_launch_flash_gqa_lineage_0ulp(stream, cc->d_Q, gqa_slab, cc->d_page_table, cc->d_positions,
                                             cc->d_lin_rows, cc->d_lin_sh_blks, cc->d_XB,
                                             B, lin_tg_rows, lin_n_groups, qdim, KV,
                                             m->n_heads, m->n_kv_heads, m->head_dim,
                                             gqa_layer, m->tokens_per_block, cc->arena->bytes_per_block,
                                             slot_b, cc->max_blks, kv_dt);
        } else if (use_splitk_gqa) {
            cu_launch_flash_gqa_split8_0ulp(stream, cc->d_Q, gqa_slab, cc->d_page_table, cc->d_positions,
                                            cc->d_gqa_split_O, cc->d_gqa_split_MS, cc->d_XB,
                                            B, qdim, KV, m->n_heads, m->n_kv_heads, m->head_dim,
                                            gqa_layer, m->tokens_per_block, cc->arena->bytes_per_block, slot_b, cc->max_blks, kv_dt);
        } else {
            cu_launch_flash_gqa_0ulp(stream, cc->d_Q, gqa_slab, cc->d_page_table, cc->d_positions,
                                     cc->d_XB, B, qdim, KV, m->n_heads, m->n_kv_heads, m->head_dim,
                                     gqa_layer, m->tokens_per_block, cc->arena->bytes_per_block, slot_b, cc->max_blks, kv_dt);
        }
    }
    if (use_q_gate) {
        cu_launch_sigmoid_gate_0ulp(stream, cc->d_XB, lp_ext->d_q_gate, B * qdim);
    }
}

#endif /* KONT_CUDA_MLA_DISPATCH_CUH */
