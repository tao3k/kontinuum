/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Portable POSIX C11 CPU GQA Plan-VM Execution Driver
 * (`csrc/backends/cpu/cpu_gqa_vm.h`).
 *
 * Extracted from `csrc/backends/cpu/cpu_kernels.c` to keep every CPU backend
 * translation unit modular and well below the 1,000-line structural ceiling.
 */

#ifndef KONT_CPU_GQA_VM_H
#define KONT_CPU_GQA_VM_H

static void cpu_dequant_embed_wt(const kont_weight_tensor_t *wt, int32_t tid, float *xrow, uint32_t H) {
    kont_cpu_dequant_wt_row(wt, (uint32_t)tid, xrow, H);
}

typedef struct {
    const kont_model_t *m;
    kont_batch_ctx_t   *bc;
    uint32_t            layer;
} cpu_gqa_task_arg_t;

static void gqa_cow_attention_group4(const kont_model_t *m, const kont_seq_t *seq, uint32_t layer,
                                     uint32_t pos, uint32_t kvh, uint32_t h_base,
                                     const float *q_row, float *att4, size_t sub_stride,
                                     float *out_row) {
    const uint32_t hd          = kont_model_layer_head_dim(m, layer);
    const uint32_t kv_dim_l    = kont_model_layer_kv_dim(m, layer);
    const uint32_t swa_w       = kont_model_layer_swa_window(m, layer);
    const uint32_t t_start     = (swa_w > 0u && pos >= swa_w) ? (pos + 1u - swa_w) : 0u;
    const uint32_t tpb         = m->tokens_per_block;
    const uint32_t blk_start   = t_start / tpb;
    const uint32_t blk_end     = pos / tpb;
    const float    inv_sqrt_hd = 1.0f / sqrtf((float)hd);
    const uint32_t kv_dt       = kont_model_kv_dtype(m);
    const uint32_t kv_groups   = kv_dim_l >> 5u;
    const uint32_t hd_groups   = hd >> 5u;
    const size_t   slot_q8_b   = (kv_dt == (uint32_t)KONT_DTYPE_Q8_0)
                               ? (size_t)kont_kv_slot_bytes(kv_dim_l, (uint32_t)KONT_DTYPE_Q8_0) : 0u;
    const float *q0 = q_row + (size_t)(h_base + 0u) * hd;
    const float *q1 = q_row + (size_t)(h_base + 1u) * hd;
    const float *q2 = q_row + (size_t)(h_base + 2u) * hd;
    const float *q3 = q_row + (size_t)(h_base + 3u) * hd;
    float *a0 = att4 + 0u * sub_stride;
    float *a1 = att4 + 1u * sub_stride;
    float *a2 = att4 + 2u * sub_stride;
    float *a3 = att4 + 3u * sub_stride;

    for (uint32_t blk = blk_start; blk <= blk_end; ++blk) {
        const int32_t  t_bid = seq->block_ids[blk];
        const uint32_t s_lo  = (blk == blk_start) ? (t_start % tpb) : 0u;
        const uint32_t s_hi  = kont_gqa_block_slot_hi(blk, blk_end, pos, tpb);
        if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
            const uint8_t *blk_sp = slab_kv_slot_ptr_q8(m, seq->arena, t_bid, layer, 0u);
            for (uint32_t s = s_lo; s <= s_hi; ++s) {
                const uint8_t *sp = blk_sp + (size_t)s * slot_q8_b;
                const int8_t *kt = (const int8_t *)sp + (size_t)kvh * hd;
                const uint16_t *ks = (const uint16_t *)(sp + 2u * (size_t)kv_dim_l) + (size_t)kvh * hd_groups;
                float sc4[4];
                kont_gqa_dot4_q8_0_head_simd(q0, q1, q2, q3, kt, ks, hd, sc4);
                const uint32_t idx = (blk * tpb + s) - t_start;
                a0[idx] = sc4[0] * inv_sqrt_hd; a1[idx] = sc4[1] * inv_sqrt_hd;
                a2[idx] = sc4[2] * inv_sqrt_hd; a3[idx] = sc4[3] * inv_sqrt_hd;
            }
        } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
            const uint16_t *blk_k = slab_kv_ptr_f16(m, seq->arena, t_bid, layer, 0u, 0u);
            for (uint32_t s = s_lo; s <= s_hi; ++s) {
                const uint16_t *kt = blk_k + (size_t)s * (2u * (size_t)kv_dim_l) + (size_t)kvh * hd;
                float sc4[4];
                kont_gqa_dot4_f16_head_simd(q0, q1, q2, q3, kt, hd, sc4);
                const uint32_t idx = (blk * tpb + s) - t_start;
                a0[idx] = sc4[0] * inv_sqrt_hd; a1[idx] = sc4[1] * inv_sqrt_hd;
                a2[idx] = sc4[2] * inv_sqrt_hd; a3[idx] = sc4[3] * inv_sqrt_hd;
            }
        } else {
            const float *blk_k = slab_kv_ptr_f32(m, seq->arena, t_bid, layer, 0u, 0u);
            for (uint32_t s = s_lo; s <= s_hi; ++s) {
                const float *kt = blk_k + (size_t)s * (2u * (size_t)kv_dim_l) + (size_t)kvh * hd;
                float sc4[4];
                kont_gqa_dot4_f32_head_simd(q0, q1, q2, q3, kt, hd, sc4);
                const uint32_t idx = (blk * tpb + s) - t_start;
                a0[idx] = sc4[0] * inv_sqrt_hd; a1[idx] = sc4[1] * inv_sqrt_hd;
                a2[idx] = sc4[2] * inv_sqrt_hd; a3[idx] = sc4[3] * inv_sqrt_hd;
            }
        }
    }

    const uint32_t att_len = pos - t_start + 1u;
    for (uint32_t j = 0u; j < 4u; ++j) {
        float *aj = att4 + (size_t)j * sub_stride;
        if (m->attn_logit_softcap > 0.0f) {
            kont_cpu_softcap_inplace_f32(aj, (size_t)att_len, m->attn_logit_softcap);
        }
        kont_softmax_inplace_f32(aj, att_len);
    }

    float *o0 = out_row + (size_t)(h_base + 0u) * hd;
    float *o1 = out_row + (size_t)(h_base + 1u) * hd;
    float *o2 = out_row + (size_t)(h_base + 2u) * hd;
    float *o3 = out_row + (size_t)(h_base + 3u) * hd;
    memset(o0, 0, 4u * (size_t)hd * sizeof(float));

    for (uint32_t blk = blk_start; blk <= blk_end; ++blk) {
        const int32_t  t_bid = seq->block_ids[blk];
        const uint32_t s_lo  = (blk == blk_start) ? (t_start % tpb) : 0u;
        const uint32_t s_hi  = kont_gqa_block_slot_hi(blk, blk_end, pos, tpb);
        if (kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
            const uint8_t *blk_sp = slab_kv_slot_ptr_q8(m, seq->arena, t_bid, layer, 0u);
            for (uint32_t s = s_lo; s <= s_hi; ++s) {
                const uint32_t idx = (blk * tpb + s) - t_start;
                const float p4[4] = { a0[idx], a1[idx], a2[idx], a3[idx] };
                const uint8_t *sp = blk_sp + (size_t)s * slot_q8_b;
                const int8_t *vt = (const int8_t *)(sp + (size_t)kv_dim_l) + (size_t)kvh * hd;
                const uint16_t *vs = (const uint16_t *)(sp + 2u * (size_t)kv_dim_l + 2u * (size_t)kv_groups)
                                   + (size_t)kvh * hd_groups;
                kont_gqa_axpy4_q8_0_head_simd(o0, o1, o2, o3, vt, vs, p4, hd);
            }
        } else if (kv_dt == (uint32_t)KONT_DTYPE_F16) {
            const uint16_t *blk_v = slab_kv_ptr_f16(m, seq->arena, t_bid, layer, 0u, 1u);
            for (uint32_t s = s_lo; s <= s_hi; ++s) {
                const uint32_t idx = (blk * tpb + s) - t_start;
                const float p4[4] = { a0[idx], a1[idx], a2[idx], a3[idx] };
                const uint16_t *vt = blk_v + (size_t)s * (2u * (size_t)kv_dim_l) + (size_t)kvh * hd;
                kont_gqa_axpy4_f16_head_simd(o0, o1, o2, o3, vt, p4, hd);
            }
        } else {
            const float *blk_v = slab_kv_ptr_f32(m, seq->arena, t_bid, layer, 0u, 1u);
            for (uint32_t s = s_lo; s <= s_hi; ++s) {
                const uint32_t idx = (blk * tpb + s) - t_start;
                const float p4[4] = { a0[idx], a1[idx], a2[idx], a3[idx] };
                const float *vt = blk_v + (size_t)s * (2u * (size_t)kv_dim_l) + (size_t)kvh * hd;
                kont_gqa_axpy4_f32_head_simd(o0, o1, o2, o3, vt, p4, hd);
            }
        }
    }
}

