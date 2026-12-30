/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Modular Blind NVIDIA CUDA Actuator — Dynamic `dlopen`, Zero-Hardcoding NVRTC
 * PTX Compiler + Disk Cache, Device Buffers & File-Range Weight Residency
 * (`csrc/backends/cuda/cuda_nvrtc_and_buffers.h`, ADR-0207).
 */
#pragma once

#include "cuda_device_types.h"

#define KONT_IMM_RING_BYTES (256u * 1024u)
#define KONT_MMAP_CHUNK_CAP (256ULL * 1024ULL * 1024ULL)

/* Top-level (`depth == 0`) CUDA source indexer: injects `extern "C" ` on global
 * entries and records `ptr_param_mask` + `param_count` (`policy_bits == 0`). */
static std::string cuda_prepare_and_index_source(const char *src,
                                                 std::vector<kont_cuda_kern_sig_t> &out_sigs) {
    size_t n = strlen(src);
    std::string out;
    out.reserve(n + 512u);
    static const char kw_glob[] = {'_', '_', 'g', 'l', 'o', 'b', 'a', 'l', '_', '_', '\0'};
    static const char kw_void[] = {'v', 'o', 'i', 'd', '\0'};
    int depth = 0;
    size_t i = 0u;
    while (i < n) {
        char c = src[i];
        if (c == '/' && i + 1u < n && src[i + 1u] == '/') {
            size_t j = i + 2u;
            while (j < n && src[j] != '\n') ++j;
            if (j < n) ++j;
            out.append(src + i, j - i);
            i = j;
            continue;
        }
        if (c == '/' && i + 1u < n && src[i + 1u] == '*') {
            size_t j = i + 2u;
            while (j + 1u < n && !(src[j] == '*' && src[j + 1u] == '/')) ++j;
            j = (j + 1u < n) ? (j + 2u) : n;
            out.append(src + i, j - i);
            i = j;
            continue;
        }
        if (c == '"' || c == '\'') {
            char q = c;
            size_t j = i + 1u;
            while (j < n && src[j] != q) {
                if (src[j] == '\\' && j + 1u < n) j += 2u; else ++j;
            }
            if (j < n) ++j;
            out.append(src + i, j - i);
            i = j;
            continue;
        }
        if (depth == 0 && cuda_match_kw(src, n, i, kw_glob, 10u)) {
            out.append("extern \"C\" ");
            out.append(src + i, 10u);
            size_t p = i + 10u;
            while (p < n && (src[p] == ' ' || src[p] == '\t' || src[p] == '\n' || src[p] == '\r')) {
                out.push_back(src[p++]);
            }
            if (cuda_match_kw(src, n, p, kw_void, 4u)) {
                out.append(src + p, 4u);
                p += 4u;
                while (p < n && (src[p] == ' ' || src[p] == '\t' || src[p] == '\n' || src[p] == '\r')) {
                    out.push_back(src[p++]);
                }
                size_t nm0 = p;
                while (p < n && cuda_is_ident((unsigned char)src[p])) out.push_back(src[p++]);
                size_t nm_len = p - nm0;
                while (p < n && (src[p] == ' ' || src[p] == '\t' || src[p] == '\n' || src[p] == '\r')) {
                    out.push_back(src[p++]);
                }
                if (nm_len > 0u && p < n && src[p] == '(') {
                    size_t par0 = p + 1u;
                    int pd = 1;
                    size_t q = par0;
                    while (q < n && pd > 0) {
                        if (src[q] == '(') ++pd;
                        else if (src[q] == ')') --pd;
                        ++q;
                    }
                    size_t par_end = (pd == 0) ? (q - 1u) : q;
                    uint32_t ptr_mask = 0u, pcnt = 0u;
                    size_t seg0 = par0;
                    int ad = 0;
                    for (size_t s = par0; s <= par_end; ++s) {
                        if (s < par_end) {
                            if (src[s] == '(' || src[s] == '<') ++ad;
                            else if ((src[s] == ')' || src[s] == '>') && ad > 0) --ad;
                        }
                        if (s == par_end || (src[s] == ',' && ad == 0)) {
                            int has_tok = 0, has_star = 0;
                            for (size_t t = seg0; t < s; ++t) {
                                if (src[t] != ' ' && src[t] != '\t' && src[t] != '\n' && src[t] != '\r') has_tok = 1;
                                if (src[t] == '*') has_star = 1;
                            }
                            if (has_tok && !(s - seg0 == 4u && memcmp(src + seg0, "void", 4u) == 0)) {
                                if (has_star && pcnt < 32u) ptr_mask |= (1u << pcnt);
                                ++pcnt;
                            }
                            seg0 = s + 1u;
                        }
                    }
                    char *dup_nm = (char *)malloc(nm_len + 1u);
                    if (dup_nm) {
                        memcpy(dup_nm, src + nm0, nm_len);
                        dup_nm[nm_len] = '\0';
                        kont_cuda_kern_sig_t sg = {dup_nm, ptr_mask, pcnt};
                        out_sigs.push_back(sg);
                    }
                    out.append(src + p, q - p);
                    i = q;
                    continue;
                }
            }
            i = p;
            continue;
        }
        if (c == '{') ++depth;
        else if (c == '}' && depth > 0) --depth;
        out.push_back(c);
        ++i;
    }
    return out;
}

