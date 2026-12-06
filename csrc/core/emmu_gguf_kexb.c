/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Production C11 Implementation of Native Multi-Shard GGUF Streaming
 * Open-Strata `KEXB1` Compiler (`REQ-EMMU-24`) & Unified NEON Re-Expander.
 *
 * Pure Plane-3 actuator: ZERO Scheme callbacks, ZERO hardcoded model names,
 * ZERO closed cardinality locks, ZERO env-var overrides.
 */

#ifndef _DARWIN_C_SOURCE
#define _DARWIN_C_SOURCE
#endif
#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif

#include "kont_emmu_gguf_kexb.h"

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
    int      fd;
    uint8_t *base;
    uint64_t size;
    uint64_t data_off;
} gguf_shard_map_t;

typedef struct {
    uint32_t shard_idx;
    uint32_t ttype;
    uint64_t file_off;
    uint64_t byte_len;
    uint32_t n_experts;
    uint8_t  present;
} gguf_exp_tensor_t;

static uint64_t gguf_dtype_bytes(uint32_t ttype, uint64_t n_elems) {
    switch (ttype) {
    case 0u:  return n_elems * 4u;               /* F32 */
    case 1u:  return n_elems * 2u;               /* F16 */
    case 2u:  return (n_elems / 32u) * 18u;      /* Q4_0 */
    case 3u:  return (n_elems / 32u) * 20u;      /* Q4_1 */
    case 8u:  return (n_elems / 32u) * 34u;      /* Q8_0 */
    case 10u: return (n_elems / 256u) * 84u;     /* Q2_K */
    case 11u: return (n_elems / 256u) * 110u;    /* Q3_K */
    case 12u: return (n_elems / 256u) * 144u;    /* Q4_K */
    case 13u: return (n_elems / 256u) * 176u;    /* Q5_K */
    case 14u: return (n_elems / 256u) * 210u;    /* Q6_K */
    case 23u: return (n_elems / 256u) * 136u;    /* IQ4_XS */
    case 30u: return n_elems * 2u;               /* BF16 */
    default:  return 0u;
    }
}

static int gguf_read_u32(FILE *f, uint32_t *out) {
    return fread(out, 4u, 1u, f) == 1u ? 0 : -1;
}
static int gguf_read_u64(FILE *f, uint64_t *out) {
    return fread(out, 8u, 1u, f) == 1u ? 0 : -1;
}

static int gguf_skip_val(FILE *f, uint32_t vt) {
    switch (vt) {
    case 0u: case 1u: case 7u: return fseeko(f, 1, SEEK_CUR);
    case 2u: case 3u:          return fseeko(f, 2, SEEK_CUR);
    case 4u: case 5u: case 6u: return fseeko(f, 4, SEEK_CUR);
    case 10u: case 11u: case 12u: return fseeko(f, 8, SEEK_CUR);
    case 8u: {
        uint64_t sl = 0u;
        if (gguf_read_u64(f, &sl) != 0) return -1;
        return fseeko(f, (off_t)sl, SEEK_CUR);
    }
    case 9u: {
        uint32_t at = 0u;
        uint64_t an = 0u;
        if (gguf_read_u32(f, &at) != 0 || gguf_read_u64(f, &an) != 0) return -1;
        for (uint64_t j = 0u; j < an; j++) {
            if (gguf_skip_val(f, at) != 0) return -1;
        }
        return 0;
    }
    default: return -1;
    }
}

/* Parse shard header and index expert tensors for [layer_start, layer_start + layer_count).
 * Slots per layer: 0=gate (or fused gate_up), 1=up, 2=down, 3=aux (e.g. down scale). */