static void cpu_gqa_attend_parallel_worker(void *varg, uint32_t worker_id,
                                           uint32_t task_lo, uint32_t task_hi) {
    const cpu_gqa_task_arg_t *a = (const cpu_gqa_task_arg_t *)varg;
    const kont_model_t *m = a->m;
    kont_batch_ctx_t *bc  = a->bc;
    const uint32_t q_dim_l = kont_model_layer_q_dim(m, a->layer);
    const uint32_t kv_mul  = m->n_heads / m->n_kv_heads;
    const uint32_t n_grp   = kont_gqa_groups_per_kvh(kv_mul);
    const uint32_t gpr     = m->n_kv_heads * n_grp;
    const size_t   sub_st  = bc->gqa_worker_att_stride / 4u;
    float *att_base = bc->gqa_worker_att + (size_t)worker_id * bc->gqa_worker_att_stride;
    for (uint32_t t = task_lo; t < task_hi; ++t) {
        const uint32_t b      = t / gpr;
        const uint32_t g      = t % gpr;
        const uint32_t kvh    = g / n_grp;
        const uint32_t sub    = g % n_grp;
        const uint32_t gsz    = kont_gqa_group_size(kv_mul, sub);
        const uint32_t h_base = kont_gqa_group_head_base(kvh, kv_mul, sub);
        const float *q_row    = bc->Q + (size_t)b * q_dim_l;
        float *out_row        = bc->XB + (size_t)b * q_dim_l;
        if (gsz == 4u) {
            gqa_cow_attention_group4(m, bc->seqs[b], a->layer, bc->positions[b],
                                     kvh, h_base, q_row, att_base, sub_st, out_row);
        } else {
            for (uint32_t j = 0u; j < gsz; ++j) {
                gqa_cow_attention_head(m, bc->seqs[b], a->layer, bc->positions[b],
                                       h_base + j, q_row, att_base, out_row);
            }
        }
    }
}

