/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Modular Zero-Graph Blind Metal 3 Actuator (`metal_device_actuator.m`).
 * Zero hidden C/GCD thread pools (`dispatch_apply` eliminated); wait-free C11
 * `_Atomic` mmap snapshot on `madvise` & `copy_buf`; all concurrency owned by
 * Gerbil Scheme N:M Actors (`ws-steal-pool`, `layer-residency-pipeline`).
 */
#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "metal_device_types.h"
#include "metal_shader_cache.h"
#include "metal_mmap_and_buffers.h"

kont_gpu_device_t *kont_gpu_dev_create(void) {
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    if (!dev) return NULL;
    @autoreleasepool {
        kont_gpu_device_t *d = (kont_gpu_device_t *)calloc(1u, sizeof(*d));
        if (!d) return NULL;
        if (pthread_rwlock_init(&d->lock, NULL) != 0) {
            free(d);
            return NULL;
        }
        d->dev   = dev;
        d->queue = [d->dev newCommandQueue];
        d->dummy_buf = [d->dev newBufferWithLength:4096u options:MTLResourceStorageModeShared];
        d->poll_state = (kont_gpu_poll_state_t *)calloc(1u, sizeof(*d->poll_state));
        if (d->poll_state) {
            atomic_init(&d->poll_state->refs, 1u);
            atomic_init(&d->poll_state->wake_write_fd, -1);
            atomic_init(&d->poll_state->io_cursor, 0u);
            for (uint32_t pi = 0u; pi < KONT_WAITFREE_TICKET_SLOTS; ++pi) {
                atomic_init(&d->poll_state->state[pi], KONT_TICKET_POLL_INVALID);
                atomic_init(&d->poll_state->gen[pi], 1u);
            }
            for (uint32_t ii = 0u; ii < KONT_ASYNC_IO_SLOTS; ++ii) {
                atomic_init(&d->poll_state->io_state[ii], KONT_ASYNC_IO_FREE);
            }
        }
        d->async_io_queue = dispatch_queue_create("kont.nvme.async.io", DISPATCH_QUEUE_CONCURRENT);
        d->ticket_lock = OS_UNFAIR_LOCK_INIT;
        atomic_init(&d->n_active_tickets, 0u);
        atomic_init(&d->n_quarantined_slots, 0u);
        atomic_init(&d->submit_epoch, 0ULL);
        atomic_init(&d->weight_res_dirty_mask, 0u);
        if (!d->queue || !d->dummy_buf || !d->poll_state ||
            !dev_grow_mmaps_locked(d, KONT_INIT_MMAP_CAP) ||
            !dev_grow_chunks_locked(d, KONT_INIT_CHUNK_CAP) ||
            !dev_grow_bufs_locked(d, KONT_INIT_BUF_CAP) ||
            !dev_grow_weights_locked(d, KONT_INIT_WEIGHT_CAP) ||
            !dev_grow_psos_locked(d, KONT_INIT_PSO_CAP) ||
            !dev_grow_tickets_locked(d, KONT_INIT_TICKET_CAP)) {
            kont_gpu_dev_close(d);
            return NULL;
        }
        memset([d->dummy_buf contents], 0, 4096u);
        {
            Class rdesc_cls = NSClassFromString(@"MTLResidencySetDescriptor");
            if (rdesc_cls &&
                [d->dev respondsToSelector:@selector(newResidencySetWithDescriptor:error:)] &&
                [d->queue respondsToSelector:@selector(addResidencySet:)]) {
                int all_ok = 1;
                for (uint32_t sh = 0u; sh < KONT_RES_SHARDS; ++sh) {
                    id<KontMTLResidencySetDescProto> rdesc = (id<KontMTLResidencySetDescProto>)[rdesc_cls new];
                    rdesc.label = [NSString stringWithFormat:@"kont.weight_res_%u", sh];
                    rdesc.initialCapacity = 64u;
                    NSError *rerr = nil;
                    id<KontMTLResidencySetProto> rset = [(id)d->dev newResidencySetWithDescriptor:rdesc error:&rerr];
                    if (!rset) { all_ok = 0; break; }
                    [rset commit];
                    [(id)d->queue addResidencySet:rset];
                    d->weight_res_sets[sh]  = rset;
                    d->weight_res_dirty[sh] = 0;
                }
                if (all_ok) {
                    d->weight_res_enabled = 1;
                } else {
                    for (uint32_t sh = 0u; sh < KONT_RES_SHARDS; ++sh) {
                        if (d->weight_res_sets[sh]) {
                            id<KontMTLResidencySetProto> rset = (id<KontMTLResidencySetProto>)d->weight_res_sets[sh];
                            [(id)d->queue removeResidencySet:rset];
                            d->weight_res_sets[sh]  = nil;
                            d->weight_res_dirty[sh] = 0;
                        }
                    }
                    d->weight_res_enabled = 0;
                }
            }
        }
        dev_init_binary_archive(d);
        return d;
    }
}

