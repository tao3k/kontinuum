/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Modular Zero-Graph Blind NVIDIA CUDA Driver & NVRTC Actuator
 * (`csrc/backends/cuda/cuda_device_actuator.cc`, ADR-0207, `policy_bits == 0`).
 *
 * Replays packed 256-byte `kont_gpu_dispatch_t` tapes onto a single non-blocking
 * CUDA stream (`1-CB` equivalent, `0` inter-layer host bounces) with wait-free
 * C11 atomic ticket polling and `cuLaunchHostFunc` green-thread wake-pipe notify.
 */
#if defined(__linux__)

#include "cuda_nvrtc_and_buffers.h"

static void cuda_host_wake_cb(void *ud) {
    kont_cuda_wake_cb_arg_t *arg = (kont_cuda_wake_cb_arg_t *)ud;
    if (!arg || !arg->ps) return;
    kont_cuda_poll_state_t *ps = arg->ps;
    uint32_t slot = arg->slot;
    if (slot < KONT_WAITFREE_TICKET_SLOTS &&
        ps->gen[slot].load(std::memory_order_acquire) == arg->expected_gen) {
        uint8_t exp = KONT_TICKET_POLL_PENDING;
        ps->state[slot].compare_exchange_strong(
            exp, KONT_TICKET_POLL_DONE_OK,
            std::memory_order_release, std::memory_order_relaxed);
        cuda_poll_notify_wake(ps);
    }
    if (ps->refs.fetch_sub(1u, std::memory_order_acq_rel) == 1u) {
        delete ps;
    }
    delete arg;
}

static inline void cuda_poll_retire_slot(kont_gpu_device_t *d, uint32_t slot) {
    if (d->poll_state && slot < KONT_WAITFREE_TICKET_SLOTS) {
        d->poll_state->gen[slot].fetch_add(1u, std::memory_order_acq_rel);
        d->poll_state->state[slot].store(KONT_TICKET_POLL_INVALID, std::memory_order_release);
    }
}

static int cuda_grow_tickets_locked(kont_gpu_device_t *d, uint32_t need) {
    if (need <= d->cap_tickets) return 1;
    uint32_t old_cap = d->cap_tickets;
    uint32_t ncap = (old_cap == 0u) ? KONT_INIT_TICKET_CAP : (old_cap * 2u);
    while (ncap < need) ncap *= 2u;
    CUevent *ev = (CUevent *)realloc(d->ticket_events, (size_t)ncap * sizeof(CUevent));
    uint8_t *ac = (uint8_t *)realloc(d->ticket_active, (size_t)ncap * sizeof(uint8_t));
    uint64_t *ep = (uint64_t *)realloc(d->ticket_epochs, (size_t)ncap * sizeof(uint64_t));
    if (!ev || !ac || !ep) return 0;
    memset(ev + old_cap, 0, (size_t)(ncap - old_cap) * sizeof(CUevent));
    memset(ac + old_cap, 0, (size_t)(ncap - old_cap) * sizeof(uint8_t));
    memset(ep + old_cap, 0, (size_t)(ncap - old_cap) * sizeof(uint64_t));
    d->ticket_events    = ev;
    d->ticket_active    = ac;
    d->ticket_epochs    = ep;
    d->cap_tickets      = ncap;
    return 1;
}

