/* Modular blind Metal actuator — Wait-free mmap advise/evict, pure-memcpy copy & UMA buffers.
 * ZERO hidden C/GCD thread pools (`dispatch_apply` removed); ZERO `pthread_rwlock` on `madvise`.
 * All multicore concurrency is owned exclusively by Gerbil Scheme N:M Actors. */
#pragma once

int32_t kont_gpu_dev_alloc_buf(kont_gpu_device_t *d, uint64_t n_bytes, uint32_t storage_kind) {
    if (!d) return -1;
    if (n_bytes == 0ULL) {
        uint32_t bid = storage_kind;
        @autoreleasepool {
            pthread_rwlock_wrlock(&d->lock);
            dev_advance_epoch_and_drain_locked(d);
            if (bid >= d->n_bufs || d->buf_states[bid] != KONT_SLOT_LIVE) {
                pthread_rwlock_unlock(&d->lock);
                return -1;
            }
            if (atomic_load_explicit(&d->n_active_tickets, memory_order_acquire) > 0u) {
                d->buf_states[bid] = KONT_SLOT_QUARANTINED;
                d->buf_retire_epoch[bid] = atomic_load_explicit(&d->submit_epoch, memory_order_acquire);
                atomic_fetch_add_explicit(&d->n_quarantined_slots, 1u, memory_order_release);
            } else {
                if (d->bufs[bid]) {
                    if (d->weight_res_enabled && d->weight_res_sets[0] && d->buf_in_res0[bid]) {
                        [(id<KontMTLResidencySetProto>)d->weight_res_sets[0] removeAllocation:d->bufs[bid]];
                        dev_mark_res_dirty_locked(d, 0u);
                    }
                    [d->bufs[bid] setPurgeableState:MTLPurgeableStateEmpty];
                }
                d->bufs[bid] = nil;
                d->buf_states[bid] = KONT_SLOT_FREE;
                d->buf_in_res0[bid] = 0u;
                d->buf_retire_epoch[bid] = 0ULL;
            }
            dev_publish_buf_snap_locked(d);
            pthread_rwlock_unlock(&d->lock);
            return 0;
        }
    }
    @autoreleasepool {
        /* storage_kind: 0 = shared zeroed, 1 = private, 2 = shared unzeroed (overwrite-before-read). */
        MTLResourceOptions opts = (storage_kind == 1u)
            ? MTLResourceStorageModePrivate : MTLResourceStorageModeShared;
        id<MTLBuffer> b = [d->dev newBufferWithLength:(NSUInteger)n_bytes options:opts];
        if (!b) return -1;
        if (storage_kind == 0u) memset([b contents], 0, (size_t)n_bytes);

        pthread_rwlock_wrlock(&d->lock);
        dev_advance_epoch_and_drain_locked(d);
        int32_t reuse_id = -1;
        for (uint32_t i = 0u; i < d->n_bufs; ++i) {
            if (d->buf_states[i] == KONT_SLOT_FREE) {
                reuse_id = (int32_t)i;
                break;
            }
        }
        uint32_t id = 0u;
        if (reuse_id >= 0) {
            id = (uint32_t)reuse_id;
        } else {
            if (!dev_grow_bufs_locked(d, d->n_bufs + 1u)) {
                pthread_rwlock_unlock(&d->lock);
                return -1;
            }
            id = d->n_bufs++;
        }
        d->bufs[id] = b;
        d->buf_states[id] = KONT_SLOT_LIVE;
        d->buf_in_res0[id] = 0u;
        d->buf_retire_epoch[id] = 0ULL;
        dev_publish_buf_snap_locked(d);
        pthread_rwlock_unlock(&d->lock);
        return (int32_t)id;
    }
}

static inline id<MTLBuffer> dev_resolve_handle_locked(kont_gpu_device_t *d, uint32_t handle, NSUInteger *out_off);