/* Thin NVRTC compile or direct Scheme-supplied PTX passthrough (`0` C disk cache policy). */
static CUmodule cuda_compile_or_load_ptx(kont_gpu_device_t *d, const std::string &wrapped,
                                         int32_t fast_math, int32_t has_c0, uint32_t c0,
                                         int32_t has_c1, uint32_t c1) {
    if (!has_c0 && !has_c1 && wrapped.size() >= 8u &&
        (memcmp(wrapped.data(), ".version", 8u) == 0 || memcmp(wrapped.data(), "// PTX\n", 7u) == 0)) {
        CUmodule mod = NULL;
        if (d->api.cuModuleLoadDataEx(&mod, wrapped.c_str(), 0u, NULL, NULL) == KONT_CUDA_SUCCESS && mod) {
            d->ptx_cache_hits_atomic.fetch_add(1u, std::memory_order_relaxed);
            return mod;
        }
        return NULL;
    }

    static const char *vhdr_names[3] = {"cuda_runtime.h", "stdint.h", "math.h"};
    static const char *vhdr_srcs[3]  = {
        "#pragma once\n",
        "#pragma once\n"
        "typedef signed char int8_t;\n"
        "typedef unsigned char uint8_t;\n"
        "typedef short int16_t;\n"
        "typedef unsigned short uint16_t;\n"
        "typedef int int32_t;\n"
        "typedef unsigned int uint32_t;\n"
        "typedef long long int64_t;\n"
        "typedef unsigned long long uint64_t;\n",
        "#pragma once\n"
    };

    nvrtcProgram prog = NULL;
    if (d->api.nvrtcCreateProgram(&prog, wrapped.c_str(), "kont_blind_unit.cu",
                                  3, vhdr_srcs, vhdr_names) != KONT_NVRTC_SUCCESS || !prog) {
        return NULL;
    }

    char arch_opt[64], inc_opt[576], c0_opt[64], c1_opt[64];
    snprintf(arch_opt, sizeof(arch_opt), "--gpu-architecture=compute_%d", d->target_arch);
    std::vector<const char *> opts;
    opts.push_back(arch_opt);
    opts.push_back("--std=c++17");
    if (fast_math != 0) opts.push_back("--use_fast_math");
    else                opts.push_back("--fmad=true");
    if (d->api.cuda_inc_dir[0]) {
        snprintf(inc_opt, sizeof(inc_opt), "-I%s", d->api.cuda_inc_dir);
        opts.push_back(inc_opt);
    }
    if (has_c0) { snprintf(c0_opt, sizeof(c0_opt), "-DKONT_FC0=%uu", c0); opts.push_back(c0_opt); }
    if (has_c1) { snprintf(c1_opt, sizeof(c1_opt), "-DKONT_FC1=%d", c1 ? 1 : 0); opts.push_back(c1_opt); }

    nvrtcResult crc = d->api.nvrtcCompileProgram(prog, (int)opts.size(), opts.data());
    if (crc != KONT_NVRTC_SUCCESS) {
        size_t log_sz = 0u;
        d->api.nvrtcGetProgramLogSize(prog, &log_sz);
        if (log_sz > 1u) {
            std::vector<char> log_buf(log_sz + 1u, '\0');
            d->api.nvrtcGetProgramLog(prog, log_buf.data());
            fprintf(stderr, "[cuda-dev] NVRTC compile failed (arch=compute_%d): %s\n",
                    d->target_arch, log_buf.data());
        }
        d->api.nvrtcDestroyProgram(&prog);
        return NULL;
    }

    size_t ptx_sz = 0u;
    if (d->api.nvrtcGetPTXSize(prog, &ptx_sz) != KONT_NVRTC_SUCCESS || ptx_sz == 0u) {
        d->api.nvrtcDestroyProgram(&prog);
        return NULL;
    }
    std::vector<char> ptx(ptx_sz + 1u, '\0');
    if (d->api.nvrtcGetPTX(prog, ptx.data()) != KONT_NVRTC_SUCCESS) {
        d->api.nvrtcDestroyProgram(&prog);
        return NULL;
    }
    d->api.nvrtcDestroyProgram(&prog);
    d->nvrtc_compiles_atomic.fetch_add(1u, std::memory_order_relaxed);

    CUmodule mod = NULL;
    if (d->api.cuModuleLoadDataEx(&mod, ptx.data(), 0u, NULL, NULL) != KONT_CUDA_SUCCESS) {
        return NULL;
    }
    return mod;
}