static int gguf_index_shard(const char *path,
                            uint32_t shard_idx,
                            uint64_t shard_size,
                            uint32_t layer_start,
                            uint32_t layer_count,
                            gguf_exp_tensor_t *table, /* [layer_count * 4] */
                            uint32_t *out_fused_flag) {
    FILE *f = fopen(path, "rb");
    if (!f) return -1;
    char magic[4];
    uint32_t ver = 0u;
    uint64_t n_tensors = 0u, n_kv = 0u;
    if (fread(magic, 1u, 4u, f) != 4u || memcmp(magic, "GGUF", 4u) != 0 ||
        gguf_read_u32(f, &ver) != 0 || gguf_read_u64(f, &n_tensors) != 0 ||
        gguf_read_u64(f, &n_kv) != 0) {
        fclose(f);
        return -1;
    }
    uint32_t align = 32u;
    for (uint64_t i = 0u; i < n_kv; i++) {
        uint64_t klen = 0u;
        if (gguf_read_u64(f, &klen) != 0) { fclose(f); return -1; }
        char kbuf[128];
        size_t rlen = (klen < sizeof(kbuf) - 1u) ? (size_t)klen : (sizeof(kbuf) - 1u);
        if (fread(kbuf, 1u, rlen, f) != rlen) { fclose(f); return -1; }
        kbuf[rlen] = '\0';
        if (klen > rlen && fseeko(f, (off_t)(klen - rlen), SEEK_CUR) != 0) { fclose(f); return -1; }
        uint32_t vt = 0u;
        if (gguf_read_u32(f, &vt) != 0) { fclose(f); return -1; }
        if (vt == 4u && strcmp(kbuf, "general.alignment") == 0) {
            if (gguf_read_u32(f, &align) != 0 || align == 0u) { fclose(f); return -1; }
        } else {
            if (gguf_skip_val(f, vt) != 0) { fclose(f); return -1; }
        }
    }

    /* Pass 1 over tensor descriptors: record relative offsets; patch with data_off after loop */
    uint8_t *touched = (uint8_t *)calloc((size_t)layer_count * 4u, 1u);
    if (!touched) { fclose(f); return -1; }

    for (uint64_t i = 0u; i < n_tensors; i++) {
        uint64_t nlen = 0u;
        if (gguf_read_u64(f, &nlen) != 0) { free(touched); fclose(f); return -1; }
        char tname[160];
        size_t rlen = (nlen < sizeof(tname) - 1u) ? (size_t)nlen : (sizeof(tname) - 1u);
        if (fread(tname, 1u, rlen, f) != rlen) { free(touched); fclose(f); return -1; }
        tname[rlen] = '\0';
        if (nlen > rlen && fseeko(f, (off_t)(nlen - rlen), SEEK_CUR) != 0) { free(touched); fclose(f); return -1; }

        uint32_t nd = 0u;
        if (gguf_read_u32(f, &nd) != 0 || nd == 0u || nd > 4u) { free(touched); fclose(f); return -1; }
        uint64_t dims[4] = {1u, 1u, 1u, 1u};
        uint64_t ne = 1u;
        for (uint32_t d = 0u; d < nd; d++) {
            if (gguf_read_u64(f, &dims[d]) != 0) { free(touched); fclose(f); return -1; }
            ne *= dims[d];
        }
        uint32_t tt = 0u;
        uint64_t rel_off = 0u;
        if (gguf_read_u32(f, &tt) != 0 || gguf_read_u64(f, &rel_off) != 0) {
            free(touched); fclose(f); return -1;
        }

        unsigned int blk = 0u;
        char suffix[96] = {0};
        if (sscanf(tname, "blk.%u.%95s", &blk, suffix) == 2 &&
            blk >= layer_start && blk < layer_start + layer_count) {
            int role = -1;
            if (strcmp(suffix, "ffn_gate_exps.weight") == 0) {
                role = 0;
            } else if (strcmp(suffix, "ffn_gate_up_exps.weight") == 0) {
                role = 0;
                if (out_fused_flag) *out_fused_flag = 1u;
            } else if (strcmp(suffix, "ffn_up_exps.weight") == 0) {
                role = 1;
            } else if (strcmp(suffix, "ffn_down_exps.weight") == 0) {
                role = 2;
            } else if (strcmp(suffix, "ffn_down_exps.scale") == 0) {
                role = 3;
            }
            if (role >= 0) {
                uint32_t idx = (blk - layer_start) * 4u + (uint32_t)role;
                uint64_t blen = gguf_dtype_bytes(tt, ne);
                uint32_t n_exp = (uint32_t)dims[nd - 1u];
                if (blen > 0u && n_exp > 0u) {
                    table[idx].shard_idx = shard_idx;
                    table[idx].ttype     = tt;
                    table[idx].file_off  = rel_off;
                    table[idx].byte_len  = blen;
                    table[idx].n_experts = n_exp;
                    table[idx].present   = 1u;
                    touched[idx]         = 1u;
                }
            }
        }
    }

    off_t cur = ftello(f);
    fclose(f);
    if (cur < 0) { free(touched); return -1; }
    uint64_t data_off = (((uint64_t)cur + (uint64_t)align - 1u) / (uint64_t)align) * (uint64_t)align;

    for (uint32_t i = 0u; i < layer_count * 4u; i++) {
        if (touched[i]) {
            if (table[i].file_off > UINT64_MAX - data_off) { free(touched); return -1; }
            table[i].file_off += data_off;
            if (!kont_gguf_kexb_span_ok(0u, 1u, table[i].file_off, table[i].byte_len, shard_size)) {
                free(touched);
                return -1;
            }
        }
    }
    free(touched);
    return 0;
}