typedef struct {
    const kont_model_t      *m;
    kont_batch_ctx_t        *bc;
    const kont_model_spec_t *spec;
    uint32_t                 B, H, F;
    uint32_t                 kv_dt, rope_neox;
    int32_t                  deterministic_gemm;
    int32_t                  compute_logits;
    int                      next_rms_prefused;
} cpu_gqa_vm_ctx_t;

static int32_t cpu_gqa_vm_exec_op(void *vptr, uint32_t l, const kont_plan_op_t *op, int32_t gop, int32_t is_last_layer) {
    cpu_gqa_vm_ctx_t *vc = (cpu_gqa_vm_ctx_t *)vptr;
    const kont_model_t *m = vc->m;
    kont_batch_ctx_t *bc = vc->bc;
    const kont_model_spec_t *spec = vc->spec;
    const kont_layer_weights_t *lw = &m->layers[l];
    const uint32_t B = vc->B, H = vc->H, F = vc->F;
    const uint32_t hd_l        = kont_model_layer_head_dim(m, l);
    const uint32_t q_dim_l     = kont_model_layer_q_dim(m, l);
    const uint32_t kv_dim_l    = kont_model_layer_kv_dim(m, l);
    const uint32_t kv_groups_l = kv_dim_l >> 5u;
    const uint32_t k_eq_v      = kont_model_layer_k_eq_v(m, l);
    const float    r_theta     = kont_model_layer_rope_theta(m, l);
    const uint32_t r_dim       = kont_model_layer_rope_dim(m, l);

    if (op && op->opcode == (uint16_t)KONT_PLAN_OP_RESIDUAL_RMS_NEXT) {
        if (lw->post_ffn_norm) {
            for (uint32_t b = 0; b < B; ++b) {
                deterministic_rmsnorm_row_f32(bc->XB2 + (size_t)b * H, lw->post_ffn_norm,
                                              bc->XB2 + (size_t)b * H, H, m->rms_eps);
            }
        }
        for (size_t i = 0; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];
        if (!is_last_layer) {
            const float *next_rms = m->layers[l + 1u].rms_att;
            for (uint32_t b = 0; b < B; ++b) {
                deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, next_rms,
                                              bc->XB + (size_t)b * H, H, m->rms_eps);
            }
            vc->next_rms_prefused = 1;
        }
        return KONT_PLAN_VM_CONT;
    }

    if (gop < 0) return KONT_PLAN_VM_CONT;

    switch (gop) {
    case KONT_GRAPH_OP_RMSNORM_ATT:
        if (vc->next_rms_prefused) {
            vc->next_rms_prefused = 0;
        } else {
            for (uint32_t b = 0; b < B; ++b) {
                deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, lw->rms_att,
                                              bc->XB + (size_t)b * H, H, m->rms_eps);
            }
        }
        break;
    case KONT_GRAPH_OP_QKV_PROJ:
        vc->next_rms_prefused = 0;
        cpu_linear_dispatch(m, bc->Q, bc->XB, lw->wq, lw->wq_f16, lw->wq_q4, &lw->wt_q, B, q_dim_l,  H, vc->deterministic_gemm);
        cpu_linear_dispatch(m, bc->K, bc->XB, lw->wk, lw->wk_f16, lw->wk_q4, &lw->wt_k, B, kv_dim_l, H, vc->deterministic_gemm);
        if (k_eq_v) {
            memcpy(bc->V, bc->K, (size_t)B * kv_dim_l * sizeof(float));
        } else {
            cpu_linear_dispatch(m, bc->V, bc->XB, lw->wv, lw->wv_f16, lw->wv_q4, &lw->wt_v, B, kv_dim_l, H, vc->deterministic_gemm);
        }
        if (spec->has_qkv_bias && lw->bq && lw->bk) {
            for (uint32_t b = 0; b < B; ++b) {
                float *qb = bc->Q + (size_t)b * q_dim_l;
                float *kb = bc->K + (size_t)b * kv_dim_l;
                float *vb = bc->V + (size_t)b * kv_dim_l;
                for (uint32_t i = 0; i < q_dim_l;  ++i) qb[i] += lw->bq[i];
                for (uint32_t i = 0; i < kv_dim_l; ++i) {
                    kb[i] += lw->bk[i];
                    if (k_eq_v) vb[i] = kb[i];
                    else if (lw->bv) vb[i] += lw->bv[i];
                }
            }
        }
        break;
    case KONT_GRAPH_OP_Q_PROJ:
        vc->next_rms_prefused = 0;
        cpu_linear_dispatch(m, bc->Q, bc->XB, lw->wq, lw->wq_f16, lw->wq_q4, &lw->wt_q, B, q_dim_l, H, vc->deterministic_gemm);
        if (spec->has_qkv_bias && lw->bq) {
            for (uint32_t b = 0; b < B; ++b) {
                float *qb = bc->Q + (size_t)b * q_dim_l;
                for (uint32_t i = 0; i < q_dim_l; ++i) qb[i] += lw->bq[i];
            }
        }
        break;
    case KONT_GRAPH_OP_K_PROJ:
        cpu_linear_dispatch(m, bc->K, bc->XB, lw->wk, lw->wk_f16, lw->wk_q4, &lw->wt_k, B, kv_dim_l, H, vc->deterministic_gemm);
        if (spec->has_qkv_bias && lw->bk) {
            for (uint32_t b = 0; b < B; ++b) {
                float *kb = bc->K + (size_t)b * kv_dim_l;
                for (uint32_t i = 0; i < kv_dim_l; ++i) kb[i] += lw->bk[i];
            }
        }
        break;
    case KONT_GRAPH_OP_V_PROJ:
        if (k_eq_v) {
            memcpy(bc->V, bc->K, (size_t)B * kv_dim_l * sizeof(float));
        } else {
            cpu_linear_dispatch(m, bc->V, bc->XB, lw->wv, lw->wv_f16, lw->wv_q4, &lw->wt_v, B, kv_dim_l, H, vc->deterministic_gemm);
            if (spec->has_qkv_bias && lw->bv) {
                for (uint32_t b = 0; b < B; ++b) {
                    float *vb = bc->V + (size_t)b * kv_dim_l;
                    for (uint32_t i = 0; i < kv_dim_l; ++i) vb[i] += lw->bv[i];
                }
            }
        }
        break;
    case KONT_GRAPH_OP_QK_NORM:
        if (lw->q_norm && lw->k_norm) {
            for (uint32_t b = 0; b < B; ++b) {
                float *qb = bc->Q + (size_t)b * q_dim_l;
                float *kb = bc->K + (size_t)b * kv_dim_l;
                for (uint32_t h = 0; h < spec->n_heads; ++h) {
                    deterministic_rmsnorm_row_f32(qb + (size_t)h * hd_l, lw->q_norm,
                                                  qb + (size_t)h * hd_l, hd_l, m->rms_eps);
                }
                for (uint32_t h = 0; h < spec->n_kv_heads; ++h) {
                    deterministic_rmsnorm_row_f32(kb + (size_t)h * hd_l, lw->k_norm,
                                                  kb + (size_t)h * hd_l, hd_l, m->rms_eps);
                }
            }
        }
        if (lw->v_norm) {
            for (uint32_t b = 0; b < B; ++b) {
                float *vb = bc->V + (size_t)b * kv_dim_l;
                for (uint32_t h = 0; h < spec->n_kv_heads; ++h) {
                    deterministic_rmsnorm_row_f32(vb + (size_t)h * hd_l, lw->v_norm,
                                                  vb + (size_t)h * hd_l, hd_l, m->rms_eps);
                }
            }
        }
        break;
    case KONT_GRAPH_OP_ROPE_SCATTER:
        for (uint32_t b = 0; b < B; ++b) {
            uint32_t pos = bc->positions[b];
            kont_seq_t *seq = bc->seqs[b];
            float *qb = bc->Q + (size_t)b * q_dim_l;
            float *kb = bc->K + (size_t)b * kv_dim_l;
            float *vb = bc->V + (size_t)b * kv_dim_l;
            apply_rope_partial_f32(qb, spec->n_heads, hd_l, r_dim, pos, r_theta, vc->rope_neox);
            apply_rope_partial_f32(kb, spec->n_kv_heads, hd_l, r_dim, pos, r_theta, vc->rope_neox);
            int32_t dst_block = seq->block_ids[pos / spec->tokens_per_block];
            uint32_t blk_slot = pos % spec->tokens_per_block;
            if (vc->kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
                uint8_t *sp = slab_kv_slot_ptr_q8(m, seq->arena, dst_block, l, blk_slot);
                int8_t *k_qs = (int8_t *)sp;
                int8_t *v_qs = (int8_t *)(sp + (size_t)kv_dim_l);
                uint16_t *k_sc = (uint16_t *)(sp + 2u * (size_t)kv_dim_l);
                uint16_t *v_sc = (uint16_t *)(sp + 2u * (size_t)kv_dim_l + 2u * (size_t)kv_groups_l);
                cpu_quantize_vec_q8_0_kv(kb, k_qs, k_sc, kv_dim_l);
                cpu_quantize_vec_q8_0_kv(vb, v_qs, v_sc, kv_dim_l);
            } else if (vc->kv_dt == (uint32_t)KONT_DTYPE_F16) {
                uint16_t *kdst = slab_kv_ptr_f16(m, seq->arena, dst_block, l, blk_slot, 0);
                uint16_t *vdst = slab_kv_ptr_f16(m, seq->arena, dst_block, l, blk_slot, 1);
                kont_gqa_pack_f16_vec_simd(kdst, kb, kv_dim_l);
                kont_gqa_pack_f16_vec_simd(vdst, vb, kv_dim_l);
            } else {
                memcpy(slab_kv_ptr_f32(m, seq->arena, dst_block, l, blk_slot, 0), kb, (size_t)kv_dim_l * sizeof(float));
                memcpy(slab_kv_ptr_f32(m, seq->arena, dst_block, l, blk_slot, 1), vb, (size_t)kv_dim_l * sizeof(float));
            }
        }
        if (!vc->compute_logits && is_last_layer) return KONT_PLAN_VM_LAYER_DONE;
        break;
    case KONT_GRAPH_OP_GQA_ATTN:
        if ((bc->active_dag.flags & KONT_DAG_CPU_GQA_PARALLEL) != 0u) {
            uint32_t max_len = 1u;
            uint64_t pos_sum = 0ULL;
            for (uint32_t b = 0u; b < B; ++b) {
                uint32_t len = bc->positions[b] + 1u;
                if (len > max_len) max_len = len;
                pos_sum += (uint64_t)len;
            }
            uint32_t n_workers = kont_cpu_pool_thread_count();
            if (!ensure_cpu_gqa_worker_att(bc, max_len, n_workers)) return KONT_PLAN_VM_ERR;
            cpu_gqa_task_arg_t garg = { m, bc, l };
            uint32_t kv_mul = spec->n_heads / spec->n_kv_heads;
            uint32_t total_groups = B * spec->n_kv_heads * kont_gqa_groups_per_kvh(kv_mul);
            uint64_t gqa_ops = pos_sum * (uint64_t)spec->n_heads * (uint64_t)hd_l * 2ULL;
            int use_par = kont_dag_cpu_gqa_parallel(&bc->active_dag, gqa_ops);
            kont_cpu_pool_parallel_for_tasks_ex(cpu_gqa_attend_parallel_worker, &garg,
                                                total_groups, gqa_ops,
                                                (uint64_t)bc->active_dag.cpu_gqa_min_ops,
                                                use_par ? n_workers : 1u, use_par);
        } else {
            for (uint32_t b = 0u; b < B; ++b) {
                gqa_cow_attention_row(m, bc->seqs[b], l, bc->positions[b],
                                      bc->Q + (size_t)b * q_dim_l, bc->att, bc->XB + (size_t)b * q_dim_l);
            }
        }
        break;
    case KONT_GRAPH_OP_O_PROJ:
        cpu_linear_dispatch(m, bc->XB2, bc->XB, lw->wo, lw->wo_f16, lw->wo_q4, &lw->wt_o, B, H, q_dim_l, vc->deterministic_gemm);
        break;
    case KONT_GRAPH_OP_RESIDUAL_RMS_FFN:
        if (lw->post_att_norm) {
            for (uint32_t b = 0; b < B; ++b) {
                deterministic_rmsnorm_row_f32(bc->XB2 + (size_t)b * H, lw->post_att_norm,
                                              bc->XB2 + (size_t)b * H, H, m->rms_eps);
            }
        }
        kont_vec_add_inplace_f32(bc->X, bc->XB2, (size_t)B * H);
        for (uint32_t b = 0; b < B; ++b) {
            deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, lw->rms_ffn,
                                          bc->XB + (size_t)b * H, H, m->rms_eps);
        }
        break;
    case KONT_GRAPH_OP_SPARSE_MOE_FFN:
        if (lw->moe_router || lw->wt_moe_router.data) {
            if (!kont_cpu_moe_ffn_batch_ctx(bc, m, lw, bc->XB, bc->XB2, B)) return KONT_PLAN_VM_ERR;
        }
        break;
    case KONT_GRAPH_OP_DENSE_SWIGLU_FFN:
        cpu_linear_dispatch(m, bc->HB,  bc->XB, lw->w_gate, lw->w_gate_f16, lw->w_gate_q4, &lw->wt_gate, B, F, H, vc->deterministic_gemm);
        cpu_linear_dispatch(m, bc->HB2, bc->XB, lw->w_up,   lw->w_up_f16,   lw->w_up_q4,   &lw->wt_up,   B, F, H, vc->deterministic_gemm);
        if (m->ffn_act_kind == KONT_ACT_GEGLU_TANH) {
            kont_cpu_geglu_inplace_f32(bc->HB, bc->HB2, (size_t)B * F);
        } else {
            kont_cpu_swiglu_inplace_f32(bc->HB, bc->HB2, (size_t)B * F);
        }
        cpu_linear_dispatch(m, bc->XB2, bc->HB, lw->w_down, lw->w_down_f16, lw->w_down_q4, &lw->wt_down, B, H, F, vc->deterministic_gemm);
        break;
    case KONT_GRAPH_OP_RESIDUAL_ADD:
        if (lw->post_ffn_norm) {
            for (uint32_t b = 0; b < B; ++b) {
                deterministic_rmsnorm_row_f32(bc->XB2 + (size_t)b * H, lw->post_ffn_norm,
                                              bc->XB2 + (size_t)b * H, H, m->rms_eps);
            }
        }
        kont_vec_add_inplace_f32(bc->X, bc->XB2, (size_t)B * H);
        break;
    default:
        break;
    }
    return KONT_PLAN_VM_CONT;
}

