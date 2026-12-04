/*
 * Kontinuum CUDA Backend Lifecycle & Weight-Packing Helpers
 * (`csrc/backends/cuda/cuda_exec_lifecycle.cuh`).
 *
 * Extracted from `cuda_exec.cuh` to keep every backend translation unit well
 * below the 1,000-line structural ceiling. Included directly by `cuda_exec.cuh`
 * after `kont_cuda_ctx_t` is declared.
 */
#ifndef KONTINUUM_CUDA_EXEC_LIFECYCLE_CUH
#define KONTINUUM_CUDA_EXEC_LIFECYCLE_CUH

static uint64_t g_cuda_queue_inst = 1ULL;

static const uint8_t *cu_wt_ptr_and_meta(kont_cuda_ctx_t *cc, const kont_weight_tensor_t *wt,
                                         const float *f32_ptr, uint32_t rows, uint32_t cols,
                                         uint32_t *dt_out, uint64_t *q4_off_out) {
    if (wt && wt->data && wt->byte_len > 0u) {
        *dt_out = (uint32_t)wt->dtype;
        if (wt->dtype == KONT_DTYPE_FP8_E4M3 && wt->scale_inv &&
            wt->scale_block_r > 0u && wt->scale_block_c > 0u && wt->scale_cols > 0u) {
            for (uint32_t i = 0u; i < cc->fp8_pack_len; ++i) {
                if (cc->fp8_packs[i].src_key == wt->data) {
                    *q4_off_out = cc->fp8_packs[i].scale_off;
                    return cc->fp8_packs[i].packed_buf;
                }
            }
            uint32_t srows = (wt->rows + wt->scale_block_r - 1u) / wt->scale_block_r;
            size_t sbytes = (size_t)srows * (size_t)wt->scale_cols * sizeof(float);
            size_t afp8   = (wt->byte_len + 15u) & ~(size_t)15u;
            uint8_t *buf  = NULL;
            if (cudaMalloc((void **)&buf, afp8 + 16u + sbytes) == cudaSuccess && buf) {
                cudaMemcpy(buf, wt->data, wt->byte_len, cudaMemcpyHostToDevice);
                uint32_t meta[4] = { wt->scale_block_r, wt->scale_block_c, wt->scale_cols, 0u };
                cudaMemcpy(buf + afp8, meta, sizeof(meta), cudaMemcpyHostToDevice);
                cudaMemcpy(buf + afp8 + 16u, wt->scale_inv, sbytes, cudaMemcpyHostToDevice);
                if (cc->fp8_pack_len == cc->fp8_pack_cap) {
                    uint32_t ncap = cc->fp8_pack_cap ? (cc->fp8_pack_cap * 2u) : 32u;
                    kont_cuda_fp8_pack_t *np = (kont_cuda_fp8_pack_t *)realloc(cc->fp8_packs, (size_t)ncap * sizeof(*np));
                    if (np) { cc->fp8_packs = np; cc->fp8_pack_cap = ncap; }
                }
                if (cc->fp8_pack_len < cc->fp8_pack_cap) {
                    cc->fp8_packs[cc->fp8_pack_len].src_key    = wt->data;
                    cc->fp8_packs[cc->fp8_pack_len].packed_buf = buf;
                    cc->fp8_packs[cc->fp8_pack_len].scale_off  = (uint64_t)afp8;
                    cc->fp8_pack_len++;
                    *q4_off_out = (uint64_t)afp8;
                    return buf;
                }
                cudaFree(buf);
            }
        }
        *q4_off_out = (wt->dtype == KONT_DTYPE_Q4_0) ? (uint64_t)kont_q4_qs_bytes(rows, cols) : 0ULL;
        return (const uint8_t *)wt->data;
    }
    *dt_out = (uint32_t)KONT_DTYPE_F32;
    *q4_off_out = 0ULL;
    return (const uint8_t *)f32_ptr;
}