static uint64_t evict_source_tensor_pages(const gguf_shard_map_t *shards,
                                          uint32_t n_shards,
                                          const gguf_exp_tensor_t *t,
                                          uint64_t page_sz) {
    if (!t || !t->present || t->shard_idx >= n_shards) return 0u;
    const gguf_shard_map_t *sh = &shards[t->shard_idx];
    uint64_t lo = kont_emmu_vm_inward_lo(t->file_off, page_sz);
    uint64_t hi = kont_emmu_vm_inward_hi(t->file_off + t->byte_len, page_sz);
    if (hi > lo && hi <= sh->size) {
        (void)madvise(sh->base + lo, (size_t)(hi - lo), MADV_DONTNEED);
        return hi - lo;
    }
    return 0u;
}

int kont_emmu_gguf_compile_kexb_streaming(const kont_residency_cmd_t *cmd,
                                          const char *const *shard_paths,
                                          uint32_t n_shards,
                                          const char *out_kexb_path,
                                          uint32_t layer_start,
                                          uint32_t layer_count,
                                          uint32_t expert_limit,
                                          const uint8_t *slot_stratum_ids,
                                          kont_gguf_kexb_compile_report_t *out_report) {
    /* Fail-closed Plane-2 -> Plane-3 boundary contract gate */
    if (!kont_residency_cmd_admitted(cmd) || !shard_paths || n_shards == 0u ||
        !out_kexb_path || layer_count == 0u) {
        return -1;
    }

    gguf_shard_map_t *shards = (gguf_shard_map_t *)calloc(n_shards, sizeof(*shards));
    gguf_exp_tensor_t *table = (gguf_exp_tensor_t *)calloc((size_t)layer_count * 4u, sizeof(*table));
    if (!shards || !table) { free(shards); free(table); return -1; }

    uint32_t fused_layout = 0u;
    int rc = 0;
    for (uint32_t s = 0u; s < n_shards; s++) {
        shards[s].fd = -1;
        int fd = open(shard_paths[s], O_RDONLY);
        struct stat st;
        if (fd < 0 || fstat(fd, &st) != 0 || st.st_size <= 0) {
            if (fd >= 0) close(fd);
            rc = -1;
            break;
        }
        void *m = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_SHARED, fd, 0);
        if (m == MAP_FAILED) { close(fd); rc = -1; break; }
        (void)madvise(m, (size_t)st.st_size, MADV_RANDOM);
        shards[s].fd = fd;
        shards[s].base = (uint8_t *)m;
        shards[s].size = (uint64_t)st.st_size;
        if (gguf_index_shard(shard_paths[s], s, shards[s].size, layer_start, layer_count,
                             table, &fused_layout) != 0) {
            rc = -1;
            break;
        }
    }

    uint32_t n_experts_model = 0u;
    if (rc == 0) {
        if (!table[0].present || !table[2].present) rc = -1;
        else n_experts_model = table[0].n_experts;
    }
    uint32_t n_exp_out = (expert_limit > 0u && expert_limit < n_experts_model)
                             ? expert_limit : n_experts_model;
    if (rc == 0 && n_exp_out == 0u) rc = -1;

    kont_emmu_bundle_writer_t *w = NULL;
    if (rc == 0 && kont_emmu_bundle_writer_create(out_kexb_path, layer_count, n_exp_out, &w) != 0) {
        rc = -1;
    }

    uint64_t page_sz = (uint64_t)sysconf(_SC_PAGESIZE);
    if (page_sz < 4096u) page_sz = 4096u;

    uint8_t *q2_g = NULL, *q2_u = NULL, *q2_d = NULL;
    size_t q2_cap = 0u;
    uint32_t native_cnt = 0u, compact_cnt = 0u;
    uint64_t src_bytes_acc = 0u, evict_acc = 0u;

    for (uint32_t l = 0u; rc == 0 && l < layer_count; l++) {
        const gguf_exp_tensor_t *tg = &table[l * 4u + 0u];
        const gguf_exp_tensor_t *tu = &table[l * 4u + 1u];
        const gguf_exp_tensor_t *td = &table[l * 4u + 2u];
        const gguf_exp_tensor_t *ta = &table[l * 4u + 3u];
        if (!tg->present || !td->present) { rc = -1; break; }

        uint64_t bg = tg->byte_len / tg->n_experts;
        uint64_t bu = tu->present ? (tu->byte_len / tu->n_experts) : 0u;
        uint64_t bd = td->byte_len / td->n_experts;
        uint64_t ba = ta->present ? (ta->byte_len / ta->n_experts) : 0u;

        size_t need_q2 = (size_t)((bg > bd ? bg : bd) > bu ? (bg > bd ? bg : bd) : bu);
        if (need_q2 > q2_cap) {
            free(q2_g); free(q2_u); free(q2_d);
            q2_g = (uint8_t *)malloc(need_q2);
            q2_u = (uint8_t *)malloc(need_q2);
            q2_d = (uint8_t *)malloc(need_q2);
            if (!q2_g || !q2_u || !q2_d) { rc = -1; break; }
            q2_cap = need_q2;
        }

        for (uint32_t e = 0u; e < n_exp_out; e++) {
            uint64_t og = tg->file_off + (uint64_t)e * bg;
            uint64_t ou = tu->present ? (tu->file_off + (uint64_t)e * bu) : 0u;
            uint64_t od = td->file_off + (uint64_t)e * bd;
            uint64_t oa = ta->present ? (ta->file_off + (uint64_t)e * ba) : 0u;

            if (!kont_gguf_kexb_span_ok(tg->shard_idx, n_shards, og, bg, shards[tg->shard_idx].size) ||
                !kont_gguf_kexb_span_ok(td->shard_idx, n_shards, od, bd, shards[td->shard_idx].size) ||
                (tu->present && !kont_gguf_kexb_span_ok(tu->shard_idx, n_shards, ou, bu, shards[tu->shard_idx].size)) ||
                (ta->present && !kont_gguf_kexb_span_ok(ta->shard_idx, n_shards, oa, ba, shards[ta->shard_idx].size))) {
                rc = -1;
                break;
            }

            const uint8_t *pg = shards[tg->shard_idx].base + og;
            const uint8_t *pu = tu->present ? (shards[tu->shard_idx].base + ou) : NULL;
            const uint8_t *pd = shards[td->shard_idx].base + od;
            const uint8_t *pa = ta->present ? (shards[ta->shard_idx].base + oa) : NULL;
            src_bytes_acc += bg + bu + bd + ba;

            uint32_t sid = slot_stratum_ids ? (uint32_t)slot_stratum_ids[l * n_exp_out + e]
                                            : KONT_RESIDENCY_STRATUM_NATIVE;
            int use_q2 = (sid == KONT_RESIDENCY_STRATUM_Q2_EMMU &&
                          kont_residency_compact_stratum_admitted(0u, sid, cmd->open_strata_count, tg->ttype, bg) &&
                          kont_residency_compact_stratum_admitted(0u, sid, cmd->open_strata_count, td->ttype, bd) &&
                          (!tu->present || kont_residency_compact_stratum_admitted(0u, sid, cmd->open_strata_count, tu->ttype, bu)));

            if (use_q2) {
                uint64_t nbg = bg / KONT_EMMU_Q4_0_BLOCK_BYTES;
                uint64_t nbu = bu / KONT_EMMU_Q4_0_BLOCK_BYTES;
                uint64_t nbd = bd / KONT_EMMU_Q4_0_BLOCK_BYTES;
                if (kont_emmu_q4_0_to_q2_0_neon(pg, q2_g, nbg) != 0 ||
                    (tu->present && kont_emmu_q4_0_to_q2_0_neon(pu, q2_u, nbu) != 0) ||
                    kont_emmu_q4_0_to_q2_0_neon(pd, q2_d, nbd) != 0) {
                    rc = -1;
                    break;
                }
                if (kont_emmu_bundle_writer_add_expert(
                        w, l, e,
                        q2_g, (uint32_t)kont_emmu_q2_0_bytes(nbg),
                        tu->present ? q2_u : NULL, tu->present ? (uint32_t)kont_emmu_q2_0_bytes(nbu) : 0u,
                        q2_d, (uint32_t)kont_emmu_q2_0_bytes(nbd),
                        pa, (uint32_t)ba,
                        KONT_RESIDENCY_STRATUM_Q2_EMMU, tg->ttype) != 0) {
                    rc = -1;
                    break;
                }
                compact_cnt++;
            } else {
                if (kont_emmu_bundle_writer_add_expert(
                        w, l, e,
                        pg, (uint32_t)bg,
                        pu, (uint32_t)bu,
                        pd, (uint32_t)bd,
                        pa, (uint32_t)ba,
                        KONT_RESIDENCY_STRATUM_NATIVE, tg->ttype) != 0) {
                    rc = -1;
                    break;
                }
                native_cnt++;
            }
        }
        /* Streaming RSS bound: immediately release finished layer's source GGUF pages! */
        evict_acc += evict_source_tensor_pages(shards, n_shards, tg, page_sz);
        evict_acc += evict_source_tensor_pages(shards, n_shards, tu, page_sz);
        evict_acc += evict_source_tensor_pages(shards, n_shards, td, page_sz);
    }

    if (w) {
        if (kont_emmu_bundle_writer_finalize(w) != 0) rc = -1;
    }

    struct stat ost;
    uint64_t out_sz = (rc == 0 && stat(out_kexb_path, &ost) == 0) ? (uint64_t)ost.st_size : 0u;
    if (rc == 0 && out_report) {
        memset(out_report, 0, sizeof(*out_report));
        out_report->n_shards             = n_shards;
        out_report->n_layers_compiled    = layer_count;
        out_report->n_experts_per_layer  = n_exp_out;
        out_report->total_slots_compiled = native_cnt + compact_cnt;
        out_report->native_slots         = native_cnt;
        out_report->compact_slots        = compact_cnt;
        out_report->fused_gate_up_layout = fused_layout;
        out_report->source_expert_bytes  = src_bytes_acc;
        out_report->output_bundle_bytes  = out_sz;
        out_report->evicted_source_bytes = evict_acc;
    }

    free(q2_g); free(q2_u); free(q2_d);
    for (uint32_t s = 0u; s < n_shards; s++) {
        if (shards[s].base && shards[s].size > 0u) munmap(shards[s].base, (size_t)shards[s].size);
        if (shards[s].fd >= 0) close(shards[s].fd);
    }
    free(shards);
    free(table);
    return rc;
}