static void cuda_drain_quarantined_locked(kont_gpu_device_t *d) {
    if (d->n_active_tickets.load(std::memory_order_acquire) == 0u) {
        d->completed_epoch = d->submit_epoch.load(std::memory_order_acquire);
    }
    uint32_t rem = 0u;
    for (uint32_t i = 0u; i < d->n_bufs; ++i) {
        if (d->bufs[i].state == KONT_SLOT_QUARANTINED) {
            if (d->completed_epoch >= d->bufs[i].retire_epoch) {
                if (d->bufs[i].is_pinned_host && d->bufs[i].host_ptr && d->api.cuMemFreeHost) {
                    d->api.cuMemFreeHost(d->bufs[i].host_ptr);
                } else if (d->bufs[i].dptr) {
                    d->api.cuMemFree(d->bufs[i].dptr);
                }
                memset(&d->bufs[i], 0, sizeof(d->bufs[i]));
            } else {
                ++rem;
            }
        }
    }
    for (uint32_t w = 0u; w < d->n_weights; ++w) {
        if (d->weights[w].state == KONT_SLOT_QUARANTINED) {
            if (d->completed_epoch >= d->weights[w].retire_epoch) {
                uint32_t ci = d->weights[w].chunk;
                if (ci < d->n_chunks && d->chunks[ci].dedicated &&
                    d->chunks[ci].state == KONT_SLOT_QUARANTINED) {
                    if (d->chunks[ci].dptr) d->api.cuMemFree(d->chunks[ci].dptr);
                    memset(&d->chunks[ci], 0, sizeof(d->chunks[ci]));
                }
                memset(&d->weights[w], 0, sizeof(d->weights[w]));
            } else {
                ++rem;
            }
        }
    }
    d->n_quarantined_slots.store(rem, std::memory_order_release);
}

static inline int cuda_resolve_handle_locked(kont_gpu_device_t *d, uint32_t h,
                                             CUdeviceptr *out_dptr, uint64_t *out_rem) {
    if (h == KONT_GPU_BUF_DUMMY) {
        *out_dptr = d->dummy_dptr;
        *out_rem  = 4096ULL;
        return 1;
    }
    uint32_t tag = h & KONT_GPU_BUF_TAG_MASK;
    uint32_t idx = h & KONT_GPU_BUF_IDX_MASK;
    if (tag == KONT_GPU_BUF_WEIGHT) {
        if (idx < d->n_weights && d->weights[idx].state == KONT_SLOT_LIVE) {
            const kont_cuda_wref_t *w = &d->weights[idx];
            if (w->chunk < d->n_chunks && d->chunks[w->chunk].state == KONT_SLOT_LIVE &&
                d->chunks[w->chunk].dptr && w->off <= d->chunks[w->chunk].len) {
                *out_dptr = d->chunks[w->chunk].dptr + w->off;
                *out_rem  = d->chunks[w->chunk].len - w->off;
                return 1;
            }
        }
        return 0;
    }
    if (tag == KONT_GPU_BUF_DEVICE && idx < d->n_bufs &&
        d->bufs[idx].state == KONT_SLOT_LIVE && !d->bufs[idx].is_pinned_host && d->bufs[idx].dptr) {
        *out_dptr = d->bufs[idx].dptr;
        *out_rem  = d->bufs[idx].length;
        return 1;
    }
    return 0;
}

static int cuda_ensure_mmap_locked(kont_gpu_device_t *d, const char *path) {
    for (uint32_t i = 0u; i < d->n_mmaps; ++i) {
        if (d->mmaps[i].path && strcmp(d->mmaps[i].path, path) == 0) return (int)i;
    }
    int fd = open(path, O_RDONLY);
    if (fd < 0) return -1;
    struct stat st;
    if (fstat(fd, &st) != 0 || st.st_size <= 0) { close(fd); return -1; }
    void *base = mmap(NULL, (size_t)st.st_size, PROT_READ, MAP_SHARED, fd, 0);
    close(fd);
    if (base == MAP_FAILED) return -1;
    if (!cuda_grow_array(&d->mmaps, &d->cap_mmaps, d->n_mmaps + 1u, KONT_INIT_MMAP_CAP)) {
        munmap(base, (size_t)st.st_size);
        return -1;
    }
    char *pdup = strdup(path);
    if (!pdup) { munmap(base, (size_t)st.st_size); return -1; }
    uint32_t id = d->n_mmaps++;
    d->mmaps[id].path       = pdup;
    d->mmaps[id].mmap_base  = base;
    d->mmaps[id].mmap_len   = (uint64_t)st.st_size;
    d->mmaps[id].chunk_base = 0u;
    d->mmaps[id].n_chunks   = 0u;
    return (int)id;
}

