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
    const kont_model_t      *m;
    kont_batch_ctx_t        *bc;
    const kont_model_spec_t *spec;
    uint32_t                 B, H, KV, F;
    uint32_t                 kv_dt, kv_groups, rope_neox;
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
    const uint32_t B = vc->B, H = vc->H, KV = vc->KV, F = vc->F;

    if (op && op->opcode == (uint16_t)KONT_PLAN_OP_RESIDUAL_RMS_NEXT) {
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
        cpu_linear_dispatch(m, bc->Q, bc->XB, lw->wq, lw->wq_f16, lw->wq_q4, &lw->wt_q, B, H,  H, vc->deterministic_gemm);
        cpu_linear_dispatch(m, bc->K, bc->XB, lw->wk, lw->wk_f16, lw->wk_q4, &lw->wt_k, B, KV, H, vc->deterministic_gemm);
        cpu_linear_dispatch(m, bc->V, bc->XB, lw->wv, lw->wv_f16, lw->wv_q4, &lw->wt_v, B, KV, H, vc->deterministic_gemm);
        if (spec->has_qkv_bias && lw->bq && lw->bk && lw->bv) {
            for (uint32_t b = 0; b < B; ++b) {
                float *qb = bc->Q + (size_t)b * H;
                float *kb = bc->K + (size_t)b * KV;
                float *vb = bc->V + (size_t)b * KV;
                for (uint32_t i = 0; i < H;  ++i) qb[i] += lw->bq[i];
                for (uint32_t i = 0; i < KV; ++i) { kb[i] += lw->bk[i]; vb[i] += lw->bv[i]; }
            }
        }
        break;
    case KONT_GRAPH_OP_Q_PROJ:
        vc->next_rms_prefused = 0;
        cpu_linear_dispatch(m, bc->Q, bc->XB, lw->wq, lw->wq_f16, lw->wq_q4, &lw->wt_q, B, H, H, vc->deterministic_gemm);
        if (spec->has_qkv_bias && lw->bq) {
            for (uint32_t b = 0; b < B; ++b) {
                float *qb = bc->Q + (size_t)b * H;
                for (uint32_t i = 0; i < H; ++i) qb[i] += lw->bq[i];
            }
        }
        break;
    case KONT_GRAPH_OP_K_PROJ:
        cpu_linear_dispatch(m, bc->K, bc->XB, lw->wk, lw->wk_f16, lw->wk_q4, &lw->wt_k, B, KV, H, vc->deterministic_gemm);
        if (spec->has_qkv_bias && lw->bk) {
            for (uint32_t b = 0; b < B; ++b) {
                float *kb = bc->K + (size_t)b * KV;
                for (uint32_t i = 0; i < KV; ++i) kb[i] += lw->bk[i];
            }
        }
        break;
    case KONT_GRAPH_OP_V_PROJ:
        cpu_linear_dispatch(m, bc->V, bc->XB, lw->wv, lw->wv_f16, lw->wv_q4, &lw->wt_v, B, KV, H, vc->deterministic_gemm);
        if (spec->has_qkv_bias && lw->bv) {
            for (uint32_t b = 0; b < B; ++b) {
                float *vb = bc->V + (size_t)b * KV;
                for (uint32_t i = 0; i < KV; ++i) vb[i] += lw->bv[i];
            }
        }
        break;
    case KONT_GRAPH_OP_QK_NORM:
        if (lw->q_norm && lw->k_norm) {
            for (uint32_t b = 0; b < B; ++b) {
                float *qb = bc->Q + (size_t)b * H;
                float *kb = bc->K + (size_t)b * KV;
                for (uint32_t h = 0; h < spec->n_heads; ++h) {
                    deterministic_rmsnorm_row_f32(qb + (size_t)h * spec->head_dim, lw->q_norm,
                                                  qb + (size_t)h * spec->head_dim, spec->head_dim, m->rms_eps);
                }
                for (uint32_t h = 0; h < spec->n_kv_heads; ++h) {
                    deterministic_rmsnorm_row_f32(kb + (size_t)h * spec->head_dim, lw->k_norm,
                                                  kb + (size_t)h * spec->head_dim, spec->head_dim, m->rms_eps);
                }
            }
        }
        break;
    case KONT_GRAPH_OP_ROPE_SCATTER:
        for (uint32_t b = 0; b < B; ++b) {
            uint32_t pos = bc->positions[b];
            kont_seq_t *seq = bc->seqs[b];
            float *qb = bc->Q + (size_t)b * H;
            float *kb = bc->K + (size_t)b * KV;
            float *vb = bc->V + (size_t)b * KV;
            apply_rope_f32(qb, spec->n_heads, spec->head_dim, pos, m->rope_theta, vc->rope_neox);
            apply_rope_f32(kb, spec->n_kv_heads, spec->head_dim, pos, m->rope_theta, vc->rope_neox);
            int32_t dst_block = seq->block_ids[pos / spec->tokens_per_block];
            uint32_t blk_slot = pos % spec->tokens_per_block;
            if (vc->kv_dt == (uint32_t)KONT_DTYPE_Q8_0) {
                uint8_t *sp = slab_kv_slot_ptr_q8(m, seq->arena, dst_block, l, blk_slot);
                int8_t *k_qs = (int8_t *)sp;
                int8_t *v_qs = (int8_t *)(sp + (size_t)KV);
                uint16_t *k_sc = (uint16_t *)(sp + 2u * (size_t)KV);
                uint16_t *v_sc = (uint16_t *)(sp + 2u * (size_t)KV + 2u * (size_t)vc->kv_groups);
                cpu_quantize_vec_q8_0_kv(kb, k_qs, k_sc, KV);
                cpu_quantize_vec_q8_0_kv(vb, v_qs, v_sc, KV);
            } else if (vc->kv_dt == (uint32_t)KONT_DTYPE_F16) {
                uint16_t *kdst = slab_kv_ptr_f16(m, seq->arena, dst_block, l, blk_slot, 0);
                uint16_t *vdst = slab_kv_ptr_f16(m, seq->arena, dst_block, l, blk_slot, 1);
                for (uint32_t i = 0; i < KV; ++i) { kdst[i] = kont_pack_f16(kb[i]); vdst[i] = kont_pack_f16(vb[i]); }
            } else {
                memcpy(slab_kv_ptr_f32(m, seq->arena, dst_block, l, blk_slot, 0), kb, (size_t)KV * sizeof(float));
                memcpy(slab_kv_ptr_f32(m, seq->arena, dst_block, l, blk_slot, 1), vb, (size_t)KV * sizeof(float));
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
            uint64_t gqa_ops = pos_sum * (uint64_t)spec->n_heads * (uint64_t)spec->head_dim * 2ULL;
            int use_par = kont_dag_cpu_gqa_parallel(&bc->active_dag, gqa_ops);
            kont_cpu_pool_parallel_for_tasks_ex(cpu_gqa_attend_parallel_worker, &garg,
                                                B * spec->n_heads, gqa_ops,
                                                (uint64_t)bc->active_dag.cpu_gqa_min_ops,
                                                use_par ? n_workers : 1u, use_par);
        } else {
            for (uint32_t b = 0u; b < B; ++b) {
                gqa_cow_attention_row(m, bc->seqs[b], l, bc->positions[b],
                                      bc->Q + (size_t)b * H, bc->att, bc->XB + (size_t)b * H);
            }
        }
        break;
    case KONT_GRAPH_OP_O_PROJ:
        cpu_linear_dispatch(m, bc->XB2, bc->XB, lw->wo, lw->wo_f16, lw->wo_q4, &lw->wt_o, B, H, H, vc->deterministic_gemm);
        break;
    case KONT_GRAPH_OP_RESIDUAL_RMS_FFN:
        for (size_t i = 0; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];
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
        for (size_t i = 0; i < (size_t)B * F; ++i) {
            float g = bc->HB[i];
            bc->HB[i] = (g / (1.0f + expf(-g))) * bc->HB2[i];
        }
        cpu_linear_dispatch(m, bc->XB2, bc->HB, lw->w_down, lw->w_down_f16, lw->w_down_q4, &lw->wt_down, B, H, F, vc->deterministic_gemm);
        break;
    case KONT_GRAPH_OP_RESIDUAL_ADD:
        for (size_t i = 0; i < (size_t)B * H; ++i) bc->X[i] += bc->XB2[i];
        break;
    default:
        break;
    }
    return KONT_PLAN_VM_CONT;
}