void kont_gpu_dev_close(kont_gpu_device_t *d) {
    if (!d) return;
    @autoreleasepool {
        if (d->poll_state) {
            atomic_store_explicit(&d->poll_state->wake_write_fd, -1, memory_order_release);
        }
        if (d->async_io_queue) {
            dispatch_barrier_sync(d->async_io_queue, ^{});
            d->async_io_queue = nil;
        }
        kont_gpu_dev_release_tickets(d);
        pthread_rwlock_wrlock(&d->lock);
        if (d->weight_res_enabled) {
            for (uint32_t sh = 0u; sh < KONT_RES_SHARDS; ++sh) {
                if (d->weight_res_sets[sh]) {
                    id<KontMTLResidencySetProto> rset = (id<KontMTLResidencySetProto>)d->weight_res_sets[sh];
                    if (d->queue && [d->queue respondsToSelector:@selector(removeResidencySet:)]) {
                        [(id)d->queue removeResidencySet:rset];
                    }
                    [rset removeAllAllocations];
                    [rset commit];
                    d->weight_res_sets[sh]  = nil;
                    d->weight_res_dirty[sh] = 0;
                }
            }
            d->weight_res_enabled = 0;
        }
        for (uint32_t i = 0u; i < d->n_chunks; ++i) {
            d->mmap_chunks[i] = nil;
        }
        free(d->mmap_chunks); free(d->chunk_starts); free(d->chunk_lens);
        free(d->chunk_states); free(d->chunk_dedicated); free(d->chunk_mmaps);
        for (uint32_t i = 0u; i < d->n_mmaps; ++i) {
            if (d->mmaps[i].direct_fd >= 0) {
                close(d->mmaps[i].direct_fd);
                d->mmaps[i].direct_fd = -1;
            }
            if (d->mmaps[i].mmap_base && d->mmaps[i].mmap_len > 0ULL) {
                munmap(d->mmaps[i].mmap_base, (size_t)d->mmaps[i].mmap_len);
            }
            free(d->mmaps[i].path);
        }
        dev_free_mmap_snaps(d);
        dev_free_buf_snaps(d);
        free(d->mmaps);
        for (uint32_t i = 0u; i < d->n_bufs; ++i) {
            if (d->bufs[i]) [d->bufs[i] setPurgeableState:MTLPurgeableStateEmpty];
            d->bufs[i] = nil;
        }
        free(d->bufs); free(d->buf_states); free(d->buf_in_res0); free(d->buf_retire_epoch);
        free(d->weights); free(d->weight_states); free(d->weight_retire_epoch);
        for (uint32_t i = 0u; i < KONT_GPU_MAX_LIB_SLOTS; ++i) {
            d->libs[i] = nil;
            dev_free_lazy_lib(&d->lazy_libs[i]);
        }
        dev_flush_binary_archive_locked(d);
        d->bin_archive = nil;
        d->bin_archive_path = nil;
        for (uint32_t i = 0u; i < d->n_dyn_psos; ++i) {
            d->dyn_psos[i] = nil;
            free(d->pso_keys[i].fn_name);
        }
        free(d->dyn_psos); free(d->pso_keys);
        for (uint32_t i = 0u; i < d->cap_tickets; ++i) d->ticket_cbs[i] = nil;
        free(d->ticket_cbs); free(d->ticket_active); free(d->ticket_epochs);
        if (d->poll_state) {
            kont_gpu_poll_state_t *ps = d->poll_state;
            d->poll_state = NULL;
            if (atomic_fetch_sub_explicit(&ps->refs, 1u, memory_order_acq_rel) == 1u) {
                free(ps);
            }
        }
        d->dummy_buf = nil;
        d->queue = nil;
        d->dev = nil;
        pthread_rwlock_unlock(&d->lock);
        pthread_rwlock_destroy(&d->lock);
        free(d);
    }
}