int32_t kont_cpu_batch_exec_ex(const kont_model_t *m, kont_batch_ctx_t *bc,
                                 int32_t deterministic_gemm, int32_t compute_logits) {
    if (!m || !bc || bc->cur_batch == 0) return 0;
    if (m->qwen4_model) {
        return kont_qwen4_batch_exec_cpu(m, bc, deterministic_gemm, compute_logits);
    }
    /* Unified Cross-Backend `ModelSpec` Graph IR execution driver.
     * Portable C11 SMP CPU executes the exact same canonical op schedule
     * derived from loaded tensor geometry as Metal GPU (`DistributedTreeRaceCancel.lean`). */
    kont_model_spec_t spec;
    if (!kont_model_spec_derive(m, &spec)) return 0;
    if (!kont_model_spec_apply_dag(&spec, &bc->active_dag)) return 0;
    bc->last_layer_op_count = spec.layer_op_count;
    bc->last_spec_topology_digest = spec.topology_digest_fnv64;
    if (spec.attn_kind == KONT_ATTN_MLA_LATENT ||
        spec.attn_kind == KONT_ATTN_MLA_SPARSE_DSA) {
        return kont_cpu_mla_moe_batch_exec(m, bc, deterministic_gemm, compute_logits);
    }
    if (spec.attn_kind == KONT_ATTN_HYBRID_DELTANET_SSM) {
        return kont_cpu_hybrid_ssm_batch_exec(m, bc, deterministic_gemm, compute_logits);
    }
    kont_cpu_f16_lut_ensure();
    const kont_slice_plan_t sp = kont_resolve_slice_plan(bc, spec.n_layers);
    const int32_t eff_logits = sp.exit_logits ? compute_logits : 0;
    if (!kont_batch_ctx_ensure_cpu_scratch(bc, m, eff_logits != 0)) return 0;
    const uint32_t B  = bc->cur_batch;
    const uint32_t H  = spec.hidden_dim;
    const uint32_t F  = spec.ffn_dim;
    const uint32_t V  = spec.vocab_size;
    const uint32_t kv_dt = (uint32_t)spec.kv_dtype;
    const uint32_t rope_neox = (spec.rope_kind == KONT_ROPE_NEOX) ? 1u : 0u;

    for (uint32_t b = 0; b < B; ++b) {
        kont_seq_t *seq = bc->seqs[b];
        int32_t tid = bc->in_tokens[b];
        if (!seq || !seq->arena || tid < 0 || (uint32_t)tid >= V) return 0;
        uint32_t blk_idx = bc->positions[b] / m->tokens_per_block;
        if (kont_seq_ensure_writable_block(seq, blk_idx) < 0) return 0;
        if (sp.entry_load_x) continue;
        float *xrow = bc->X + (size_t)b * H;
        if (m->wt_tok_embed.data) {
            cpu_dequant_embed_wt(&m->wt_tok_embed, tid, xrow, H);
        } else if (m->weight_dtype == (uint32_t)KONT_DTYPE_Q4_0) {
            size_t qs_off = kont_q4_qs_bytes(V, H);
            uint32_t nb = H >> 5u;
            const uint32_t *qs = (const uint32_t *)m->tok_embed_q4 + ((size_t)tid * nb) * 4u;
            const uint16_t *sc = (const uint16_t *)(m->tok_embed_q4 + qs_off) + (size_t)tid * nb;
            for (uint32_t blk = 0; blk < nb; ++blk) {
                float d = kont_f16_to_f32(sc[blk]);
                for (uint32_t wi = 0; wi < 4u; ++wi) {
                    uint32_t w = qs[(size_t)blk * 4u + wi];
                    for (uint32_t ni = 0; ni < 8u; ++ni) {
                        xrow[blk * 32u + wi * 8u + ni] = (float)((int)((w >> (ni * 4u)) & 0xFu) - 8) * d;
                    }
                }
            }
        } else if (m->weight_dtype == (uint32_t)KONT_DTYPE_F16) {
            const uint16_t *src = m->tok_embed_f16 + (size_t)tid * H;
            for (uint32_t i = 0; i < H; ++i) xrow[i] = kont_f16_to_f32(src[i]);
        } else {
            memcpy(xrow, m->tok_embed + (size_t)tid * H, (size_t)H * sizeof(float));
        }
        if (m->embed_scale > 0.0f) {
            kont_cpu_scale_inplace_f32(xrow, H, m->embed_scale);
        }
    }

    cpu_gqa_vm_ctx_t vm_ctx = {
        m, bc, &spec, B, H, F, kv_dt, rope_neox,
        deterministic_gemm, (eff_logits != 0 || sp.exit_save_x != 0) ? 1 : 0, 0
    };
    if (!kont_plan_vm_exec_spec_range(bc->active_plan_bytecode, spec.layer_ops, spec.layer_op_count,
                                      sp.ls, sp.le, spec.n_layers, deterministic_gemm ? 1u : 0u,
                                      cpu_gqa_vm_exec_op, &vm_ctx, NULL, &bc->spec_op_dispatches)) {
        return 0;
    }

    if (eff_logits == 2) {
        for (uint32_t b = 0; b < B; ++b) {
            if (bc->want_logits && bc->want_logits[b]) {
                deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, m->rms_final,
                                              bc->XB + (size_t)b * H, H, m->rms_eps);
                cpu_linear_dispatch(m, bc->logits + (size_t)b * V, bc->XB + (size_t)b * H,
                                    m->lm_head, m->lm_head_f16, m->lm_head_q4, &m->wt_lm_head,
                                    1u, V, H, deterministic_gemm);
                if (m->final_logit_softcap > 0.0f) {
                    kont_cpu_softcap_inplace_f32(bc->logits + (size_t)b * V, V, m->final_logit_softcap);
                }
                bc->out_tokens[b] = kont_bitset_apply_and_argmax_f32(bc->masks[b], bc->logits + (size_t)b * V, V);
            } else {
                bc->out_tokens[b] = -1;
            }
        }
    } else if (eff_logits) {
        for (uint32_t b = 0; b < B; ++b) {
            deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, m->rms_final,
                                          bc->XB + (size_t)b * H, H, m->rms_eps);
        }
        cpu_linear_dispatch(m, bc->logits, bc->XB, m->lm_head, m->lm_head_f16, m->lm_head_q4, &m->wt_lm_head, B, V, H, deterministic_gemm);
        for (uint32_t b = 0; b < B; ++b) {
            if (m->final_logit_softcap > 0.0f) {
                kont_cpu_softcap_inplace_f32(bc->logits + (size_t)b * V, V, m->final_logit_softcap);
            }
            bc->out_tokens[b] = kont_bitset_apply_and_argmax_f32(bc->masks[b], bc->logits + (size_t)b * V, V);
        }
    } else {
        memset(bc->out_tokens, 0, (size_t)B * sizeof(int32_t));
    }
    return (int32_t)B;
}

int32_t kont_batch_exec(const kont_model_t *m, kont_batch_ctx_t *bc, int32_t deterministic_gemm) {
    return kont_cpu_batch_exec_ex(m, bc, deterministic_gemm, 1);
}

#endif /* KONT_CPU_GQA_VM_H */