extern "C" int32_t kont_gpu_dev_alloc_buf(kont_gpu_device_t *d, uint64_t n_bytes, uint32_t storage_kind) {
    if (!cuda_bind_ctx(d)) return -1;
    if (n_bytes == 0ULL) {
        uint32_t bid = storage_kind;
        cuda_drain_quarantined_locked(d);
        if (bid >= d->n_bufs || d->bufs[bid].state != KONT_SLOT_LIVE) return -1;
        if (d->n_active_tickets.load(std::memory_order_acquire) > 0u) {
            d->bufs[bid].state        = KONT_SLOT_QUARANTINED;
            d->bufs[bid].retire_epoch = d->submit_epoch.load(std::memory_order_acquire);
            d->n_quarantined_slots.fetch_add(1u, std::memory_order_release);
        } else {
            if (d->bufs[bid].is_pinned_host && d->bufs[bid].host_ptr && d->api.cuMemFreeHost) {
                d->api.cuMemFreeHost(d->bufs[bid].host_ptr);
            } else if (d->bufs[bid].dptr) {
                d->api.cuMemFree(d->bufs[bid].dptr);
            }
            memset(&d->bufs[bid], 0, sizeof(d->bufs[bid]));
        }
        return 0;
    }
    CUdeviceptr dptr = 0ULL;
    void *hptr = NULL;
    uint8_t is_pin = (storage_kind == KONT_STORAGE_PINNED_HOST) ? 1u : 0u;
    if (is_pin) {
        if (!d->api.cuMemHostAlloc ||
            d->api.cuMemHostAlloc(&hptr, (size_t)n_bytes, 0u) != KONT_CUDA_SUCCESS || !hptr) return -1;
    } else {
        if (d->api.cuMemAlloc(&dptr, (size_t)n_bytes) != KONT_CUDA_SUCCESS || !dptr) return -1;
        if (storage_kind == 0u) {
            d->api.cuMemsetD8Async(dptr, 0, (size_t)n_bytes, d->stream);
            d->api.cuStreamSynchronize(d->stream);
        }
    }
    cuda_drain_quarantined_locked(d);
    int32_t reuse_id = -1;
    for (uint32_t i = 0u; i < d->n_bufs; ++i) {
        if (d->bufs[i].state == KONT_SLOT_FREE) { reuse_id = (int32_t)i; break; }
    }
    uint32_t id = 0u;
    if (reuse_id >= 0) {
        id = (uint32_t)reuse_id;
    } else {
        if (!cuda_grow_array(&d->bufs, &d->cap_bufs, d->n_bufs + 1u, KONT_INIT_BUF_CAP)) {
            if (is_pin && d->api.cuMemFreeHost) d->api.cuMemFreeHost(hptr);
            else if (dptr) d->api.cuMemFree(dptr);
            return -1;
        }
        id = d->n_bufs++;
    }
    d->bufs[id].dptr           = dptr;
    d->bufs[id].host_ptr       = hptr;
    d->bufs[id].length         = n_bytes;
    d->bufs[id].state          = KONT_SLOT_LIVE;
    d->bufs[id].is_pinned_host = is_pin;
    d->bufs[id].retire_epoch   = 0ULL;
    return (int32_t)id;
}