extern "C" kont_gpu_device_t *kont_gpu_dev_create(void) {
    kont_cuda_api_t api;
    if (!cuda_load_dynamic_api(&api)) return NULL;
    if (api.cuInit(0u) != KONT_CUDA_SUCCESS) {
        dlclose(api.nvrtc_dl); dlclose(api.cuda_dl);
        return NULL;
    }
    int dev_cnt = 0;
    if (api.cuDeviceGetCount(&dev_cnt) != KONT_CUDA_SUCCESS || dev_cnt <= 0) {
        dlclose(api.nvrtc_dl); dlclose(api.cuda_dl);
        return NULL;
    }
    int ord = 0;
    const char *ord_env = getenv("KONTINUUM_CUDA_DEVICE");
    if (ord_env && ord_env[0]) {
        int cand = atoi(ord_env);
        if (cand >= 0 && cand < dev_cnt) ord = cand;
    }
    CUdevice cu_dev = 0;
    CUcontext ctx = NULL;
    if (api.cuDeviceGet(&cu_dev, ord) != KONT_CUDA_SUCCESS ||
        api.cuDevicePrimaryCtxRetain(&ctx, cu_dev) != KONT_CUDA_SUCCESS || !ctx ||
        api.cuCtxSetCurrent(ctx) != KONT_CUDA_SUCCESS) {
        if (ctx) api.cuDevicePrimaryCtxRelease(cu_dev);
        dlclose(api.nvrtc_dl); dlclose(api.cuda_dl);
        return NULL;
    }

    kont_gpu_device_t *d = new (std::nothrow) kont_gpu_device();
    if (!d) {
        api.cuDevicePrimaryCtxRelease(cu_dev);
        dlclose(api.nvrtc_dl); dlclose(api.cuda_dl);
        return NULL;
    }
    memset((void *)&d->api, 0, sizeof(d->api));
    d->api    = api;
    d->cu_dev = cu_dev;
    d->ctx    = ctx;
    d->stream = NULL;
    d->copy_stream = NULL;
    d->copy_done_event = NULL;
    d->max_persisting_l2_bytes = 0u;
    memset(d->graphs, 0, sizeof(d->graphs));
    d->dummy_dptr = 0ULL;
    d->imm_ring_dptr = 0ULL;
    d->imm_ring_cursor = 0u;
    d->mmaps = NULL; d->n_mmaps = 0u; d->cap_mmaps = 0u;
    d->chunks = NULL; d->n_chunks = 0u; d->cap_chunks = 0u;
    d->bufs = NULL; d->n_bufs = 0u; d->cap_bufs = 0u;
    d->weights = NULL; d->n_weights = 0u; d->cap_weights = 0u;
    memset(d->libs, 0, sizeof(d->libs));
    d->psos = NULL; d->n_psos = 0u; d->cap_psos = 0u;
    d->ticket_events = NULL; d->ticket_active = NULL; d->ticket_epochs = NULL;
    d->cap_tickets = 0u; d->ticket_next = 0u;
    d->completed_epoch = 0ULL;
    d->nvrtc_compiles_atomic.store(0u, std::memory_order_relaxed);
    d->ptx_cache_hits_atomic.store(0u, std::memory_order_relaxed);
    d->tape_submits_atomic.store(0u, std::memory_order_relaxed);
    d->n_active_tickets.store(0u, std::memory_order_relaxed);
    d->n_quarantined_slots.store(0u, std::memory_order_relaxed);
    d->submit_epoch.store(0ULL, std::memory_order_relaxed);

    d->poll_state = new (std::nothrow) kont_cuda_poll_state_t();
    if (d->poll_state) {
        d->poll_state->refs.store(1u, std::memory_order_relaxed);
        d->poll_state->wake_write_fd.store(-1, std::memory_order_relaxed);
        for (uint32_t i = 0u; i < KONT_WAITFREE_TICKET_SLOTS; ++i) {
            d->poll_state->state[i].store(KONT_TICKET_POLL_INVALID, std::memory_order_relaxed);
            d->poll_state->gen[i].store(1u, std::memory_order_relaxed);
        }
    }

    if (d->api.cuStreamCreate(&d->stream, 0u) != KONT_CUDA_SUCCESS ||
        d->api.cuStreamCreate(&d->copy_stream, KONT_CU_STREAM_NON_BLOCKING) != KONT_CUDA_SUCCESS ||
        d->api.cuEventCreate(&d->copy_done_event, KONT_CU_EVENT_DISABLE_TIMING) != KONT_CUDA_SUCCESS ||
        d->api.cuMemAlloc(&d->dummy_dptr, 4096u) != KONT_CUDA_SUCCESS ||
        d->api.cuMemAlloc(&d->imm_ring_dptr, KONT_IMM_RING_BYTES) != KONT_CUDA_SUCCESS ||
        !d->poll_state || !cuda_grow_tickets_locked(d, KONT_INIT_TICKET_CAP)) {
        kont_gpu_dev_close(d);
        return NULL;
    }
    d->api.cuMemsetD8Async(d->dummy_dptr, 0, 4096u, d->stream);
    d->api.cuStreamSynchronize(d->stream);
    d->api.cuDeviceGetName(d->dev_name, (int)sizeof(d->dev_name), cu_dev);

    /* Zero-hardcoding live physical silicon register interrogation. */
    auto qattr = [&](int attr) -> uint32_t {
        int v = 0;
        return (d->api.cuDeviceGetAttribute(&v, attr, cu_dev) == KONT_CUDA_SUCCESS && v > 0)
            ? (uint32_t)v : 0u;
    };
    int drv_ver = 0;
    d->api.cuDriverGetVersion(&drv_ver);
    size_t free_b = 0u, total_b = 0u;
    d->api.cuMemGetInfo(&free_b, &total_b);
    uint32_t smem_blk   = qattr(KONT_CU_ATTR_MAX_SMEM_PER_BLOCK);
    uint32_t smem_optin = qattr(KONT_CU_ATTR_MAX_SMEM_PER_BLOCK_OPTIN);
    uint32_t cc_maj     = qattr(KONT_CU_ATTR_COMPUTE_CAPABILITY_MAJOR);
    uint32_t cc_min     = qattr(KONT_CU_ATTR_COMPUTE_CAPABILITY_MINOR);
    d->target_arch = cuda_resolve_target_arch(&d->api, (int)cc_maj, (int)cc_min);

    memset(&d->hw_caps, 0, sizeof(d->hw_caps));
    d->hw_caps.magic                    = KONT_CUDA_CAPS_MAGIC;
    d->hw_caps.cc_major                 = cc_maj;
    d->hw_caps.cc_minor                 = cc_min;
    d->hw_caps.sm_count                 = qattr(KONT_CU_ATTR_MULTIPROCESSOR_COUNT);
    d->hw_caps.max_smem_per_block_optin = (smem_optin >= smem_blk) ? smem_optin : smem_blk;
    d->hw_caps.max_smem_per_sm          = qattr(KONT_CU_ATTR_MAX_SMEM_PER_MP);
    d->hw_caps.l2_cache_bytes           = qattr(KONT_CU_ATTR_L2_CACHE_SIZE);
    d->hw_caps.warp_size                = qattr(KONT_CU_ATTR_WARP_SIZE);
    d->hw_caps.vram_mib                 = (uint32_t)(total_b >> 20);
    d->hw_caps.mem_bus_width_bits       = qattr(KONT_CU_ATTR_GLOBAL_MEMORY_BUS_WIDTH);
    d->hw_caps.mem_clock_khz            = qattr(KONT_CU_ATTR_MEMORY_CLOCK_RATE_KHZ);
    d->hw_caps.sm_clock_khz             = qattr(KONT_CU_ATTR_CLOCK_RATE_KHZ);
    d->hw_caps.driver_version           = (drv_ver > 0) ? (uint32_t)drv_ver : 0u;
    d->max_persisting_l2_bytes          = qattr(KONT_CU_ATTR_MAX_PERSISTING_L2_CACHE_SIZE);
    if (d->max_persisting_l2_bytes > 0u && d->api.cuCtxSetLimit) {
        (void)d->api.cuCtxSetLimit(KONT_CU_LIMIT_PERSISTING_L2_CACHE_SIZE,
                                   (size_t)d->max_persisting_l2_bytes);
    }
    return d;
}