int32_t kont_cpu_batch_exec_ex(const kont_model_t *m, kont_batch_ctx_t *bc,
                                 int32_t deterministic_gemm, int32_t compute_logits) {
    if (!m || !bc || bc->cur_batch == 0) return 0;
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
    const uint32_t KV = m->kv_dim;
    const uint32_t F  = spec.ffn_dim;
    const uint32_t V  = spec.vocab_size;
    const uint32_t kv_dt = (uint32_t)spec.kv_dtype;
    const uint32_t kv_groups = KV >> 5u;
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
    }

    cpu_gqa_vm_ctx_t vm_ctx = {
        m, bc, &spec, B, H, KV, F, kv_dt, kv_groups, rope_neox,
        deterministic_gemm, (eff_logits != 0 || sp.exit_save_x != 0) ? 1 : 0, 0
    };
    int32_t fb_ops[KONT_MODEL_SPEC_MAX_LAYER_OPS];
    for (uint32_t i = 0u; i < spec.layer_op_count && i < KONT_MODEL_SPEC_MAX_LAYER_OPS; ++i) {
        fb_ops[i] = (int32_t)spec.layer_ops[i];
    }
    kont_plan_vm_stats_t vm_stats;
    if (!kont_plan_vm_exec_range(bc->active_plan_bytecode, fb_ops, spec.layer_op_count,
                                 sp.ls, sp.le, spec.n_layers, deterministic_gemm ? 1u : 0u,
                                 cpu_gqa_vm_exec_op, &vm_ctx, &vm_stats)) {
        return 0;
    }
    bc->spec_op_dispatches += vm_stats.ops_dispatched;

    if (eff_logits == 2) {
        for (uint32_t b = 0; b < B; ++b) {
            if (bc->want_logits && bc->want_logits[b]) {
                deterministic_rmsnorm_row_f32(bc->X + (size_t)b * H, m->rms_final,
                                              bc->XB + (size_t)b * H, H, m->rms_eps);
                cpu_linear_dispatch(m, bc->logits + (size_t)b * V, bc->XB + (size_t)b * H,
                                    m->lm_head, m->lm_head_f16, m->lm_head_q4, &m->wt_lm_head,
                                    1u, V, H, deterministic_gemm);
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