extern "C" int32_t kont_gpu_dev_bind_file_range(kont_gpu_device_t *d, const char *file_path,
                                                uint64_t byte_off, uint64_t byte_len) {
    if (!cuda_bind_ctx(d) || byte_len == 0ULL) return -1;
    const uint64_t advise_flag    = (1ULL << 63);
    const uint64_t dedicated_flag = (1ULL << 62);
    const uint64_t unbind_flag    = (1ULL << 61);
    const uint64_t mmap_only_flag = (1ULL << 60);
    const uint64_t gpu_addr_flag  = (1ULL << 59);
    const uint64_t dontneed_flag  = (1ULL << 58);
    const uint64_t wake_fd_flag   = (1ULL << 57);
    const uint64_t l2_pin_flag    = (1ULL << 56);
    const uint64_t copy_sync_flag = (1ULL << 55);

    if ((byte_len & copy_sync_flag) != 0ULL) {
        if ((byte_len & 1ULL) != 0ULL && d->copy_done_event && d->api.cuStreamWaitEvent) {
            if (d->api.cuStreamWaitEvent(d->stream, d->copy_done_event, 0u) != KONT_CUDA_SUCCESS) return -4;
        }
        if ((byte_len & 2ULL) != 0ULL && d->copy_stream) {
            if (d->api.cuStreamSynchronize(d->copy_stream) != KONT_CUDA_SUCCESS) return -4;
        }
        return 0;
    }
    if ((byte_len & l2_pin_flag) != 0ULL) {
        if (!d->api.cuStreamSetAttribute) return 0;
        uint64_t win_bytes = byte_len & ~l2_pin_flag;
        kont_cu_stream_attr_val_t aval;
        memset(&aval, 0, sizeof(aval));
        if (win_bytes == 0ULL) {
            aval.accessPolicyWindow.hitProp  = KONT_CU_ACCESS_PROPERTY_NORMAL;
            aval.accessPolicyWindow.missProp = KONT_CU_ACCESS_PROPERTY_NORMAL;
        } else {
            uint32_t hdl      = (uint32_t)(byte_off >> 32);
            uint32_t hit_pm   = (uint32_t)(byte_off & 0xFFFFFFFFULL);
            if (hit_pm > 1000u) hit_pm = 1000u;
            CUdeviceptr bp = 0ULL; uint64_t brem = 0ULL;
            int ok = cuda_resolve_handle_locked(d, hdl, &bp, &brem);
            if (!ok || !bp) return -3;
            uint64_t cap = (d->max_persisting_l2_bytes > 0u)
                ? (uint64_t)d->max_persisting_l2_bytes : (uint64_t)d->hw_caps.l2_cache_bytes;
            if (win_bytes > brem) win_bytes = brem;
            if (cap > 0ULL && win_bytes > cap) win_bytes = cap;
            aval.accessPolicyWindow.base_ptr  = (void *)(uintptr_t)bp;
            aval.accessPolicyWindow.num_bytes = (size_t)win_bytes;
            aval.accessPolicyWindow.hitRatio  = (float)hit_pm / 1000.0f;
            aval.accessPolicyWindow.hitProp   = KONT_CU_ACCESS_PROPERTY_PERSISTING;
            aval.accessPolicyWindow.missProp  = KONT_CU_ACCESS_PROPERTY_NORMAL;
        }
        return (d->api.cuStreamSetAttribute(d->stream, KONT_CU_STREAM_ATTR_ACCESS_POLICY_WINDOW, &aval) == KONT_CUDA_SUCCESS) ? 0 : -4;
    }

    if ((byte_len & wake_fd_flag) != 0ULL) {
        if (!d->poll_state) return -1;
        uint32_t raw_fd = (uint32_t)(byte_off & 0xFFFFFFFFULL);
        int next_fd = (raw_fd == 0xFFFFFFFFu) ? -1 : (int)raw_fd;
        int prev_fd = d->poll_state->wake_write_fd.exchange(next_fd, std::memory_order_acq_rel);
        if (next_fd < 0 && prev_fd >= 0 && (byte_len & 2ULL) != 0ULL) close(prev_fd);
        return 0;
    }
    if ((byte_len & gpu_addr_flag) != 0ULL) {
        uint32_t dst_bid  = (uint32_t)(byte_off >> 32);
        uint32_t slot_idx = (uint32_t)(byte_off & 0xFFFFFFFFULL);
        uint32_t src_hdl  = (uint32_t)(byte_len & 0xFFFFFFFFULL);
        if (dst_bid >= d->n_bufs || d->bufs[dst_bid].state != KONT_SLOT_LIVE ||
            ((uint64_t)slot_idx + 1ULL) * 8ULL > d->bufs[dst_bid].length) return -1;
        uint64_t gaddr = 0ULL;
        if (src_hdl != KONT_GPU_BUF_DUMMY) {
            CUdeviceptr sp = 0ULL; uint64_t sr = 0ULL;
            if (!cuda_resolve_handle_locked(d, src_hdl, &sp, &sr)) return -3;
            gaddr = (uint64_t)sp;
        }
        CUdeviceptr dst_ptr = d->bufs[dst_bid].dptr + (uint64_t)slot_idx * 8ULL;
        return (d->api.cuMemcpyHtoDAsync(dst_ptr, &gaddr, 8u, d->stream) == KONT_CUDA_SUCCESS &&
                d->api.cuStreamSynchronize(d->stream) == KONT_CUDA_SUCCESS) ? 0 : -4;
    }
    if ((byte_len & unbind_flag) != 0ULL) {
        uint32_t wid = (uint32_t)byte_off;
        cuda_drain_quarantined_locked(d);
        if (wid >= d->n_weights || d->weights[wid].state != KONT_SLOT_LIVE) return -1;
        uint32_t ci = d->weights[wid].chunk;
        if (d->n_active_tickets.load(std::memory_order_acquire) > 0u) {
            d->weights[wid].state        = KONT_SLOT_QUARANTINED;
            d->weights[wid].retire_epoch = d->submit_epoch.load(std::memory_order_acquire);
            if (ci < d->n_chunks && d->chunks[ci].dedicated) d->chunks[ci].state = KONT_SLOT_QUARANTINED;
            d->n_quarantined_slots.fetch_add(1u, std::memory_order_release);
        } else {
            if (ci < d->n_chunks && d->chunks[ci].dedicated) {
                if (d->chunks[ci].dptr) d->api.cuMemFree(d->chunks[ci].dptr);
                memset(&d->chunks[ci], 0, sizeof(d->chunks[ci]));
            }
            memset(&d->weights[wid], 0, sizeof(d->weights[wid]));
        }
        return 0;
    }
    if (!file_path || !file_path[0]) return -1;
    if ((byte_len & mmap_only_flag) != 0ULL) {
        int ri = cuda_ensure_mmap_locked(d, file_path);
        return (ri >= 0) ? (int32_t)ri : -2;
    }
    if ((byte_len & advise_flag) != 0ULL) {
        int is_dn = ((byte_len & dontneed_flag) != 0ULL) ? 1 : 0;
        uint64_t al = byte_len & ~(advise_flag | dontneed_flag);
        const uint8_t *mbase = NULL; uint64_t mlen = 0ULL;
        for (uint32_t i = 0u; i < d->n_mmaps; ++i) {
            if (d->mmaps[i].path && strcmp(d->mmaps[i].path, file_path) == 0) {
                mbase = (const uint8_t *)d->mmaps[i].mmap_base; mlen = d->mmaps[i].mmap_len; break;
            }
        }
        if (!mbase || al == 0ULL || byte_off > mlen || al > mlen - byte_off) return -2;
        size_t ps = (size_t)sysconf(_SC_PAGESIZE);
        uint64_t pm = ~(uint64_t)(ps - 1u);
        uint64_t a0 = is_dn ? ((byte_off + ps - 1u) & pm) : (byte_off & pm);
        uint64_t a1 = is_dn ? ((byte_off + al) & pm) : (((byte_off + al) + ps - 1u) & pm);
        if (a1 > mlen) a1 = mlen;
        if (a1 > a0) (void)madvise((void *)(mbase + a0), (size_t)(a1 - a0), is_dn ? MADV_DONTNEED : MADV_WILLNEED);
        return 0;
    }

    int is_ded = ((byte_len & dedicated_flag) != 0ULL) ? 1 : 0;
    uint64_t real_len = is_ded ? (byte_len & ~dedicated_flag) : byte_len;
    if (real_len == 0ULL) return -1;

    cuda_drain_quarantined_locked(d);
    int ri = cuda_ensure_mmap_locked(d, file_path);
    if (ri < 0) return -2;
    const kont_cuda_mmap_reg_t *reg = &d->mmaps[ri];
    if (byte_off > reg->mmap_len || real_len > reg->mmap_len - byte_off) return -3;
    uint64_t c_start = byte_off, c_len = real_len;
    if (!is_ded && real_len <= KONT_MMAP_CHUNK_CAP) {
        c_start = (byte_off / KONT_MMAP_CHUNK_CAP) * KONT_MMAP_CHUNK_CAP;
        if (byte_off + real_len <= c_start + KONT_MMAP_CHUNK_CAP) {
            c_len = (c_start + KONT_MMAP_CHUNK_CAP <= reg->mmap_len)
                ? KONT_MMAP_CHUNK_CAP : (reg->mmap_len - c_start);
        } else {
            c_start = byte_off;
            c_len   = real_len;
        }
    }
    int32_t hit_ci = -1;
    for (uint32_t ci = 0u; ci < d->n_chunks; ++ci) {
        if (d->chunks[ci].state == KONT_SLOT_LIVE &&
            d->chunks[ci].mmap_idx == (uint32_t)ri &&
            d->chunks[ci].dedicated == (uint8_t)is_ded &&
            byte_off >= d->chunks[ci].start &&
            byte_off + real_len <= d->chunks[ci].start + d->chunks[ci].len) {
            hit_ci = (int32_t)ci;
            break;
        }
    }
    if (hit_ci >= 0) {
        uint64_t rel = byte_off - d->chunks[hit_ci].start;
        for (uint32_t w = 0u; w < d->n_weights; ++w) {
            if (d->weights[w].state == KONT_SLOT_LIVE &&
                d->weights[w].chunk == (uint32_t)hit_ci &&
                d->weights[w].off == rel && d->weights[w].n_bytes == real_len) {
                return (int32_t)w;
            }
        }
    }
    CUdeviceptr cdptr = 0ULL;
    if (hit_ci < 0) {
        if (d->api.cuMemAlloc(&cdptr, (size_t)c_len) != KONT_CUDA_SUCCESS || !cdptr) return -4;
        if (d->api.cuMemcpyHtoDAsync(cdptr, (const uint8_t *)reg->mmap_base + c_start, (size_t)c_len, d->stream) != KONT_CUDA_SUCCESS ||
            d->api.cuStreamSynchronize(d->stream) != KONT_CUDA_SUCCESS) {
            d->api.cuMemFree(cdptr);
            return -4;
        }
        int32_t rc = -1;
        for (uint32_t i = 0u; i < d->n_chunks; ++i) if (d->chunks[i].state == KONT_SLOT_FREE) { rc = (int32_t)i; break; }
        if (rc < 0 && !cuda_grow_array(&d->chunks, &d->cap_chunks, d->n_chunks + 1u, KONT_INIT_CHUNK_CAP)) {
            d->api.cuMemFree(cdptr);
            return -1;
        }
        uint32_t ci = (rc >= 0) ? (uint32_t)rc : d->n_chunks++;
        d->chunks[ci].dptr      = cdptr;
        d->chunks[ci].start     = c_start;
        d->chunks[ci].len       = c_len;
        d->chunks[ci].mmap_idx  = (uint32_t)ri;
        d->chunks[ci].state     = KONT_SLOT_LIVE;
        d->chunks[ci].dedicated = (uint8_t)is_ded;
        hit_ci = (int32_t)ci;
    }
    int32_t rw = -1;
    for (uint32_t w = 0u; w < d->n_weights; ++w) if (d->weights[w].state == KONT_SLOT_FREE) { rw = (int32_t)w; break; }
    if (rw < 0 && !cuda_grow_array(&d->weights, &d->cap_weights, d->n_weights + 1u, KONT_INIT_WEIGHT_CAP)) return -1;
    uint32_t wid = (rw >= 0) ? (uint32_t)rw : d->n_weights++;
    d->weights[wid].chunk        = (uint32_t)hit_ci;
    d->weights[wid].off          = byte_off - d->chunks[hit_ci].start;
    d->weights[wid].n_bytes      = real_len;
    d->weights[wid].state        = KONT_SLOT_LIVE;
    d->weights[wid].retire_epoch = 0ULL;
    return (int32_t)wid;
}