static const uint8_t *cu_wt_ptr_and_meta_legacy(kont_cuda_ctx_t *cc, const kont_weight_tensor_t *wt,
                                                const float *f32_ptr, const uint16_t *f16_ptr,
                                                const uint8_t *q4_ptr, uint32_t rows, uint32_t cols,
                                                uint32_t *dt_out, uint64_t *q4_off_out) {
    if (wt && wt->data && wt->byte_len > 0u) {
        return cu_wt_ptr_and_meta(cc, wt, f32_ptr, rows, cols, dt_out, q4_off_out);
    }
    if (q4_ptr) {
        *dt_out = (uint32_t)KONT_DTYPE_Q4_0;
        *q4_off_out = (uint64_t)kont_q4_qs_bytes(rows, cols);
        return q4_ptr;
    }
    if (f16_ptr) {
        *dt_out = (uint32_t)KONT_DTYPE_F16;
        *q4_off_out = 0ULL;
        return (const uint8_t *)f16_ptr;
    }
    *dt_out = (uint32_t)KONT_DTYPE_F32;
    *q4_off_out = 0ULL;
    return (const uint8_t *)f32_ptr;
}

static inline void cu_launch_linear_dag(cudaStream_t stream,
                                        const kont_dag_desc_t *dag,
                                        const float *A, const uint8_t *W, float *C,
                                        uint32_t B, uint32_t N, uint32_t K,
                                        uint32_t dt, uint64_t q4_off,
                                        int32_t deterministic_gemm) {
    /* POO Kernel Dispatch Table (KDT) + Layer-4 External Linear Provider hook (cuBLASLt / CUTLASS),
     * strictly fail-closed under Audit0ULP when provider lacks 0-ULP certification. */
    const uint32_t fb_lin = kont_dag_cuda_ptq1_alg_collapse(dag, dt, K)
        ? ((B >= 17u) ? (uint32_t)KONT_KSLOT_CU_PTQ1_TC_GEMM_32X32
                      : ((B >= 11u) ? (uint32_t)KONT_KSLOT_CU_PTQ1_TC_GEMM_16X32
                                    : (uint32_t)KONT_KSLOT_CU_PTQ1_ALG_0ULP))
        : (uint32_t)KONT_KSLOT_CU_EXT_LINEAR_PROV;
    const uint32_t kslot = cu_kdt_select_linear(dt, B, N, deterministic_gemm, fb_lin);
    const kont_linear_ops_t *ext = kont_linear_get_external();
    if (ext && ext->encode_gemm && ext->device_backend == KONT_BACKEND_CUDA &&
        ext->available && ext->available() == 1 &&
        (ext->dtype_mask & KONT_LINEAR_DTYPE_BIT(dt)) != 0u &&
        (deterministic_gemm ? ext->supports_audit_0ulp
                            : (kslot == (uint32_t)KONT_KSLOT_CU_EXT_LINEAR_PROV ||
                               kont_kernel_dispatch_active_rule_count() == 0u))) {
        kont_linear_gemm_desc_t desc = {
            (void *)stream, NULL, (void *)A, (void *)W, (void *)C,
            B, N, K, dt,
            deterministic_gemm ? KONT_LINEAR_MODE_AUDIT_0ULP : KONT_LINEAR_MODE_FAST_COMMODITY,
            (B > 1u) ? 1 : 0
        };
        if (ext->encode_gemm(&desc) == 1) return;
    }
    if (kont_dag_cuda_ptq1_alg_collapse(dag, dt, K)) {
        if (kslot == (uint32_t)KONT_KSLOT_CU_PTQ1_TC_GEMM_32X32) {
            cu_launch_gemm_ptq1_tc_32x32_0ulp(stream, A, W, C, B, N, K);
            return;
        }
        if (kslot == (uint32_t)KONT_KSLOT_CU_PTQ1_TC_GEMM_16X32) {
            cu_launch_gemm_ptq1_tc_16x32_0ulp(stream, A, W, C, B, N, K);
            return;
        }
        if (kslot == (uint32_t)KONT_KSLOT_CU_PTQ1_ALG_0ULP || kslot == (uint32_t)KONT_KSLOT_GENESIS_0ULP) {
            cu_launch_gemm_ptq1_alg_0ulp(stream, A, W, C, B, N, K);
            return;
        }
    }
    cu_launch_matvec(stream, A, W, C, B, N, K, dt, q4_off);
}