int32_t kont_gpu_dev_bind_file_range(kont_gpu_device_t *d,
                                     const char *file_path,
                                     uint64_t byte_off, uint64_t byte_len) {
    if (!d || byte_len == 0ULL) return -1;
    const uint64_t advise_flag    = (1ULL << 63);
    const uint64_t dedicated_flag = (1ULL << 62);
    const uint64_t unbind_flag    = (1ULL << 61);
    const uint64_t mmap_only_flag = (1ULL << 60);
    const uint64_t gpu_addr_flag  = (1ULL << 59);
    const uint64_t dontneed_flag  = (1ULL << 58);
    const uint64_t wake_fd_flag   = (1ULL << 57);
    /* Register or detach non-blocking wake-pipe write fd (`bit 57`) so Metal
     * completion handlers and async `F_NOCACHE` I/O wake Gambit green-thread
     * Actors via `device-wait-input!` with ZERO SMP carrier pinning. */
    if ((byte_len & wake_fd_flag) != 0ULL) {
        if (!d->poll_state) return -1;
        uint32_t raw_fd = (uint32_t)(byte_off & 0xFFFFFFFFULL);
        int next_fd = (raw_fd == 0xFFFFFFFFu) ? -1 : (int)raw_fd;
        int prev_fd = atomic_exchange_explicit(&d->poll_state->wake_write_fd, next_fd, memory_order_acq_rel);
        if (next_fd < 0 && prev_fd >= 0 && (byte_len & 2ULL) != 0ULL) {
            close(prev_fd);
        }
        return 0;
    }
    /* Write resolved 64-bit GPU virtual address into a UMA table slot (`bit 59`).
     * Wait-free path (`DeviceActuatorLifecycleSafety.lean` Section 8): avoids `wrlock`
     * and redundant `[weight_res_sets[0] commit]` once a static `DEVICE` buffer is in `res0`. */
    if ((byte_len & gpu_addr_flag) != 0ULL) {
        uint32_t dst_bid  = (uint32_t)(byte_off >> 32);
        uint32_t slot_idx = (uint32_t)(byte_off & 0xFFFFFFFFULL);
        uint32_t src_hdl  = (uint32_t)(byte_len & 0xFFFFFFFFULL);
        int is_dev_res = (src_hdl != KONT_GPU_BUF_DUMMY) && ((src_hdl & KONT_GPU_BUF_TAG_MASK) == KONT_GPU_BUF_DEVICE);
        const kont_gpu_buf_snap_t *bsnap = atomic_load_explicit(&d->buf_snap, memory_order_acquire);
        if (bsnap && dst_bid < bsnap->n_bufs && bsnap->entries[dst_bid].live && bsnap->entries[dst_bid].contents) {
            if (((uint64_t)slot_idx + 1ULL) * 8ULL <= bsnap->entries[dst_bid].length) {
                if (src_hdl == KONT_GPU_BUF_DUMMY) {
                    ((uint64_t *)bsnap->entries[dst_bid].contents)[slot_idx] = 0ULL;
                    return 0;
                }
                if (is_dev_res) {
                    uint32_t src_bid = src_hdl & KONT_GPU_BUF_IDX_MASK;
                    if (src_bid < bsnap->n_bufs && bsnap->entries[src_bid].live &&
                        (bsnap->entries[src_bid].in_res0 || !d->weight_res_enabled)) {
                        ((uint64_t *)bsnap->entries[dst_bid].contents)[slot_idx] = bsnap->entries[src_bid].gpu_address;
                        return 0;
                    }
                }
            }
        }
        if (is_dev_res) pthread_rwlock_wrlock(&d->lock);
        else            pthread_rwlock_rdlock(&d->lock);
        if (dst_bid >= d->n_bufs || d->buf_states[dst_bid] != KONT_SLOT_LIVE || !d->bufs[dst_bid]) {
            pthread_rwlock_unlock(&d->lock);
            return -1;
        }
        id<MTLBuffer> dst = d->bufs[dst_bid];
        void *ptr = [dst contents];
        if (!ptr || ((uint64_t)slot_idx + 1ULL) * 8ULL > (uint64_t)dst.length) {
            pthread_rwlock_unlock(&d->lock);
            return -2;
        }
        uint64_t gaddr = 0ULL;
        if (src_hdl != KONT_GPU_BUF_DUMMY) {
            NSUInteger bo = 0u;
            id<MTLBuffer> sb = dev_resolve_handle_locked(d, src_hdl, &bo);
            if (!sb) { pthread_rwlock_unlock(&d->lock); return -3; }
            if (is_dev_res && d->weight_res_enabled && d->weight_res_sets[0]) {
                uint32_t src_bid = src_hdl & KONT_GPU_BUF_IDX_MASK;
                if (src_bid < d->n_bufs && !d->buf_in_res0[src_bid]) {
                    [(id<KontMTLResidencySetProto>)d->weight_res_sets[0] addAllocation:sb];
                    d->buf_in_res0[src_bid] = 1u;
                    dev_mark_res_dirty_locked(d, 0u);
                    dev_publish_buf_snap_locked(d);
                }
            }
            gaddr = (uint64_t)[sb gpuAddress] + (uint64_t)bo;
        }
        ((uint64_t *)ptr)[slot_idx] = gaddr;
        pthread_rwlock_unlock(&d->lock);
        return 0;
    }
    /* Epoch-quiesced unbind of a dedicated zero-copy weight handle (`bit 61`). */
    if ((byte_len & unbind_flag) != 0ULL) {
        uint32_t wid = (uint32_t)byte_off;
        kont_dontneed_span_t dn_spans[64];
        uint32_t n_dn = 0u;
        int32_t rc = 0;
        @autoreleasepool {
            pthread_rwlock_wrlock(&d->lock);
            dev_advance_epoch_and_drain_collecting_locked(d, dn_spans, 64u, &n_dn);
            if (wid >= d->n_weights || d->weight_states[wid] != KONT_SLOT_LIVE) {
                pthread_rwlock_unlock(&d->lock);
                rc = -1;
            } else {
                uint32_t ci = d->weights[wid].chunk;
                if (ci >= d->n_chunks) {
                    pthread_rwlock_unlock(&d->lock);
                    rc = -2;
                } else if (!d->chunk_dedicated[ci]) {
                    if (d->n_active_tickets > 0u) {
                        d->weight_states[wid]       = KONT_SLOT_QUARANTINED;
                        d->weight_retire_epoch[wid] = d->submit_epoch;
                    } else {
                        d->weight_states[wid]       = KONT_SLOT_FREE;
                        d->weight_retire_epoch[wid] = 0ULL;
                        d->weights[wid].chunk       = 0u;
                        d->weights[wid].off         = 0ULL;
                        d->weights[wid].n_bytes     = 0ULL;
                    }
                    pthread_rwlock_unlock(&d->lock);
                } else {
                    if (atomic_load_explicit(&d->n_active_tickets, memory_order_acquire) > 0u) {
                        d->weight_states[wid]       = KONT_SLOT_QUARANTINED;
                        d->weight_retire_epoch[wid] = atomic_load_explicit(&d->submit_epoch, memory_order_acquire);
                        d->chunk_states[ci]         = KONT_SLOT_QUARANTINED;
                        atomic_fetch_add_explicit(&d->n_quarantined_slots, 1u, memory_order_release);
                    } else {
                        kont_collect_interior_dontneed_locked(
                            d, ci,
                            d->chunk_starts[ci] + d->weights[wid].off,
                            d->weights[wid].n_bytes,
                            dn_spans, 64u, &n_dn);
                        if (d->weight_res_enabled && d->mmap_chunks[ci]) {
                            uint32_t sh = ci & (KONT_RES_SHARDS - 1u);
                            if (d->weight_res_sets[sh]) {
                                [(id<KontMTLResidencySetProto>)d->weight_res_sets[sh] removeAllocation:d->mmap_chunks[ci]];
                                dev_mark_res_dirty_locked(d, sh);
                            }
                        }
                        d->mmap_chunks[ci]          = nil;
                        d->chunk_states[ci]         = KONT_SLOT_FREE;
                        d->chunk_dedicated[ci]      = 0u;
                        d->chunk_starts[ci]         = 0ULL;
                        d->chunk_lens[ci]           = 0ULL;
                        d->chunk_mmaps[ci]          = 0u;
                        d->weight_states[wid]       = KONT_SLOT_FREE;
                        d->weight_retire_epoch[wid] = 0ULL;
                        d->weights[wid].chunk       = 0u;
                        d->weights[wid].off         = 0ULL;
                        d->weights[wid].n_bytes     = 0ULL;
                    }
                    pthread_rwlock_unlock(&d->lock);
                }
            }
        }
        /* Strictly AFTER `d->lock` unlock and `@autoreleasepool` drain (`DeviceActuatorLifecycleSafety.lean` §7). */
        if (n_dn > 0u) kont_flush_dontneed_spans_unlocked(dn_spans, n_dn);
        return rc;
    }
    if (!file_path || !file_path[0]) return -1;
    /* Lazily map read-only file without creating any MTLBuffer (`bit 60`), returning mmap_idx. */
    if ((byte_len & mmap_only_flag) != 0ULL) {
        pthread_rwlock_wrlock(&d->lock);
        int ri = dev_ensure_file_map_locked(d, file_path, 0);
        pthread_rwlock_unlock(&d->lock);
        return (ri >= 0) ? (int32_t)ri : -2;
    }
    if ((byte_len & advise_flag) != 0ULL) {
        int is_dontneed = ((byte_len & dontneed_flag) != 0ULL) ? 1 : 0;
        uint64_t advise_len = byte_len & ~(advise_flag | dontneed_flag);
        if (advise_len == 0ULL) return -1;
        /* Wait-free C11 acquire snapshot read: ZERO pthread_rwlock on MADV_WILLNEED / MADV_DONTNEED! */
        const uint8_t *mbase = NULL;
        uint64_t mlen = 0ULL;
        const kont_gpu_mmap_snap_t *snap = atomic_load_explicit(&d->mmap_snap, memory_order_acquire);
        if (snap) {
            for (uint32_t i = 0u; i < snap->n_mmaps; ++i) {
                if (snap->entries[i].path && strcmp(snap->entries[i].path, file_path) == 0) {
                    mbase = (const uint8_t *)snap->entries[i].mmap_base;
                    mlen  = snap->entries[i].mmap_len;
                    break;
                }
            }
        }
        if (!mbase) return -2;
        if (byte_off > mlen || advise_len > mlen - byte_off) return -3;
        size_t ps = (size_t)sysconf(_SC_PAGESIZE);
        uint64_t pmask = ~(uint64_t)(ps - 1u);
        uint64_t aoff, aend;
        if (is_dontneed) {
            /* Strictly interior aligned pages so adjacent hot/cold tensors stay untouched. */
            aoff = (byte_off + ps - 1u) & pmask;
            aend = (byte_off + advise_len) & pmask;
        } else {
            aoff = byte_off & pmask;
            aend = ((byte_off + advise_len) + ps - 1u) & pmask;
            if (aend > mlen) aend = mlen;
        }
        uint64_t alen = (aend > aoff) ? (aend - aoff) : 0ULL;
        int rc = (alen > 0ULL)
            ? madvise((uint8_t *)mbase + aoff, (size_t)alen,
                      is_dontneed ? MADV_DONTNEED : MADV_WILLNEED)
            : 0;
        return (rc == 0) ? 0 : -4;
    }
    int is_dedicated = ((byte_len & dedicated_flag) != 0ULL) ? 1 : 0;
    uint64_t real_len = is_dedicated ? (byte_len & ~dedicated_flag) : byte_len;
    if (real_len == 0ULL) return -1;
    @autoreleasepool {
        pthread_rwlock_wrlock(&d->lock);
        dev_advance_epoch_and_drain_locked(d);
        int ri = dev_ensure_file_map_locked(d, file_path, is_dedicated ? 0 : 1);
        if (ri < 0) { pthread_rwlock_unlock(&d->lock); return -2; }
        const kont_gpu_mmap_reg_t *reg = &d->mmaps[ri];
        if (byte_off > reg->mmap_len || real_len > reg->mmap_len - byte_off) {
            pthread_rwlock_unlock(&d->lock);
            return -3;
        }
        if (!is_dedicated) {
            for (uint32_t k = 0u; k < reg->n_chunks; ++k) {
                uint32_t ci = reg->chunk_base + k;
                if (d->chunk_states[ci] != KONT_SLOT_LIVE || d->chunk_dedicated[ci]) continue;
                uint64_t cs = d->chunk_starts[ci], cl = d->chunk_lens[ci];
                if (byte_off >= cs && byte_off + real_len <= cs + cl) {
                    uint64_t rel_off = byte_off - cs;
                    for (uint32_t w = 0u; w < d->n_weights; ++w) {
                        if (d->weight_states[w] == KONT_SLOT_LIVE &&
                            d->weights[w].chunk == ci &&
                            d->weights[w].off == rel_off &&
                            d->weights[w].n_bytes == real_len) {
                            pthread_rwlock_unlock(&d->lock);
                            return (int32_t)w;
                        }
                    }
                    int32_t reuse_w = -1;
                    for (uint32_t w = 0u; w < d->n_weights; ++w) {
                        if (d->weight_states[w] == KONT_SLOT_FREE) { reuse_w = (int32_t)w; break; }
                    }
                    uint32_t wid = 0u;
                    if (reuse_w >= 0) {
                        wid = (uint32_t)reuse_w;
                    } else {
                        if (!dev_grow_weights_locked(d, d->n_weights + 1u)) {
                            pthread_rwlock_unlock(&d->lock);
                            return -1;
                        }
                        wid = d->n_weights++;
                    }
                    d->weights[wid].chunk       = ci;
                    d->weights[wid].off         = rel_off;
                    d->weights[wid].n_bytes     = real_len;
                    d->weight_states[wid]       = KONT_SLOT_LIVE;
                    d->weight_retire_epoch[wid] = 0ULL;
                    pthread_rwlock_unlock(&d->lock);
                    return (int32_t)wid;
                }
            }
        }
        /* Dedicated page-aligned zero-copy MTLBuffer covering STRICTLY this byte span
         * (used for `bit 62` per-slice zero-copy residency and oversized spans). */
        size_t ps = (size_t)sysconf(_SC_PAGESIZE);
        uint64_t pmask = ~(uint64_t)(ps - 1u);
        uint64_t aligned_off = byte_off & pmask;
        uint64_t rel_off = byte_off - aligned_off;
        uint64_t span_end = byte_off + real_len;
        uint64_t aligned_end = (span_end + ps - 1u) & pmask;
        if (aligned_end > reg->mmap_len) aligned_end = reg->mmap_len;
        uint64_t aligned_len = aligned_end - aligned_off;
        /* Exact dedup across live chunks belonging to the same mapped file `ri` */
        for (uint32_t w = 0u; w < d->n_weights; ++w) {
            if (d->weight_states[w] != KONT_SLOT_LIVE) continue;
            uint32_t ci = d->weights[w].chunk;
            if (ci < d->n_chunks &&
                d->chunk_states[ci] == KONT_SLOT_LIVE &&
                d->chunk_dedicated[ci] == (uint8_t)is_dedicated &&
                d->chunk_mmaps[ci] == (uint32_t)ri &&
                d->mmap_chunks[ci] != nil &&
                d->chunk_starts[ci] == aligned_off &&
                d->chunk_lens[ci] == aligned_len &&
                d->weights[w].off == rel_off &&
                d->weights[w].n_bytes == real_len) {
                pthread_rwlock_unlock(&d->lock);
                return (int32_t)w;
            }
        }
        int32_t reuse_c = -1;
        for (uint32_t i = 0u; i < d->n_chunks; ++i) {
            if (d->chunk_states[i] == KONT_SLOT_FREE) { reuse_c = (int32_t)i; break; }
        }
        int32_t reuse_w = -1;
        for (uint32_t w = 0u; w < d->n_weights; ++w) {
            if (d->weight_states[w] == KONT_SLOT_FREE) { reuse_w = (int32_t)w; break; }
        }
        if ((reuse_c < 0 && !dev_grow_chunks_locked(d, d->n_chunks + 1u)) ||
            (reuse_w < 0 && !dev_grow_weights_locked(d, d->n_weights + 1u))) {
            pthread_rwlock_unlock(&d->lock);
            return -1;
        }
        id<MTLBuffer> tb = [d->dev newBufferWithBytesNoCopy:(uint8_t *)reg->mmap_base + aligned_off
                                                    length:(NSUInteger)aligned_len
                                                   options:MTLResourceStorageModeShared
                                               deallocator:nil];
        if (!tb) {
            pthread_rwlock_unlock(&d->lock);
            return -4;
        }
        uint32_t ci  = (reuse_c >= 0) ? (uint32_t)reuse_c : d->n_chunks++;
        uint32_t wid = (reuse_w >= 0) ? (uint32_t)reuse_w : d->n_weights++;
        d->chunk_starts[ci]         = aligned_off;
        d->chunk_lens[ci]           = aligned_len;
        d->mmap_chunks[ci]          = tb;
        d->chunk_states[ci]         = KONT_SLOT_LIVE;
        d->chunk_dedicated[ci]      = (uint8_t)is_dedicated;
        if (is_dedicated && d->weight_res_enabled) {
            uint32_t sh = ci & (KONT_RES_SHARDS - 1u);
            if (d->weight_res_sets[sh]) {
                [(id<KontMTLResidencySetProto>)d->weight_res_sets[sh] addAllocation:tb];
                dev_mark_res_dirty_locked(d, sh);
            }
        }
        d->chunk_mmaps[ci]          = (uint32_t)ri;
        d->weights[wid].chunk       = ci;
        d->weights[wid].off         = rel_off;
        d->weights[wid].n_bytes     = real_len;
        d->weight_states[wid]       = KONT_SLOT_LIVE;
        d->weight_retire_epoch[wid] = 0ULL;
        pthread_rwlock_unlock(&d->lock);
        return (int32_t)wid;
    }
}