extern "C" void kont_gpu_dev_close(kont_gpu_device_t *d) {
    if (!d) return;
    cuda_bind_ctx(d);
    if (d->poll_state) {
        d->poll_state->wake_write_fd.store(-1, std::memory_order_release);
    }
    kont_gpu_dev_release_tickets(d);
    if (d->stream && d->api.cuStreamSynchronize) d->api.cuStreamSynchronize(d->stream);

    for (uint32_t i = 0u; i < d->n_psos; ++i) {
        if (d->psos[i].owned_spec_mod) d->api.cuModuleUnload(d->psos[i].owned_spec_mod);
        free(d->psos[i].fn_name);
    }
    free(d->psos);
    for (uint32_t i = 0u; i < KONT_GPU_MAX_LIB_SLOTS; ++i) {
        cuda_free_lib_slot(d, &d->libs[i]);
    }
    for (uint32_t i = 0u; i < d->n_chunks; ++i) {
        if (d->chunks[i].dptr) d->api.cuMemFree(d->chunks[i].dptr);
    }
    free(d->chunks);
    for (uint32_t i = 0u; i < d->n_mmaps; ++i) {
        if (d->mmaps[i].mmap_base && d->mmaps[i].mmap_len > 0ULL) {
            munmap(d->mmaps[i].mmap_base, (size_t)d->mmaps[i].mmap_len);
        }
        free(d->mmaps[i].path);
    }
    free(d->mmaps);
    for (uint32_t i = 0u; i < d->n_bufs; ++i) {
        if (d->bufs[i].is_pinned_host && d->bufs[i].host_ptr && d->api.cuMemFreeHost) {
            d->api.cuMemFreeHost(d->bufs[i].host_ptr);
        } else if (d->bufs[i].dptr) {
            d->api.cuMemFree(d->bufs[i].dptr);
        }
    }
    free(d->bufs);
    free(d->weights);
    for (uint32_t i = 0u; i < d->cap_tickets; ++i) {
        if (d->ticket_events[i]) d->api.cuEventDestroy(d->ticket_events[i]);
    }
    free(d->ticket_events); free(d->ticket_active); free(d->ticket_epochs);
    if (d->dummy_dptr) d->api.cuMemFree(d->dummy_dptr);
    if (d->imm_ring_dptr) d->api.cuMemFree(d->imm_ring_dptr);
    for (uint32_t g = 0u; g < KONT_CUDA_MAX_GRAPHS; ++g) {
        if (d->graphs[g] && d->api.cuGraphExecDestroy) d->api.cuGraphExecDestroy(d->graphs[g]);
        d->graphs[g] = NULL;
    }
    if (d->copy_done_event) d->api.cuEventDestroy(d->copy_done_event);
    if (d->copy_stream) d->api.cuStreamDestroy(d->copy_stream);
    if (d->stream) d->api.cuStreamDestroy(d->stream);
    if (d->poll_state) {
        kont_cuda_poll_state_t *ps = d->poll_state;
        d->poll_state = NULL;
        if (ps->refs.fetch_sub(1u, std::memory_order_acq_rel) == 1u) delete ps;
    }
    if (d->ctx && d->api.cuDevicePrimaryCtxRelease) d->api.cuDevicePrimaryCtxRelease(d->cu_dev);
    if (d->api.nvrtc_dl) dlclose(d->api.nvrtc_dl);
    if (d->api.cuda_dl)  dlclose(d->api.cuda_dl);
    delete d;
}