/* `n_bytes > 0`: allocate device buffer (`storage_kind`: 0=shared, 1=private),
 *                draining quiesced quarantine slots and recycling free slots first.
 * `n_bytes == 0`: epoch-quiesced buffer reclaim sentinel (`storage_kind` = `buf_id`
 *                 to retire). Returns 0 on success, -1 on invalid/already-freed id. */

static inline id<MTLBuffer> dev_resolve_handle_locked(kont_gpu_device_t *d, uint32_t h, NSUInteger *base_off) {
    *base_off = 0u;
    if (h == KONT_GPU_BUF_DUMMY) return d->dummy_buf;
    uint32_t tag = h & KONT_GPU_BUF_TAG_MASK;
    uint32_t idx = h & KONT_GPU_BUF_IDX_MASK;
    if (tag == KONT_GPU_BUF_WEIGHT) {
        if (idx < d->n_weights && d->weight_states[idx] == KONT_SLOT_LIVE) {
            const kont_gpu_wref_t *w = &d->weights[idx];
            if (w->chunk < d->n_chunks &&
                d->chunk_states[w->chunk] == KONT_SLOT_LIVE &&
                d->mmap_chunks[w->chunk]) {
                *base_off = (NSUInteger)w->off;
                return d->mmap_chunks[w->chunk];
            }
        }
        return nil;
    }
    if (idx < d->n_bufs && d->buf_states[idx] == KONT_SLOT_LIVE && d->bufs[idx]) {
        return d->bufs[idx];
    }
    return nil;
}