int32_t kont_gpu_dev_write_buf(kont_gpu_device_t *d, uint32_t buf_id,
                               uint64_t off, const void *src, uint64_t nb) {
    if (!d || !src) return -1;
    /* Wait-free C11 acquire snapshot read: ZERO pthread_rwlock on UMA buffer write! */
    const kont_gpu_buf_snap_t *bsnap = atomic_load_explicit(&d->buf_snap, memory_order_acquire);
    if (!bsnap || buf_id >= bsnap->n_bufs || !bsnap->entries[buf_id].live) return -1;
    uint64_t blen = bsnap->entries[buf_id].length;
    if (off > blen || nb > blen - off) return -2;
    void *dst = bsnap->entries[buf_id].contents;
    if (!dst) return -3;
    memcpy((uint8_t *)dst + off, src, (size_t)nb);
    return 0;
}

int32_t kont_gpu_dev_read_buf(kont_gpu_device_t *d, uint32_t buf_id,
                              uint64_t off, void *dst, uint64_t nb) {
    if (!d || !dst) return -1;
    /* Wait-free C11 acquire snapshot read: ZERO pthread_rwlock on UMA buffer read! */
    const kont_gpu_buf_snap_t *bsnap = atomic_load_explicit(&d->buf_snap, memory_order_acquire);
    if (!bsnap || buf_id >= bsnap->n_bufs || !bsnap->entries[buf_id].live) return -1;
    uint64_t blen = bsnap->entries[buf_id].length;
    if (off > blen || nb > blen - off) return -2;
    const void *src = bsnap->entries[buf_id].contents;
    if (!src) return -3;
    memcpy(dst, (const uint8_t *)src + off, (size_t)nb);
    return 0;
}