static void cuda_release_slot_locked(kont_cuda_slot_t *slot) {
    for (uint32_t j = 0u; j < slot->pinned_count; ++j) {
        if (slot->pinned_seqs[j]) {
            (void)kont_seq_release_all(slot->pinned_seqs[j]);
            slot->pinned_seqs[j] = NULL;
        }
    }
    slot->pinned_count = 0u;
    if (slot->pinned_plan) {
        kont_exec_plan_release(slot->pinned_plan);
        slot->pinned_plan = NULL;
    }
    slot->in_flight = 0;
}

static void cuda_ctx_destroy(void *ctx) {
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)ctx;
    if (!cc) return;
    pthread_mutex_lock(&cc->lock);
    for (uint32_t s = 0u; s < KONT_CUDA_SLOTS; ++s) {
        if (cc->slots[s].in_flight) {
            if (cc->slots[s].done_event) (void)cudaEventSynchronize(cc->slots[s].done_event);
            cuda_release_slot_locked(&cc->slots[s]);
        }
        if (cc->slots[s].done_event)  (void)cudaEventDestroy(cc->slots[s].done_event);
        if (cc->slots[s].start_event) (void)cudaEventDestroy(cc->slots[s].start_event);
        kont_graph_cache_clear(&cc->slots[s].graph_cache);
        if (cc->slots[s].stream)      (void)cudaStreamDestroy(cc->slots[s].stream);
        free(cc->slots[s].pinned_seqs);
        free(cc->slots[s].out_tokens);
        free(cc->slots[s].sel_idx);
        cudaFree(cc->slots[s].d_sel_idx);
        free(cc->slots[s].slot_logits);
    }
    if (cc->timeline_origin) (void)cudaEventDestroy(cc->timeline_origin);
    pthread_mutex_unlock(&cc->lock);
    pthread_mutex_destroy(&cc->lock);
    for (uint32_t i = 0u; i < cc->fp8_pack_len; ++i) cudaFree(cc->fp8_packs[i].packed_buf);
    free(cc->fp8_packs);
    free(cc->last_logits);
    cudaFree(cc->d_X); cudaFree(cc->d_XB); cudaFree(cc->d_XB2);
    cudaFree(cc->d_Q); cudaFree(cc->d_K); cudaFree(cc->d_V);
    cudaFree(cc->d_HB); cudaFree(cc->d_HB2);
    cudaFree(cc->d_gqa_split_O); cudaFree(cc->d_gqa_split_MS);
    cudaFree(cc->d_lin_rows); cudaFree(cc->d_lin_sh_blks);
    free(cc->h_lin_rows); free(cc->h_lin_sh_blks);
    cudaFree(cc->d_mla_q); cudaFree(cc->d_mla_ckv); cudaFree(cc->d_mla_kpe);
    cudaFree(cc->d_mla_lat); cudaFree(cc->d_mla_qabs);
    cudaFree(cc->d_mla_olat); cudaFree(cc->d_mla_blk_scores); cudaFree(cc->d_mla_blk_sel);
    cudaFree(cc->d_moe_top_idx); cudaFree(cc->d_moe_top_w); cudaFree(cc->d_moe_probs);
    cudaFree(cc->d_moe_sel); cudaFree(cc->d_moe_used);
    cudaFree(cc->d_moe_counts); cudaFree(cc->d_moe_offsets); cudaFree(cc->d_moe_cursors);
    cudaFree(cc->d_moe_sorted_b); cudaFree(cc->d_moe_sorted_k);
    cudaFree(cc->d_moe_hb); cudaFree(cc->d_moe_out_bk); cudaFree(cc->d_sh_hb); cudaFree(cc->d_sh_out);
    cudaFree(cc->d_ssm_qkv); cudaFree(cc->d_ssm_qkv_act); cudaFree(cc->d_ssm_z);
    cudaFree(cc->d_ssm_a); cudaFree(cc->d_ssm_b); cudaFree(cc->d_ssm_o);
    cudaFree(cc->d_ssm_conv_work); cudaFree(cc->d_ssm_S_work);
    cudaFree(cc->d_ssm_qn_work); cudaFree(cc->d_ssm_kn_work); cudaFree(cc->d_ssm_ro_work);
    cudaFree(cc->d_ssm_chain_offsets); cudaFree(cc->d_ssm_chain_rows);
    cudaFree(cc->d_ssm_slots);
    cudaFree(cc->d_ssm_spec_ring);
    free(cc->h_ssm_chain_offsets); free(cc->h_ssm_chain_rows); free(cc->h_ssm_slots);
    cuda_looped_ext_destroy(cc->looped_ext);
    cc->looped_ext = NULL;
    cudaFree(cc->d_page_table); cudaFree(cc->d_positions); cudaFree(cc->d_tokens);
    free(cc);
}