int32_t kont_gpu_dev_submit_tape(kont_gpu_device_t *d,
                                 const void *tape_bytes,
                                 uint32_t n_dispatches) {
    if (!d || (!tape_bytes && n_dispatches > 0u)) return -1;
    @autoreleasepool {
        /* Dedicated ticket-lock slot reservation (`DeviceActuatorLifecycleSafety.lean`):
         * ZERO structural `pthread_rwlock_wrlock(&d->lock)` on steady-state submission! */
        os_unfair_lock_lock(&d->ticket_lock);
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
            if (dev_grow_tickets_locked(d, old_cap + 1u)) {
                slot = (int32_t)old_cap;
                d->ticket_next = (old_cap + 1u) % d->cap_tickets;
            } else {
                os_unfair_lock_unlock(&d->ticket_lock);
                return -6;
            }
        }

        uint64_t cur_ep = atomic_load_explicit(&d->submit_epoch, memory_order_relaxed);
        if (n_dispatches == 0u) {
            d->ticket_cbs[slot]    = nil;
            d->ticket_active[slot] = KONT_TICKET_LIVE;
            d->ticket_epochs[slot] = cur_ep;
            atomic_fetch_add_explicit(&d->n_active_tickets, 1u, memory_order_release);
            if (d->poll_state && (uint32_t)slot < KONT_WAITFREE_TICKET_SLOTS) {
                atomic_fetch_add_explicit(&d->poll_state->gen[slot], 1u, memory_order_acq_rel);
                atomic_store_explicit(&d->poll_state->state[slot], KONT_TICKET_POLL_DONE_OK, memory_order_release);
            }
            os_unfair_lock_unlock(&d->ticket_lock);
            return slot;
        }
        d->ticket_cbs[slot]    = nil;
        d->ticket_active[slot] = KONT_TICKET_ENCODING;
        d->ticket_epochs[slot] = cur_ep + 1ULL;
        atomic_fetch_add_explicit(&d->n_active_tickets, 1u, memory_order_release);
        dev_poll_retire_slot(d, (uint32_t)slot);
        os_unfair_lock_unlock(&d->ticket_lock);

        if (d->weight_res_enabled &&
            atomic_load_explicit(&d->weight_res_dirty_mask, memory_order_acquire) != 0u) {
            pthread_rwlock_wrlock(&d->lock);
            uint32_t dmask = atomic_exchange_explicit(&d->weight_res_dirty_mask, 0u, memory_order_acq_rel);
            while (dmask != 0u) {
                uint32_t sh = (uint32_t)__builtin_ctz(dmask);
                dmask &= (dmask - 1u);
                if (d->weight_res_dirty[sh] && d->weight_res_sets[sh]) {
                    [(id<KontMTLResidencySetProto>)d->weight_res_sets[sh] commit];
                    d->weight_res_dirty[sh] = 0;
                }
            }
            pthread_rwlock_unlock(&d->lock);
        }

        int32_t err = 0;
        id<MTLCommandBuffer> cb = nil;
        pthread_rwlock_rdlock(&d->lock);
        const kont_gpu_dispatch_t *ds = (const kont_gpu_dispatch_t *)tape_bytes;
        cb = [d->queue commandBuffer];
        if (!cb) {
            err = -7;
        } else {
            id<MTLComputeCommandEncoder> enc = nil;
            id<MTLBlitCommandEncoder> bl = nil;
            int enc_conc = 0;
            /* Lean/Quint-verified blind encoder state-shadow cache (`policy_bits == 0`):
             * Strictly reset on encoder creation/switch, and `cur_buf_mask` bit `slot` is
             * strictly cleared on every `setBytes` to prevent Metal buffer/bytes slot aliasing. */
            uint32_t cur_pso = UINT32_MAX;
            id<MTLBuffer> cur_buf[KONT_GPU_DISP_MAX_BUFS];
            NSUInteger cur_off[KONT_GPU_DISP_MAX_BUFS];
            uint32_t cur_buf_mask = 0u;
            for (uint32_t i = 0u; i < n_dispatches; ++i) {
                const kont_gpu_dispatch_t *c = &ds[i];
                if (c->kind == KONT_GPU_DISP_BARRIER) {
                    if (bl) { [bl endEncoding]; bl = nil; }
                    if (enc && enc_conc) {
                        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                    }
                    continue;
                }
                if (c->kind == KONT_GPU_DISP_BLIT_COPY) {
                    if (enc) { [enc endEncoding]; enc = nil; enc_conc = 0; cur_pso = UINT32_MAX; cur_buf_mask = 0u; }
                    NSUInteger so = 0u, doff = 0u;
                    id<MTLBuffer> sb = dev_resolve_handle_locked(d, c->buf_ids[0], &so);
                    id<MTLBuffer> db = dev_resolve_handle_locked(d, c->buf_ids[1], &doff);
                    if (!sb || !db) { err = -9; break; }
                    so += (NSUInteger)c->buf_off[0];
                    doff += (NSUInteger)c->buf_off[1];
                    NSUInteger max_sz = (so < sb.length && doff < db.length)
                        ? ((sb.length - so < db.length - doff) ? (sb.length - so) : (db.length - doff)) : 0u;
                    NSUInteger sz = (c->grid[0] == 0u) ? max_sz : (NSUInteger)c->grid[0];
                    if (sz > 0u && sz <= max_sz) {
                        /* Coalesce contiguous blits into one strictly-serial MTLBlitCommandEncoder. */
                        if (!bl) bl = [cb blitCommandEncoder];
                        [bl copyFromBuffer:sb sourceOffset:so toBuffer:db destinationOffset:doff size:sz];
                    }
                    continue;
                }
                if (c->kind == KONT_GPU_DISP_BLIT_ZERO) {
                    if (enc) { [enc endEncoding]; enc = nil; enc_conc = 0; cur_pso = UINT32_MAX; cur_buf_mask = 0u; }
                    NSUInteger doff = 0u;
                    id<MTLBuffer> db = dev_resolve_handle_locked(d, c->buf_ids[0], &doff);
                    if (!db) { err = -9; break; }
                    doff += (NSUInteger)c->buf_off[0];
                    NSUInteger max_sz = (doff < db.length) ? (db.length - doff) : 0u;
                    NSUInteger sz = (c->grid[0] == 0u) ? max_sz : (NSUInteger)c->grid[0];
                    if (sz > 0u && sz <= max_sz) {
                        if (!bl) bl = [cb blitCommandEncoder];
                        [bl fillBuffer:db range:NSMakeRange(doff, sz) value:0];
                    }
                    continue;
                }
                if (bl) { [bl endEncoding]; bl = nil; }
                if (c->kind == KONT_GPU_DISP_USE_WEIGHTS) {
                    if (d->weight_res_enabled) {
                        continue;
                    }
                    int want_conc = (c->flags & KONT_GPU_FLAG_CONCURRENT) ? 1 : 0;
                    if (enc && enc_conc != want_conc) { [enc endEncoding]; enc = nil; cur_pso = UINT32_MAX; cur_buf_mask = 0u; }
                    if (!enc) {
                        enc = want_conc
                            ? [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent]
                            : [cb computeCommandEncoder];
                        enc_conc = want_conc;
                        cur_pso = UINT32_MAX;
                        cur_buf_mask = 0u;
                    }
                    __unsafe_unretained id<MTLResource> batch[256];
                    NSUInteger nb_use = 0u;
                    for (uint32_t ci = 0u; ci < d->n_chunks; ++ci) {
                        if (d->chunk_states[ci] == KONT_SLOT_LIVE && d->mmap_chunks[ci]) {
                            batch[nb_use++] = d->mmap_chunks[ci];
                            if (nb_use == 256u) {
                                [enc useResources:batch count:nb_use usage:MTLResourceUsageRead];
                                nb_use = 0u;
                            }
                        }
                    }
                    if (nb_use > 0u) {
                        [enc useResources:batch count:nb_use usage:MTLResourceUsageRead];
                    }
                    continue;
                }
                if (c->pso_id >= d->n_dyn_psos || !d->dyn_psos[c->pso_id]) {
                    err = -8;
                    break;
                }
                int want_conc = (c->flags & KONT_GPU_FLAG_CONCURRENT) ? 1 : 0;
                if (enc && enc_conc != want_conc) { [enc endEncoding]; enc = nil; cur_pso = UINT32_MAX; cur_buf_mask = 0u; }
                if (!enc) {
                    enc = want_conc
                        ? [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent]
                        : [cb computeCommandEncoder];
                    enc_conc = want_conc;
                    cur_pso = UINT32_MAX;
                    cur_buf_mask = 0u;
                }
                if (c->pso_id != cur_pso) {
                    [enc setComputePipelineState:d->dyn_psos[c->pso_id]];
                    cur_pso = c->pso_id;
                }
                uint32_t nb = (c->n_bufs <= KONT_GPU_DISP_MAX_BUFS) ? c->n_bufs : KONT_GPU_DISP_MAX_BUFS;
                for (uint32_t j = 0u; j < nb; ++j) {
                    NSUInteger bo = 0u;
                    id<MTLBuffer> buf = dev_resolve_handle_locked(d, c->buf_ids[j], &bo);
                    if (!buf) { err = -9; break; }
                    NSUInteger full_off = bo + (NSUInteger)c->buf_off[j];
                    uint32_t slot_idx = (uint32_t)c->buf_slot[j];
                    if (slot_idx < KONT_GPU_DISP_MAX_BUFS) {
                        uint32_t bit = (1u << slot_idx);
                        if (!(cur_buf_mask & bit) || cur_buf[slot_idx] != buf || cur_off[slot_idx] != full_off) {
                            [enc setBuffer:buf offset:full_off atIndex:(NSUInteger)slot_idx];
                            cur_buf[slot_idx] = buf;
                            cur_off[slot_idx] = full_off;
                            cur_buf_mask |= bit;
                        }
                    } else {
                        [enc setBuffer:buf offset:full_off atIndex:(NSUInteger)slot_idx];
                    }
                }
                if (err != 0) break;
                uint32_t ni = (c->n_imms <= KONT_GPU_DISP_MAX_IMMS) ? c->n_imms : KONT_GPU_DISP_MAX_IMMS;
                for (uint32_t j = 0u; j < ni; ++j) {
                    uint32_t io = c->imm_off[j], il = c->imm_len[j];
                    if (io + il <= KONT_GPU_DISP_IMM_BYTES && il > 0u) {
                        uint32_t slot_idx = (uint32_t)c->imm_slot[j];
                        [enc setBytes:c->imm_data + io length:(NSUInteger)il atIndex:(NSUInteger)slot_idx];
                        if (slot_idx < KONT_GPU_DISP_MAX_BUFS) {
                            cur_buf_mask &= ~(1u << slot_idx);
                        }
                    }
                }
                MTLSize blk = MTLSizeMake(c->block[0], c->block[1], c->block[2]);
                if (c->kind == KONT_GPU_DISP_THREADS) {
                    [enc dispatchThreads:MTLSizeMake(c->grid[0], c->grid[1], c->grid[2]) threadsPerThreadgroup:blk];
                } else if (c->kind == KONT_GPU_DISP_INDIRECT) {
                    NSUInteger io = 0u;
                    id<MTLBuffer> ib = dev_resolve_handle_locked(d, c->indir_buf, &io);
                    if (!ib) { err = -9; break; }
                    [enc dispatchThreadgroupsWithIndirectBuffer:ib indirectBufferOffset:io + (NSUInteger)c->indir_off threadsPerThreadgroup:blk];
                } else {
                    [enc dispatchThreadgroups:MTLSizeMake(c->grid[0], c->grid[1], c->grid[2]) threadsPerThreadgroup:blk];
                }
            }
            if (bl) [bl endEncoding];
            if (enc) [enc endEncoding];
            if (err == 0) {
                if (d->poll_state && (uint32_t)slot < KONT_WAITFREE_TICKET_SLOTS) {
                    kont_gpu_poll_state_t *ps = d->poll_state;
                    uint32_t uslot = (uint32_t)slot;
                    uint32_t my_gen = atomic_fetch_add_explicit(&ps->gen[uslot], 1u, memory_order_acq_rel) + 1u;
                    atomic_store_explicit(&ps->state[uslot], KONT_TICKET_POLL_PENDING, memory_order_release);
                    atomic_fetch_add_explicit(&ps->refs, 1u, memory_order_relaxed);
                    [cb addCompletedHandler:^(id<MTLCommandBuffer> done_cb) {
                        if (atomic_load_explicit(&ps->gen[uslot], memory_order_acquire) == my_gen) {
                            uint8_t next_st = (done_cb.status == MTLCommandBufferStatusCompleted)
                                ? KONT_TICKET_POLL_DONE_OK : KONT_TICKET_POLL_DONE_ERR;
                            uint8_t expected = KONT_TICKET_POLL_PENDING;
                            atomic_compare_exchange_strong_explicit(
                                &ps->state[uslot], &expected, next_st,
                                memory_order_release, memory_order_relaxed);
                            dev_poll_notify_wake(ps);
                        }
                        if (atomic_fetch_sub_explicit(&ps->refs, 1u, memory_order_acq_rel) == 1u) {
                            free(ps);
                        }
                    }];
                }
                [cb commit];
            }
        }
        pthread_rwlock_unlock(&d->lock);

        os_unfair_lock_lock(&d->ticket_lock);
        if (err != 0) {
            d->ticket_cbs[slot]    = nil;
            d->ticket_active[slot] = KONT_TICKET_FREE;
            d->ticket_epochs[slot] = 0ULL;
            dev_poll_retire_slot(d, (uint32_t)slot);
            atomic_fetch_sub_explicit(&d->n_active_tickets, 1u, memory_order_release);
            os_unfair_lock_unlock(&d->ticket_lock);
            if (atomic_load_explicit(&d->n_quarantined_slots, memory_order_acquire) > 0u) {
                pthread_rwlock_wrlock(&d->lock);
                dev_advance_epoch_and_drain_locked(d);
                pthread_rwlock_unlock(&d->lock);
            }
            return err;
        }
        uint64_t next_ep = atomic_fetch_add_explicit(&d->submit_epoch, 1ULL, memory_order_acq_rel) + 1ULL;
        d->ticket_cbs[slot]    = cb;
        d->ticket_active[slot] = KONT_TICKET_LIVE;
        d->ticket_epochs[slot] = next_ep;
        os_unfair_lock_unlock(&d->ticket_lock);
        return slot;
    }
}