extern "C" int32_t kont_gpu_dev_copy_buf(kont_gpu_device_t *sd, uint32_t sb, uint64_t so,
                                         kont_gpu_device_t *dd, uint32_t db, uint64_t doff,
                                         uint64_t nb) {
    if (!sd || !dd || !cuda_bind_ctx(dd)) return -1;
    if ((sb & 0x80000000u) != 0u) {
        uint32_t evict_cold = ((sb & 0x40000000u) != 0u) ? 1u : 0u;
        uint32_t async_dma  = ((sb & 0x20000000u) != 0u) ? 1u : 0u;
        uint32_t mi = sb & 0x1FFFFFFFu;
        const uint8_t *mbase = (mi < sd->n_mmaps) ? (const uint8_t *)sd->mmaps[mi].mmap_base : NULL;
        uint64_t mlen = (mi < sd->n_mmaps) ? sd->mmaps[mi].mmap_len : 0ULL;
        int dst_live = (db < dd->n_bufs && dd->bufs[db].state == KONT_SLOT_LIVE) ? 1 : 0;
        uint64_t dlen = dst_live ? dd->bufs[db].length : 0ULL;
        if (!mbase || !dst_live) return -2;
        if (so > mlen || nb > mlen - so || doff > dlen || nb > dlen - doff) return -3;
        if (dd->bufs[db].is_pinned_host) {
            if (!dd->bufs[db].host_ptr) return -2;
            if (nb > 0ULL) memcpy((uint8_t *)dd->bufs[db].host_ptr + doff, mbase + so, (size_t)nb);
        } else {
            CUdeviceptr dptr = dd->bufs[db].dptr;
            if (!dptr) return -2;
            CUstream cstr = (async_dma && dd->copy_stream) ? dd->copy_stream : dd->stream;
            if (nb > 0ULL) {
                if (dd->api.cuMemcpyHtoDAsync(dptr + doff, mbase + so, (size_t)nb, cstr) != KONT_CUDA_SUCCESS) return -4;
                if (async_dma && dd->copy_done_event) {
                    dd->api.cuEventRecord(dd->copy_done_event, cstr);
                } else if (dd->api.cuStreamSynchronize(cstr) != KONT_CUDA_SUCCESS) {
                    return -4;
                }
            }
        }
        if (evict_cold && nb > 0ULL) {
            if (!dd->bufs[db].is_pinned_host && async_dma && dd->copy_stream) {
                dd->api.cuStreamSynchronize(dd->copy_stream);
            }
            size_t ps = (size_t)sysconf(_SC_PAGESIZE);
            uint64_t pm = ~(uint64_t)(ps - 1u);
            uint64_t a0 = (so + ps - 1u) & pm, a1 = (so + nb) & pm;
            if (a1 > a0) (void)madvise((void *)(mbase + a0), (size_t)(a1 - a0), MADV_DONTNEED);
        }
        return 0;
    }
    if (sd != dd) return -2;
    uint32_t async_dma = ((sb & 0x20000000u) != 0u) ? 1u : 0u;
    uint32_t sidx = sb & 0x1FFFFFFFu;
    if (sidx >= dd->n_bufs || dd->bufs[sidx].state != KONT_SLOT_LIVE ||
        db >= dd->n_bufs || dd->bufs[db].state != KONT_SLOT_LIVE) return -2;
    uint64_t sl = dd->bufs[sidx].length, dl = dd->bufs[db].length;
    if (so > sl || nb > sl - so || doff > dl || nb > dl - doff) return -3;
    if (dd->bufs[sidx].is_pinned_host && !dd->bufs[db].is_pinned_host) {
        if (!dd->bufs[sidx].host_ptr || !dd->bufs[db].dptr) return -2;
        CUstream cstr = (async_dma && dd->copy_stream) ? dd->copy_stream : dd->stream;
        if (nb > 0ULL) {
            if (dd->api.cuMemcpyHtoDAsync(dd->bufs[db].dptr + doff,
                                          (const uint8_t *)dd->bufs[sidx].host_ptr + so,
                                          (size_t)nb, cstr) != KONT_CUDA_SUCCESS) return -4;
            if (async_dma && dd->copy_done_event) {
                dd->api.cuEventRecord(dd->copy_done_event, cstr);
            } else if (dd->api.cuStreamSynchronize(cstr) != KONT_CUDA_SUCCESS) {
                return -4;
            }
        }
        return 0;
    }
    if (dd->bufs[sidx].is_pinned_host || dd->bufs[db].is_pinned_host) return -2;
    if (nb > 0ULL) {
        if (dd->api.cuMemcpyDtoDAsync(dd->bufs[db].dptr + doff, dd->bufs[sidx].dptr + so, (size_t)nb, dd->stream) != KONT_CUDA_SUCCESS) return -4;
        dd->api.cuStreamSynchronize(dd->stream);
    }
    return 0;
}