int kont_emmu_bundle_materialize_q4_view(const kont_emmu_bundle_t *bundle,
                                         uint32_t layer_id,
                                         uint32_t expert_id,
                                         uint32_t verify_crc,
                                         uint8_t *scratch_q4,
                                         size_t scratch_cap,
                                         kont_emmu_bundle_view_t *out_view,
                                         uint32_t *out_was_reexpanded) {
    if (out_was_reexpanded) *out_was_reexpanded = 0u;
    if (!bundle || !out_view) return -1;
    kont_emmu_bundle_view_t v;
    int rc = kont_emmu_bundle_view_expert(bundle, layer_id, expert_id, verify_crc, &v);
    if (rc != 0) return rc;

    if (v.quant_tier == KONT_RESIDENCY_STRATUM_NATIVE) {
        *out_view = v;
        return 0;
    }
    if (v.quant_tier != KONT_RESIDENCY_STRATUM_Q2_EMMU || !scratch_q4) return -1;
    if ((v.gate_bytes % KONT_EMMU_Q2_0_BLOCK_BYTES) != 0u ||
        (v.up_bytes   % KONT_EMMU_Q2_0_BLOCK_BYTES) != 0u ||
        (v.down_bytes % KONT_EMMU_Q2_0_BLOCK_BYTES) != 0u) {
        return -1;
    }

    uint64_t nbg = v.gate_bytes / KONT_EMMU_Q2_0_BLOCK_BYTES;
    uint64_t nbu = v.up_bytes   / KONT_EMMU_Q2_0_BLOCK_BYTES;
    uint64_t nbd = v.down_bytes / KONT_EMMU_Q2_0_BLOCK_BYTES;
    uint64_t q4g = kont_emmu_q4_0_bytes(nbg);
    uint64_t q4u = kont_emmu_q4_0_bytes(nbu);
    uint64_t q4d = kont_emmu_q4_0_bytes(nbd);
    if (q4g + q4u + q4d > (uint64_t)scratch_cap) return -1;

    uint8_t *pg = scratch_q4;
    uint8_t *pu = pg + q4g;
    uint8_t *pd = pu + q4u;
    if (nbg > 0u && kont_emmu_q2_0_to_q4_0_neon(v.gate_ptr, pg, nbg) != 0) return -1;
    if (nbu > 0u && kont_emmu_q2_0_to_q4_0_neon(v.up_ptr,   pu, nbu) != 0) return -1;
    if (nbd > 0u && kont_emmu_q2_0_to_q4_0_neon(v.down_ptr, pd, nbd) != 0) return -1;

    *out_view            = v;
    out_view->base_ptr   = scratch_q4;
    out_view->gate_ptr   = (q4g > 0u) ? pg : NULL;
    out_view->up_ptr     = (q4u > 0u) ? pu : NULL;
    out_view->down_ptr   = (q4d > 0u) ? pd : NULL;
    out_view->gate_bytes = (uint32_t)q4g;
    out_view->up_bytes   = (uint32_t)q4u;
    out_view->down_bytes = (uint32_t)q4d;
    out_view->payload_len = q4g + q4u + q4d + v.aux_bytes;
    if (out_was_reexpanded) *out_was_reexpanded = 1u;
    return 0;
}