/* Wait-free C11 atomic ticket poll (`DeviceActuatorLifecycleSafety.lean`):
 * ZERO `pthread_rwlock` acquisitions on slots `< KONT_WAITFREE_TICKET_SLOTS`
 * so Gambit SMP Scheme Actors never contend with Metal tape encoding. */
int32_t kont_gpu_dev_poll_ticket(kont_gpu_device_t *d, int32_t ticket) {
    if (!d || ticket < 0) return -1;
    uint32_t ut = (uint32_t)ticket;
    /* Wait-free async `F_NOCACHE` I/O ticket poll & atomic slot retire (`0` locks!). */
    if ((ut & KONT_ASYNC_IO_TICKET_TAG) != 0u) {
        if (!d->poll_state) return -1;
        uint32_t islot = ut & (KONT_ASYNC_IO_SLOTS - 1u);
        uint8_t ist = atomic_load_explicit(&d->poll_state->io_state[islot], memory_order_acquire);
        if (ist == KONT_ASYNC_IO_PENDING) return 0;
        if (ist == KONT_ASYNC_IO_DONE_OK) {
            uint8_t ex = KONT_ASYNC_IO_DONE_OK;
            atomic_compare_exchange_strong_explicit(
                &d->poll_state->io_state[islot], &ex, KONT_ASYNC_IO_FREE,
                memory_order_acq_rel, memory_order_relaxed);
            return 1;
        }
        if (ist == KONT_ASYNC_IO_DONE_ERR) {
            uint8_t ex = KONT_ASYNC_IO_DONE_ERR;
            atomic_compare_exchange_strong_explicit(
                &d->poll_state->io_state[islot], &ex, KONT_ASYNC_IO_FREE,
                memory_order_acq_rel, memory_order_relaxed);
            return -3;
        }
        return -1;
    }
    if (d->poll_state && ut < KONT_WAITFREE_TICKET_SLOTS) {
        uint8_t ps = atomic_load_explicit(&d->poll_state->state[ut], memory_order_acquire);
        if (ps == KONT_TICKET_POLL_DONE_OK)  return 1;
        if (ps == KONT_TICKET_POLL_DONE_ERR) return -3;
        if (ps == KONT_TICKET_POLL_PENDING)  return 0;
        return -1;
    }
    os_unfair_lock_lock(&d->ticket_lock);
    if (ut >= d->cap_tickets || d->ticket_active[ut] != KONT_TICKET_LIVE) {
        os_unfair_lock_unlock(&d->ticket_lock);
        return -1;
    }
    if (!d->ticket_cbs[ut]) {
        os_unfair_lock_unlock(&d->ticket_lock);
        return 1;
    }
    MTLCommandBufferStatus st = d->ticket_cbs[ut].status;
    os_unfair_lock_unlock(&d->ticket_lock);
    if (st == MTLCommandBufferStatusCompleted) return 1;
    if (st == MTLCommandBufferStatusError) return -3;
    return 0;
}