extern "C" int32_t kont_gpu_dev_submit_tape(kont_gpu_device_t *d,
                                            const void *tape_bytes,
                                            uint32_t n_dispatches) {
    if (!cuda_bind_ctx(d) || (!tape_bytes && n_dispatches > 0u)) return -1;

    int32_t slot = -1;
    for (uint32_t k = 0u; k < d->cap_tickets; ++k) {
        uint32_t cand = (d->ticket_next + k) % d->cap_tickets;
        if (d->ticket_active[cand] == KONT_TICKET_FREE) {
            slot = (int32_t)cand;
            d->ticket_next = (cand + 1u) % d->cap_tickets;
            break;
        }
    }
    if (slot < 0) {
        uint32_t old_cap = d->cap_tickets;
        if (cuda_grow_tickets_locked(d, old_cap + 1u)) {
            slot = (int32_t)old_cap;
            d->ticket_next = (old_cap + 1u) % d->cap_tickets;
        } else {
            return -6;
        }
    }
    uint64_t cur_ep = d->submit_epoch.load(std::memory_order_relaxed);
    if (n_dispatches == 0u) {
        d->ticket_active[slot] = KONT_TICKET_LIVE;
        d->ticket_epochs[slot] = cur_ep;
        d->n_active_tickets.fetch_add(1u, std::memory_order_release);
        if (d->poll_state && (uint32_t)slot < KONT_WAITFREE_TICKET_SLOTS) {
            d->poll_state->gen[slot].fetch_add(1u, std::memory_order_acq_rel);
            d->poll_state->state[slot].store(KONT_TICKET_POLL_DONE_OK, std::memory_order_release);
        }
        return slot;
    }
    if (!d->ticket_events[slot]) {
        if (d->api.cuEventCreate(&d->ticket_events[slot], KONT_CU_EVENT_DISABLE_TIMING) != KONT_CUDA_SUCCESS) return -7;
    }
    d->ticket_active[slot] = KONT_TICKET_ENCODING;
    d->ticket_epochs[slot] = cur_ep + 1ULL;
    d->n_active_tickets.fetch_add(1u, std::memory_order_release);
    cuda_poll_retire_slot(d, (uint32_t)slot);

    int32_t err = 0;
    const kont_gpu_dispatch_t *ds = (const kont_gpu_dispatch_t *)tape_bytes;
    const uint32_t max_slots = KONT_GPU_DISP_MAX_BUFS + KONT_GPU_DISP_MAX_IMMS;
    uint8_t  gflags = ds[0].flags;
    uint32_t gslot  = ds[0].reserved[1];
    int      capturing_graph = 0;
    int      replayed_graph  = 0;

    if (gslot < KONT_CUDA_MAX_GRAPHS && (gflags & KONT_GPU_FLAG_GRAPH_DESTROY) != 0u) {
        if (d->graphs[gslot] && d->api.cuGraphExecDestroy) d->api.cuGraphExecDestroy(d->graphs[gslot]);
        d->graphs[gslot] = NULL;
    }
    if (gslot < KONT_CUDA_MAX_GRAPHS && (gflags & KONT_GPU_FLAG_GRAPH_REPLAY) != 0u &&
        d->graphs[gslot] != NULL && d->api.cuGraphLaunch) {
        if (d->api.cuGraphLaunch(d->graphs[gslot], d->stream) == KONT_CUDA_SUCCESS) {
            replayed_graph = 1;
        } else {
            err = -11;
        }
    } else if (gslot < KONT_CUDA_MAX_GRAPHS && (gflags & KONT_GPU_FLAG_GRAPH_CAPTURE) != 0u &&
               d->api.cuStreamBeginCapture && d->api.cuStreamEndCapture &&
               d->api.cuGraphInstantiateWithFlags && d->api.cuGraphLaunch &&
               d->api.cuGraphDestroy && d->api.cuGraphExecDestroy) {
        if (d->graphs[gslot]) {
            d->api.cuGraphExecDestroy(d->graphs[gslot]);
            d->graphs[gslot] = NULL;
        }
        if (d->api.cuStreamBeginCapture(d->stream, KONT_CU_STREAM_CAPTURE_MODE_THREAD_LOCAL) == KONT_CUDA_SUCCESS) {
            capturing_graph = 1;
        }
    }

    for (uint32_t i = 0u; !replayed_graph && err == 0 && i < n_dispatches; ++i) {
        const kont_gpu_dispatch_t *c = &ds[i];
        if (c->kind == KONT_GPU_DISP_BARRIER || c->kind == KONT_GPU_DISP_USE_WEIGHTS) {
            continue;
        }
        if (c->kind == KONT_GPU_DISP_BLIT_COPY) {
            CUdeviceptr sb = 0ULL, db = 0ULL; uint64_t srem = 0ULL, drem = 0ULL;
            if (!cuda_resolve_handle_locked(d, c->buf_ids[0], &sb, &srem) ||
                !cuda_resolve_handle_locked(d, c->buf_ids[1], &db, &drem)) {
                err = -9; break;
            }
            uint64_t so = (uint64_t)c->buf_off[0], doff = (uint64_t)c->buf_off[1];
            uint64_t max_sz = (so < srem && doff < drem)
                ? ((srem - so < drem - doff) ? (srem - so) : (drem - doff)) : 0ULL;
            uint64_t sz = (c->grid[0] == 0u) ? max_sz : (uint64_t)c->grid[0];
            if (sz > 0ULL && sz <= max_sz) {
                if (d->api.cuMemcpyDtoDAsync(db + doff, sb + so, (size_t)sz, d->stream) != KONT_CUDA_SUCCESS) {
                    err = -10; break;
                }
            }
            continue;
        }
        if (c->kind == KONT_GPU_DISP_BLIT_ZERO) {
            CUdeviceptr db = 0ULL; uint64_t drem = 0ULL;
            if (!cuda_resolve_handle_locked(d, c->buf_ids[0], &db, &drem)) { err = -9; break; }
            uint64_t doff = (uint64_t)c->buf_off[0];
            uint64_t max_sz = (doff < drem) ? (drem - doff) : 0ULL;
            uint64_t sz = (c->grid[0] == 0u) ? max_sz : (uint64_t)c->grid[0];
            if (sz > 0ULL && sz <= max_sz) {
                if (d->api.cuMemsetD8Async(db + doff, 0, (size_t)sz, d->stream) != KONT_CUDA_SUCCESS) {
                    err = -10; break;
                }
            }
            continue;
        }

        if (c->pso_id >= d->n_psos || !d->psos[c->pso_id].fn) { err = -8; break; }
        const kont_cuda_pso_t *pso = &d->psos[c->pso_id];

        CUdeviceptr dptr_vals[max_slots];
        void       *kparams[max_slots];
        uint8_t     zero_val[64] = {0};
        uint32_t    top_slot = pso->param_count;
        for (uint32_t s = 0u; s < max_slots; ++s) {
            dptr_vals[s] = d->dummy_dptr;
            kparams[s]   = (pso->ptr_param_mask & (1u << s)) ? (void *)&dptr_vals[s] : (void *)zero_val;
        }

        uint32_t nb = (c->n_bufs <= KONT_GPU_DISP_MAX_BUFS) ? c->n_bufs : KONT_GPU_DISP_MAX_BUFS;
        for (uint32_t j = 0u; j < nb; ++j) {
            CUdeviceptr bp = 0ULL; uint64_t brem = 0ULL;
            if (!cuda_resolve_handle_locked(d, c->buf_ids[j], &bp, &brem)) { err = -9; break; }
            uint32_t sidx = (uint32_t)c->buf_slot[j];
            if (sidx < max_slots) {
                dptr_vals[sidx] = bp + (uint64_t)c->buf_off[j];
                kparams[sidx]   = (void *)&dptr_vals[sidx];
                if (sidx + 1u > top_slot) top_slot = sidx + 1u;
            }
        }
        if (err != 0) break;

        uint32_t ni = (c->n_imms <= KONT_GPU_DISP_MAX_IMMS) ? c->n_imms : KONT_GPU_DISP_MAX_IMMS;
        for (uint32_t j = 0u; j < ni; ++j) {
            uint32_t io = c->imm_off[j], il = c->imm_len[j];
            uint32_t sidx = (uint32_t)c->imm_slot[j];
            if (io + il <= KONT_GPU_DISP_IMM_BYTES && il > 0u && sidx < max_slots) {
                if (sidx < 32u && (pso->ptr_param_mask & (1u << sidx)) != 0u) {
                    uint32_t aligned = (il + 255u) & ~255u;
                    uint32_t cur = __atomic_fetch_add(&d->imm_ring_cursor, aligned, __ATOMIC_RELAXED);
                    uint32_t roff = cur % (KONT_IMM_RING_BYTES - 4096u);
                    CUdeviceptr idst = d->imm_ring_dptr + (uint64_t)roff;
                    d->api.cuMemcpyHtoDAsync(idst, c->imm_data + io, (size_t)il, d->stream);
                    dptr_vals[sidx] = idst;
                    kparams[sidx]   = (void *)&dptr_vals[sidx];
                } else {
                    kparams[sidx] = (void *)(c->imm_data + io);
                }
                if (sidx + 1u > top_slot) top_slot = sidx + 1u;
            }
        }

        uint32_t bx = c->block[0] ? c->block[0] : 1u;
        uint32_t by = c->block[1] ? c->block[1] : 1u;
        uint32_t bz = c->block[2] ? c->block[2] : 1u;
        uint32_t gx = c->grid[0], gy = c->grid[1], gz = c->grid[2];

        if (c->kind == KONT_GPU_DISP_THREADS) {
            gx = (gx + bx - 1u) / bx;
            gy = (gy + by - 1u) / by;
            gz = (gz + bz - 1u) / bz;
        } else if (c->kind == KONT_GPU_DISP_INDIRECT) {
            CUdeviceptr ib = 0ULL; uint64_t irem = 0ULL;
            if (!cuda_resolve_handle_locked(d, c->indir_buf, &ib, &irem) ||
                (uint64_t)c->indir_off + 12ULL > irem) {
                err = -9; break;
            }
            uint32_t dims[3] = {0u, 0u, 0u};
            d->api.cuStreamSynchronize(d->stream);
            if (d->api.cuMemcpyDtoH(dims, ib + (uint64_t)c->indir_off, 12u) != KONT_CUDA_SUCCESS) {
                err = -10; break;
            }
            gx = dims[0]; gy = dims[1]; gz = dims[2];
        }

        if (gx == 0u || gy == 0u || gz == 0u) continue;
        (void)top_slot;
        if (d->api.cuLaunchKernel(pso->fn, gx, gy, gz, bx, by, bz, c->reserved[0],
                                  d->stream, kparams, NULL) != KONT_CUDA_SUCCESS) {
            err = -11;
            break;
        }
    }

    if (capturing_graph) {
        CUgraph g = NULL;
        CUresult erc = d->api.cuStreamEndCapture(d->stream, &g);
        if (err == 0 && erc == KONT_CUDA_SUCCESS && g) {
            CUgraphExec exec = NULL;
            if (d->api.cuGraphInstantiateWithFlags(&exec, g, 0ULL) == KONT_CUDA_SUCCESS && exec) {
                d->graphs[gslot] = exec;
                if (d->api.cuGraphLaunch(exec, d->stream) != KONT_CUDA_SUCCESS) err = -11;
            } else {
                err = -11;
            }
            d->api.cuGraphDestroy(g);
        } else {
            if (g) d->api.cuGraphDestroy(g);
            if (err == 0) err = -11;
        }
    }

    if (err == 0) {
        if (d->api.cuEventRecord(d->ticket_events[slot], d->stream) != KONT_CUDA_SUCCESS) {
            err = -12;
        } else if (d->poll_state && (uint32_t)slot < KONT_WAITFREE_TICKET_SLOTS) {
            kont_cuda_poll_state_t *ps = d->poll_state;
            uint32_t uslot = (uint32_t)slot;
            uint32_t my_gen = ps->gen[uslot].fetch_add(1u, std::memory_order_acq_rel) + 1u;
            ps->state[uslot].store(KONT_TICKET_POLL_PENDING, std::memory_order_release);
            if (ps->wake_write_fd.load(std::memory_order_acquire) >= 0) {
                kont_cuda_wake_cb_arg_t *warg = new (std::nothrow) kont_cuda_wake_cb_arg_t{ps, uslot, my_gen};
                if (warg) {
                    ps->refs.fetch_add(1u, std::memory_order_relaxed);
                    if (d->api.cuLaunchHostFunc(d->stream, cuda_host_wake_cb, warg) != KONT_CUDA_SUCCESS) {
                        ps->refs.fetch_sub(1u, std::memory_order_acq_rel);
                        delete warg;
                    }
                }
            }
        }
    }

    if (err != 0) {
        d->ticket_active[slot] = KONT_TICKET_FREE;
        d->ticket_epochs[slot] = 0ULL;
        cuda_poll_retire_slot(d, (uint32_t)slot);
        d->n_active_tickets.fetch_sub(1u, std::memory_order_release);
        return err;
    }
    uint64_t next_ep = d->submit_epoch.fetch_add(1ULL, std::memory_order_acq_rel) + 1ULL;
    d->ticket_active[slot] = KONT_TICKET_LIVE;
    d->ticket_epochs[slot] = next_ep;
    d->tape_submits_atomic.fetch_add(1u, std::memory_order_relaxed);
    return slot;
}