extern "C" int32_t kont_gpu_dev_write_buf(kont_gpu_device_t *d, uint32_t buf_id,
                                          uint64_t off, const void *src, uint64_t nb) {
    if (!cuda_bind_ctx(d) || !src) return -1;
    if (buf_id >= d->n_bufs || d->bufs[buf_id].state != KONT_SLOT_LIVE) return -1;
    uint64_t blen = d->bufs[buf_id].length; CUdeviceptr dptr = d->bufs[buf_id].dptr;
    if (off > blen || nb > blen - off) return -2;
    if (nb == 0ULL) return 0;
    return (d->api.cuMemcpyHtoDAsync(dptr + off, src, (size_t)nb, d->stream) == KONT_CUDA_SUCCESS &&
            d->api.cuStreamSynchronize(d->stream) == KONT_CUDA_SUCCESS) ? 0 : -3;
}

extern "C" int32_t kont_gpu_dev_read_buf(kont_gpu_device_t *d, uint32_t buf_id,
                                         uint64_t off, void *dst, uint64_t nb) {
    if (!cuda_bind_ctx(d) || !dst) return -1;
    if (buf_id == KONT_CUDA_CAPS_BUF_SENTINEL) {
        if (off > sizeof(kont_cuda_hw_caps_t) || nb > sizeof(kont_cuda_hw_caps_t) - off) return -2;
        kont_cuda_hw_caps_t snap = d->hw_caps;
        snap.nvrtc_compiles = d->nvrtc_compiles_atomic.load(std::memory_order_acquire);
        snap.ptx_cache_hits = d->ptx_cache_hits_atomic.load(std::memory_order_acquire);
        snap.tape_submits   = d->tape_submits_atomic.load(std::memory_order_acquire);
        memcpy(dst, (const uint8_t *)&snap + off, (size_t)nb);
        return 0;
    }
    if (buf_id >= d->n_bufs || d->bufs[buf_id].state != KONT_SLOT_LIVE) return -1;
    uint64_t blen = d->bufs[buf_id].length; CUdeviceptr dptr = d->bufs[buf_id].dptr;
    if (off > blen || nb > blen - off) return -2;
    if (nb == 0ULL) return 0;
    return (d->api.cuMemcpyDtoHAsync(dst, dptr + off, (size_t)nb, d->stream) == KONT_CUDA_SUCCESS &&
            d->api.cuStreamSynchronize(d->stream) == KONT_CUDA_SUCCESS) ? 0 : -3;
}