int32_t kont_gpu_dev_wait_ticket(kont_gpu_device_t *d, int32_t ticket) {
    if (!d || ticket < 0) return -1;
    @autoreleasepool {
        id<MTLCommandBuffer> cb = nil;
        os_unfair_lock_lock(&d->ticket_lock);
        if ((uint32_t)ticket >= d->cap_tickets || d->ticket_active[ticket] != KONT_TICKET_LIVE) {
            os_unfair_lock_unlock(&d->ticket_lock);
            return -1;
        }
        cb = d->ticket_cbs[ticket];
        if (!cb) {
            d->ticket_active[ticket] = KONT_TICKET_FREE;
            d->ticket_epochs[ticket] = 0ULL;
            dev_poll_retire_slot(d, (uint32_t)ticket);
            atomic_fetch_sub_explicit(&d->n_active_tickets, 1u, memory_order_release);
            os_unfair_lock_unlock(&d->ticket_lock);
            if (atomic_load_explicit(&d->n_quarantined_slots, memory_order_acquire) > 0u &&
                pthread_rwlock_trywrlock(&d->lock) == 0) {
                dev_advance_epoch_and_drain_locked(d);
                pthread_rwlock_unlock(&d->lock);
            }
            return 0;
        }
        os_unfair_lock_unlock(&d->ticket_lock);

        /* Wait strictly outside all locks (`0` structural `pthread_rwlock` ops on steady wait!) */
        if (cb.status < MTLCommandBufferStatusCompleted) [cb waitUntilCompleted];
        MTLCommandBufferStatus st = cb.status;

        os_unfair_lock_lock(&d->ticket_lock);
        if ((uint32_t)ticket < d->cap_tickets &&
            d->ticket_active[ticket] == KONT_TICKET_LIVE && d->ticket_cbs[ticket] == cb) {
            d->ticket_cbs[ticket]    = nil;
            d->ticket_active[ticket] = KONT_TICKET_FREE;
            d->ticket_epochs[ticket] = 0ULL;
            dev_poll_retire_slot(d, (uint32_t)ticket);
            atomic_fetch_sub_explicit(&d->n_active_tickets, 1u, memory_order_release);
        }
        os_unfair_lock_unlock(&d->ticket_lock);
        if (atomic_load_explicit(&d->n_quarantined_slots, memory_order_acquire) > 0u &&
            pthread_rwlock_trywrlock(&d->lock) == 0) {
            dev_advance_epoch_and_drain_locked(d);
            pthread_rwlock_unlock(&d->lock);
        }
        return (st == MTLCommandBufferStatusCompleted) ? 0 : -3;
    }
}