int32_t kont_gpu_dev_copy_buf(kont_gpu_device_t *sd, uint32_t sb, uint64_t so,
                              kont_gpu_device_t *dd, uint32_t db, uint64_t doff,
                              uint64_t nb) {
    if (!sd || !dd) return -1;
    /* Blind read-only mmap-to-buffer copy sentinel (`bit 31` in `src_buf_id`;
     * optional `bit 30` evicts strictly interior aligned cold mmap pages via
     * `MADV_DONTNEED` after copy so over-RAM streaming never triggers swapouts). */
    if ((sb & 0x80000000u) != 0u) {
        uint32_t evict_cold = ((sb & 0x40000000u) != 0u) ? 1u : 0u;
        uint32_t async_io   = ((sb & 0x20000000u) != 0u) ? 1u : 0u;
        uint32_t mi = sb & 0x1FFFFFFFu;
        const uint8_t *mbase = NULL;
        uint64_t mlen = 0ULL;
        int direct_fd = -1;
        /* 100% wait-free C11 acquire reads for BOTH mmap source AND UMA destination buffer! */
        const kont_gpu_mmap_snap_t *snap = atomic_load_explicit(&sd->mmap_snap, memory_order_acquire);
        if (snap && mi < snap->n_mmaps && snap->entries[mi].mmap_base) {
            mbase     = (const uint8_t *)snap->entries[mi].mmap_base;
            mlen      = snap->entries[mi].mmap_len;
            direct_fd = snap->entries[mi].direct_fd;
        }
        const kont_gpu_buf_snap_t *bsnap = atomic_load_explicit(&dd->buf_snap, memory_order_acquire);
        uint8_t *dp = NULL;
        uint64_t dlen = 0ULL;
        if (bsnap && db < bsnap->n_bufs && bsnap->entries[db].live) {
            dp   = (uint8_t *)bsnap->entries[db].contents;
            dlen = bsnap->entries[db].length;
        }
        if (!mbase || !bsnap || db >= bsnap->n_bufs || !bsnap->entries[db].live) return -2;
        if (so > mlen || nb > mlen - so || doff > dlen || nb > dlen - doff) return -3;
        if (!dp) return -4;
        /* Non-blocking N:M async Direct `F_NOCACHE` `pread` submission (`bit 29`):
         * claims a lock-free slot in `poll_state->io_state[0..255]`, enqueues the
         * DMA read onto `async_io_queue`, and returns `(KONT_ASYNC_IO_TICKET_TAG | slot)`
         * immediately so Gambit SMP carriers are NEVER pinned during NVMe DMA. */
        if (async_io && evict_cold && direct_fd >= 0 && nb > 0ULL && sd->poll_state && sd->async_io_queue) {
            kont_gpu_poll_state_t *ps = sd->poll_state;
            uint32_t start = atomic_fetch_add_explicit(&ps->io_cursor, 1u, memory_order_relaxed) & (KONT_ASYNC_IO_SLOTS - 1u);
            int32_t claimed = -1;
            for (uint32_t probe = 0u; probe < KONT_ASYNC_IO_SLOTS; ++probe) {
                uint32_t slot = (start + probe) & (KONT_ASYNC_IO_SLOTS - 1u);
                uint8_t expected = KONT_ASYNC_IO_FREE;
                if (atomic_compare_exchange_strong_explicit(
                        &ps->io_state[slot], &expected, KONT_ASYNC_IO_PENDING,
                        memory_order_acq_rel, memory_order_relaxed)) {
                    claimed = (int32_t)slot;
                    break;
                }
            }
            if (claimed < 0) return -10;
            uint32_t uslot = (uint32_t)claimed;
            uint8_t *dst_ptr = dp + doff;
            int fd_cap = direct_fd;
            uint64_t so_cap = so;
            uint64_t nb_cap = nb;
            atomic_fetch_add_explicit(&ps->refs, 1u, memory_order_relaxed);
            dispatch_async(sd->async_io_queue, ^{
                uint64_t done = 0ULL;
                int ok_pread = 1;
                while (done < nb_cap) {
                    ssize_t r = pread(fd_cap, dst_ptr + done, (size_t)(nb_cap - done), (off_t)(so_cap + done));
                    if (r <= 0) { ok_pread = 0; break; }
                    done += (uint64_t)r;
                }
                atomic_store_explicit(&ps->io_state[uslot],
                    ok_pread ? KONT_ASYNC_IO_DONE_OK : KONT_ASYNC_IO_DONE_ERR,
                    memory_order_release);
                dev_poll_notify_wake(ps);
                if (atomic_fetch_sub_explicit(&ps->refs, 1u, memory_order_acq_rel) == 1u) {
                    free(ps);
                }
            });
            return (int32_t)(KONT_ASYNC_IO_TICKET_TAG | uslot);
        }
        /* Direct `F_NOCACHE` `pread` on Deep Over-RAM cold copies (`DeviceActuatorLifecycleSafety.lean` §8):
         * ZERO `vm_fault` traps, ZERO `vm_map_lock` mutations, ZERO `MADV_DONTNEED`, ZERO page-cache growth! */
        if (evict_cold && direct_fd >= 0 && nb > 0ULL) {
            uint64_t done = 0ULL;
            int ok_pread = 1;
            while (done < nb) {
                ssize_t r = pread(direct_fd, dp + doff + done, (size_t)(nb - done), (off_t)(so + done));
                if (r <= 0) { ok_pread = 0; break; }
                done += (uint64_t)r;
            }
            if (ok_pread) return 0;
        }
        /* Pure single-stripe memcpy fallback: ZERO hidden C/GCD thread pool (Scheme N:M Actors own all parallelism!). */
        if (nb > 0ULL) {
            memcpy(dp + doff, mbase + so, (size_t)nb);
        }
        if (evict_cold && nb > 0ULL) {
            size_t ps = (size_t)sysconf(_SC_PAGESIZE);
            uint64_t pmask = ~(uint64_t)(ps - 1u);
            uint64_t aoff = (so + ps - 1u) & pmask;
            uint64_t aend = (so + nb) & pmask;
            if (aend > aoff) {
                (void)madvise((uint8_t *)mbase + aoff, (size_t)(aend - aoff), MADV_DONTNEED);
            }
        }
        return 0;
    }
    /* Fast wait-free UMA shared-to-shared buffer copy (ZERO pthread_rwlock!). */
    const kont_gpu_buf_snap_t *ssnap = atomic_load_explicit(&sd->buf_snap, memory_order_acquire);
    const kont_gpu_buf_snap_t *dsnap = atomic_load_explicit(&dd->buf_snap, memory_order_acquire);
    if (ssnap && sb < ssnap->n_bufs && ssnap->entries[sb].live &&
        dsnap && db < dsnap->n_bufs && dsnap->entries[db].live &&
        ssnap->entries[sb].contents && dsnap->entries[db].contents) {
        uint64_t slen = ssnap->entries[sb].length;
        uint64_t dlen = dsnap->entries[db].length;
        if (so > slen || nb > slen - so || doff > dlen || nb > dlen - doff) return -3;
        if (nb > 0ULL) {
            memcpy((uint8_t *)dsnap->entries[db].contents + doff,
                   (const uint8_t *)ssnap->entries[sb].contents + so,
                   (size_t)nb);
        }
        return 0;
    }
    id<MTLBuffer> sbuf = nil, dbuf = nil;
    pthread_rwlock_rdlock(&sd->lock);
    if (sb < sd->n_bufs && sd->buf_states[sb] == KONT_SLOT_LIVE) sbuf = sd->bufs[sb];
    pthread_rwlock_unlock(&sd->lock);
    pthread_rwlock_rdlock(&dd->lock);
    if (db < dd->n_bufs && dd->buf_states[db] == KONT_SLOT_LIVE) dbuf = dd->bufs[db];
    pthread_rwlock_unlock(&dd->lock);
    if (!sbuf || !dbuf) return -2;
    if (so > (uint64_t)sbuf.length || nb > (uint64_t)sbuf.length - so ||
        doff > (uint64_t)dbuf.length || nb > (uint64_t)dbuf.length - doff) return -3;
    @autoreleasepool {
        id<MTLCommandBuffer> cb = [dd->queue commandBuffer];
        id<MTLBlitCommandEncoder> bl = [cb blitCommandEncoder];
        [bl copyFromBuffer:sbuf sourceOffset:(NSUInteger)so
                  toBuffer:dbuf destinationOffset:(NSUInteger)doff size:(NSUInteger)nb];
        [bl endEncoding];
        [cb commit];
        [cb waitUntilCompleted];
        return (cb.status == MTLCommandBufferStatusCompleted) ? 0 : -4;
    }
}