extern "C" int32_t kont_gpu_dev_load_library(kont_gpu_device_t *d, uint32_t lib_slot,
                                             const char *shader_src, int32_t fast_math) {
    if (!cuda_bind_ctx(d) || !shader_src || lib_slot >= KONT_GPU_MAX_LIB_SLOTS) return -1;
    std::vector<kont_cuda_kern_sig_t> sigs;
    std::string wrapped = cuda_prepare_and_index_source(shader_src, sigs);
    CUmodule mod = cuda_compile_or_load_ptx(d, wrapped, fast_math, 0, 0u, 0, 0u);
    if (!mod) {
        for (auto &s : sigs) free(s.name);
        return -3;
    }
    char *raw_dup = strdup(wrapped.c_str());
    kont_cuda_kern_sig_t *sig_arr = NULL;
    if (!sigs.empty()) {
        sig_arr = (kont_cuda_kern_sig_t *)calloc(sigs.size(), sizeof(kont_cuda_kern_sig_t));
        if (sig_arr) memcpy(sig_arr, sigs.data(), sigs.size() * sizeof(kont_cuda_kern_sig_t));
    }
    uint32_t next_gen = d->libs[lib_slot].gen + 1u;
    cuda_free_lib_slot(d, &d->libs[lib_slot]);
    d->libs[lib_slot].mod       = mod;
    d->libs[lib_slot].raw_src   = raw_dup;
    d->libs[lib_slot].fast_math = fast_math;
    d->libs[lib_slot].gen       = next_gen;
    d->libs[lib_slot].sigs      = sig_arr;
    d->libs[lib_slot].n_sigs    = sig_arr ? (uint32_t)sigs.size() : 0u;
    return 0;
}