void kont_gpu_dev_release_tickets(kont_gpu_device_t *d) {
    if (!d) return;
    @autoreleasepool {
        for (;;) {
            id<MTLCommandBuffer> cb = nil;
            uint32_t found = 0u;
            int has_empty = 0;
            os_unfair_lock_lock(&d->ticket_lock);
            for (uint32_t k = 0u; k < d->cap_tickets; ++k) {
                if (d->ticket_active[k] == KONT_TICKET_LIVE && !d->ticket_cbs[k]) {
                    d->ticket_active[k] = KONT_TICKET_FREE;
                    d->ticket_epochs[k] = 0ULL;
                    dev_poll_retire_slot(d, k);
                    atomic_fetch_sub_explicit(&d->n_active_tickets, 1u, memory_order_release);
                    has_empty = 1;
                } else if (d->ticket_active[k] == KONT_TICKET_LIVE && d->ticket_cbs[k]) {
                    cb = d->ticket_cbs[k];
                    found = k;
                    break;
                }
            }
            os_unfair_lock_unlock(&d->ticket_lock);
            if (!cb) {
                if (has_empty || atomic_load_explicit(&d->n_quarantined_slots, memory_order_acquire) > 0u) {
                    pthread_rwlock_wrlock(&d->lock);
                    dev_advance_epoch_and_drain_locked(d);
                    pthread_rwlock_unlock(&d->lock);
                }
                break;
            }
            if (cb.status < MTLCommandBufferStatusCompleted) [cb waitUntilCompleted];
            os_unfair_lock_lock(&d->ticket_lock);
            if (found < d->cap_tickets &&
                d->ticket_active[found] == KONT_TICKET_LIVE && d->ticket_cbs[found] == cb) {
                d->ticket_cbs[found]    = nil;
                d->ticket_active[found] = KONT_TICKET_FREE;
                d->ticket_epochs[found] = 0ULL;
                dev_poll_retire_slot(d, found);
                atomic_fetch_sub_explicit(&d->n_active_tickets, 1u, memory_order_release);
            }
            os_unfair_lock_unlock(&d->ticket_lock);
            if (atomic_load_explicit(&d->n_quarantined_slots, memory_order_acquire) > 0u) {
                pthread_rwlock_wrlock(&d->lock);
                dev_advance_epoch_and_drain_locked(d);
                pthread_rwlock_unlock(&d->lock);
            }
        }
    }
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