static void *cuda_ctx_create(const kont_model_t *m, kont_arena_t *arena,
                             uint32_t max_batch, uint32_t max_seq_len) {
    if (!m || !arena || max_batch == 0u || max_seq_len == 0u) return NULL;
    kont_cuda_ctx_t *cc = (kont_cuda_ctx_t *)calloc(1u, sizeof(*cc));
    if (!cc) return NULL;
    cc->model          = m;
    if (!kont_model_spec_derive(m, &cc->spec)) {
        free(cc);
        return NULL;
    }
    kont_dag_desc_init_default(&cc->active_dag, 1u);
    cc->arena          = arena;
    cc->max_batch      = max_batch;
    cc->max_seq_len    = max_seq_len;
    cc->max_blks       = (max_seq_len + cc->spec.tokens_per_block - 1u) / cc->spec.tokens_per_block;
    if (cc->max_blks == 0u) cc->max_blks = 1u;
    cc->queue_instance = __sync_fetch_and_add(&g_cuda_queue_inst, 1ULL);
    cc->wake_fd        = -1;
    pthread_mutex_init(&cc->lock, NULL);

    const uint32_t B = max_batch, H = cc->spec.hidden_dim, KV = m->kv_dim, F = cc->spec.ffn_dim;
    const uint32_t qdim = kont_model_q_dim(m);
    const uint32_t xb_dim = (qdim > H) ? qdim : H;
    const int is_mla = (cc->spec.attn_kind == KONT_ATTN_MLA_LATENT ||
                        cc->spec.attn_kind == KONT_ATTN_MLA_SPARSE_DSA);
    const int is_ssm = (cc->spec.attn_kind == KONT_ATTN_HYBRID_DELTANET_SSM);
    const uint32_t E = cc->spec.n_routed_experts, K = cc->spec.n_experts_per_tok;

    cc->last_logits = (float *)calloc((size_t)B * m->vocab_size, sizeof(float));
    int ok = (cc->last_logits != NULL);
    for (uint32_t s = 0u; ok && s < KONT_CUDA_SLOTS; ++s) {
        cc->slots[s].pinned_seqs        = (kont_seq_t **)calloc(B, sizeof(kont_seq_t *));
        cc->slots[s].out_tokens         = (int32_t *)calloc(B, sizeof(int32_t));
        cc->slots[s].sel_idx            = (uint32_t *)calloc(B, sizeof(uint32_t));
        cc->slots[s].slot_logits        = (float *)calloc((size_t)B * m->vocab_size, sizeof(float));
        cc->slots[s].wake_ctx.wake_fd_ptr = &cc->wake_fd;
        cc->slots[s].wake_ctx.slot_tag    = (uint8_t)s;
        kont_graph_cache_init(&cc->slots[s].graph_cache, kont_cuda_graph_handle_destroy);
        if (!cc->slots[s].pinned_seqs || !cc->slots[s].out_tokens || !cc->slots[s].sel_idx ||
            !cc->slots[s].slot_logits ||
            cudaMalloc((void **)&cc->slots[s].d_sel_idx, (size_t)B * sizeof(uint32_t)) != cudaSuccess ||
            cudaStreamCreate(&cc->slots[s].stream) != cudaSuccess ||
            cudaEventCreateWithFlags(&cc->slots[s].start_event, 0u) != cudaSuccess ||
            cudaEventCreateWithFlags(&cc->slots[s].done_event, 0u) != cudaSuccess) ok = 0;
    }
    if (ok && (cudaEventCreateWithFlags(&cc->timeline_origin, 0u) != cudaSuccess ||
               cudaEventRecord(cc->timeline_origin, cc->slots[0].stream) != cudaSuccess)) ok = 0;

    ok = ok && (cudaMalloc((void **)&cc->d_X,   (size_t)B * H * sizeof(float)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_XB,  (size_t)B * xb_dim * sizeof(float)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_XB2, (size_t)B * H * sizeof(float)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_Q,   (size_t)B * xb_dim * sizeof(float)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_K,   (size_t)B * (KV ? KV : H) * sizeof(float)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_V,   (size_t)B * (KV ? KV : H) * sizeof(float)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_HB,  (size_t)B * (F ? F : H) * sizeof(float)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_HB2, (size_t)B * (F ? F : H) * sizeof(float)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_page_table, (size_t)B * cc->max_blks * sizeof(int32_t)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_positions,  (size_t)B * sizeof(uint32_t)) == cudaSuccess)
            && (cudaMalloc((void **)&cc->d_tokens,     (size_t)B * sizeof(int32_t)) == cudaSuccess);

    if (ok) {
        cc->h_lin_rows    = (uint32_t *)calloc(512u, sizeof(uint32_t));
        cc->h_lin_sh_blks = (uint32_t *)calloc(64u, sizeof(uint32_t));
        ok = (cc->h_lin_rows != NULL && cc->h_lin_sh_blks != NULL) &&
             (cudaMalloc((void **)&cc->d_lin_rows,     512u * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_lin_sh_blks,  64u * sizeof(uint32_t)) == cudaSuccess);
    }
    if (ok && !is_mla) {
        ok = (cudaMalloc((void **)&cc->d_gqa_split_O,  (size_t)B * KONT_CU_GQA_SPLITS * xb_dim * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_gqa_split_MS, (size_t)B * m->n_heads * KONT_CU_GQA_SPLITS * 2u * sizeof(float)) == cudaSuccess);
    }
    if (ok && is_mla) {
        uint32_t q_hd = m->mla_qk_nope_dim + m->mla_qk_rope_dim;
        ok = (cudaMalloc((void **)&cc->d_mla_q,          (size_t)B * m->n_heads * q_hd * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_ckv,        (size_t)B * m->mla_kv_lora_rank * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_kpe,        (size_t)B * m->mla_qk_rope_dim * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_lat,        (size_t)B * m->mla_latent_dim * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_qabs,       (size_t)B * m->n_heads * m->mla_kv_lora_rank * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_olat,       (size_t)B * m->n_heads * m->mla_kv_lora_rank * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_blk_scores, (size_t)B * m->n_heads * cc->max_blks * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_mla_blk_sel,    (size_t)B * m->n_heads * cc->max_blks * sizeof(uint8_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_gqa_split_O,    (size_t)B * m->n_heads * KONT_CU_MLA_SPLITS * m->mla_kv_lora_rank * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_gqa_split_MS,   (size_t)B * m->n_heads * KONT_CU_MLA_SPLITS * 2u * sizeof(float)) == cudaSuccess);
    }
    if (ok && is_ssm) {
        const uint32_t n_h   = m->ssm_n_heads;
        const uint32_t n_k   = kont_model_ssm_n_k_heads(m);
        const uint32_t d_k   = m->ssm_head_k_dim;
        const uint32_t d_v   = m->ssm_head_v_dim;
        const uint32_t D_k   = n_k * d_k;
        const uint32_t D_v   = n_h * d_v;
        const uint32_t D_qkv = 2u * D_k + D_v;
        const uint32_t htaps = (m->ssm_conv_kernel > 1u) ? (m->ssm_conv_kernel - 1u) : 1u;
        cc->h_ssm_chain_offsets = (uint32_t *)calloc((size_t)B * 2u + 1u, sizeof(uint32_t));
        cc->h_ssm_chain_rows    = (uint32_t *)calloc((size_t)B, sizeof(uint32_t));
        cc->h_ssm_slots         = (int32_t *)calloc((size_t)B, sizeof(int32_t));
        ok = (cc->h_ssm_chain_offsets != NULL && cc->h_ssm_chain_rows != NULL && cc->h_ssm_slots != NULL) &&
             (cudaMalloc((void **)&cc->d_ssm_qkv,           (size_t)B * D_qkv * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_qkv_act,       (size_t)B * D_qkv * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_z,             (size_t)B * D_v * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_a,             (size_t)B * n_h * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_b,             (size_t)B * n_h * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_o,             (size_t)B * D_v * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_conv_work,     (size_t)B * D_qkv * htaps * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_S_work,        (size_t)B * n_h * d_k * d_v * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_qn_work,       (size_t)B * n_h * d_k * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_kn_work,       (size_t)B * n_h * d_k * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_ro_work,       (size_t)B * n_h * d_v * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_chain_offsets, ((size_t)B * 2u + 1u) * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_chain_rows,    (size_t)B * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_ssm_slots,         (size_t)B * sizeof(int32_t)) == cudaSuccess);
    }
    if (ok && E > 0u) {
        ok = (cudaMalloc((void **)&cc->d_moe_top_idx,  (size_t)B * K * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_top_w,    (size_t)B * K * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_probs,    (size_t)B * E * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_sel,      (size_t)B * E * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_used,     (size_t)B * E * sizeof(uint8_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_counts,   (size_t)E * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_offsets,  (size_t)E * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_cursors,  (size_t)E * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_sorted_b, (size_t)B * K * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_sorted_k, (size_t)B * K * sizeof(uint32_t)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_hb,       (size_t)B * K * m->moe_ffn_dim * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_moe_out_bk,   (size_t)B * K * H * sizeof(float)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_sh_hb,        (m->shared_ffn_dim > 0u ? (size_t)B * m->shared_ffn_dim * sizeof(float) : 16u)) == cudaSuccess) &&
             (cudaMalloc((void **)&cc->d_sh_out,       (m->shared_ffn_dim > 0u ? (size_t)B * H * sizeof(float) : 16u)) == cudaSuccess);
    }
    if (ok && cuda_looped_needs_ext(m)) {
        ok = cuda_looped_sync_state(cc, m);
    }
    if (!ok) { cuda_ctx_destroy(cc); return NULL; }
    return cc;
}

static int32_t cuda_zero_copy_arena(const void *ctx) { return ctx ? 1 : 0; }
static void   *cuda_plan_compile(void *ctx, kont_exec_regime_t, uint8_t) { return ctx ? (void *)1 : NULL; }
static void    cuda_plan_destroy(void *) {}

#endif /* KONTINUUM_CUDA_EXEC_LIFECYCLE_CUH */