extern "C" int32_t kont_gpu_dev_poll_ticket(kont_gpu_device_t *d, int32_t ticket) {
    if (!d || ticket < 0) return -1;
    uint32_t ut = (uint32_t)ticket;
    if (d->poll_state && ut < KONT_WAITFREE_TICKET_SLOTS) {
        uint8_t ps = d->poll_state->state[ut].load(std::memory_order_acquire);
        if (ps == KONT_TICKET_POLL_DONE_OK)  return 1;
        if (ps == KONT_TICKET_POLL_DONE_ERR) return -3;
        if (ps != KONT_TICKET_POLL_PENDING)  return -1;
    }
    cuda_bind_ctx(d);
    if (ut >= d->cap_tickets || d->ticket_active[ut] != KONT_TICKET_LIVE) return -1;
    CUevent ev = d->ticket_events[ut];
    if (!ev) return 1;
    CUresult q = d->api.cuEventQuery(ev);
    if (q == KONT_CUDA_SUCCESS) {
        if (d->poll_state && ut < KONT_WAITFREE_TICKET_SLOTS) {
            uint8_t exp = KONT_TICKET_POLL_PENDING;
            d->poll_state->state[ut].compare_exchange_strong(
                exp, KONT_TICKET_POLL_DONE_OK,
                std::memory_order_release, std::memory_order_relaxed);
        }
        return 1;
    }
    return (q == KONT_CUDA_ERROR_NOT_READY) ? 0 : -3;
}