extern "C" int32_t kont_gpu_dev_resolve_pso(kont_gpu_device_t *d, uint32_t lib_slot,
                                            const char *fn_name,
                                            int32_t has_c0, uint32_t c0,
                                            int32_t has_c1, uint32_t c1) {
    if (!cuda_bind_ctx(d) || !fn_name || lib_slot >= KONT_GPU_MAX_LIB_SLOTS) return -1;
    CUmodule mod = d->libs[lib_slot].mod;
    uint32_t lgen = d->libs[lib_slot].gen;
    if (!mod) return -1;
    for (uint32_t i = 0u; i < d->n_psos; ++i) {
        const kont_cuda_pso_t *p = &d->psos[i];
        if (p->lib_slot == lib_slot && p->lib_gen == lgen &&
            p->has_c0 == has_c0 && (!has_c0 || p->c0 == c0) &&
            p->has_c1 == has_c1 && (!has_c1 || p->c1 == c1) &&
            p->fn_name && strcmp(p->fn_name, fn_name) == 0 && p->fn) {
            return (int32_t)i;
        }
    }
    uint32_t ptr_mask = 0u, pcnt = 0u;
    for (uint32_t s = 0u; s < d->libs[lib_slot].n_sigs; ++s) {
        if (strcmp(d->libs[lib_slot].sigs[s].name, fn_name) == 0) {
            ptr_mask = d->libs[lib_slot].sigs[s].ptr_param_mask;
            pcnt     = d->libs[lib_slot].sigs[s].param_count;
            break;
        }
    }
    std::string spec_src = (has_c0 || has_c1) && d->libs[lib_slot].raw_src
        ? std::string(d->libs[lib_slot].raw_src) : std::string();
    int32_t fm = d->libs[lib_slot].fast_math;

    CUmodule spec_mod = NULL;
    if (has_c0 || has_c1) {
        spec_mod = cuda_compile_or_load_ptx(d, spec_src, fm, has_c0, c0, has_c1, c1);
        if (!spec_mod) return -3;
        mod = spec_mod;
    }
    CUfunction fn = NULL;
    if (d->api.cuModuleGetFunction(&fn, mod, fn_name) != KONT_CUDA_SUCCESS || !fn) {
        if (spec_mod) d->api.cuModuleUnload(spec_mod);
        return -3;
    }
    if (d->api.cuFuncSetAttribute && d->hw_caps.max_smem_per_block_optin > 49152u) {
        (void)d->api.cuFuncSetAttribute(
            fn, KONT_CU_FUNC_ATTR_MAX_DYNAMIC_SHARED_BYTES,
            (int)d->hw_caps.max_smem_per_block_optin);
    }
    if (!cuda_grow_array(&d->psos, &d->cap_psos, d->n_psos + 1u, KONT_INIT_PSO_CAP)) {
        if (spec_mod) d->api.cuModuleUnload(spec_mod);
        return -1;
    }
    char *fdup = strdup(fn_name);
    if (!fdup) {
        if (spec_mod) d->api.cuModuleUnload(spec_mod);
        return -1;
    }
    uint32_t id = d->n_psos++;
    d->psos[id].fn             = fn;
    d->psos[id].owned_spec_mod = spec_mod;
    d->psos[id].lib_slot       = lib_slot;
    d->psos[id].lib_gen        = lgen;
    d->psos[id].has_c0         = has_c0;
    d->psos[id].c0             = c0;
    d->psos[id].has_c1         = has_c1;
    d->psos[id].c1             = c1;
    d->psos[id].ptr_param_mask = ptr_mask;
    d->psos[id].param_count    = pcnt;
    d->psos[id].fn_name        = fdup;
    return (int32_t)id;
}