extern "C" int32_t kont_gpu_dev_wait_ticket(kont_gpu_device_t *d, int32_t ticket) {
    if (!cuda_bind_ctx(d) || ticket < 0) return -1;
    uint32_t ut = (uint32_t)ticket;
    if (ut >= d->cap_tickets || d->ticket_active[ut] != KONT_TICKET_LIVE) return -1;
    CUevent ev = d->ticket_events[ut];
    uint64_t tep = d->ticket_epochs[ut];

    CUresult rc = ev ? d->api.cuEventSynchronize(ev) : KONT_CUDA_SUCCESS;

    if (ut < d->cap_tickets && d->ticket_active[ut] == KONT_TICKET_LIVE) {
        d->ticket_active[ut] = KONT_TICKET_FREE;
        d->ticket_epochs[ut] = 0ULL;
        cuda_poll_retire_slot(d, ut);
        d->n_active_tickets.fetch_sub(1u, std::memory_order_release);
    }

    if (d->n_quarantined_slots.load(std::memory_order_acquire) > 0u) {
        if (tep > d->completed_epoch) d->completed_epoch = tep;
        cuda_drain_quarantined_locked(d);
    }
    return (rc == KONT_CUDA_SUCCESS) ? 0 : -3;
}

extern "C" void kont_gpu_dev_release_tickets(kont_gpu_device_t *d) {
    if (!cuda_bind_ctx(d)) return;
    for (;;) {
        int32_t found = -1;
        for (uint32_t k = 0u; k < d->cap_tickets; ++k) {
            if (d->ticket_active[k] == KONT_TICKET_LIVE) {
                found = (int32_t)k;
                break;
            }
        }
        if (found < 0) break;
        (void)kont_gpu_dev_wait_ticket(d, found);
    }
    if (d->n_quarantined_slots.load(std::memory_order_acquire) > 0u) {
        cuda_drain_quarantined_locked(d);
    }
}

#endif /* __linux__ */
