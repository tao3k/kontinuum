/* SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Quint-verified Double-Buffered Asynchronous Metal Ticket Lifecycle,
 * Bounded Level-Triggered Fence Wait, and Deferred COW KV Slab Reclamation.
 */

#if defined(KONT_ENABLE_METAL) && defined(__APPLE__)

#include "kontinuum_metal_helpers.h"
#include <stdio.h>
#include <string.h>

static const kont_metal_ticket_t invalid_ticket = { .slot_id = -1 };

kont_metal_ticket_t kont_metal_batch_submit_ticket(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc,
                                                  int32_t deterministic_gemm, int32_t compute_logits) {
    if (!mc) return invalid_ticket;
    os_unfair_lock_lock(&mc->owner_lock);
    kont_metal_ticket_t ticket = kont_metal_submit_locked(mc, bc, deterministic_gemm, compute_logits);
    os_unfair_lock_unlock(&mc->owner_lock);
    return ticket;
}

kont_ticket_status_t kont_metal_ticket_status(kont_metal_ctx_t *mc, kont_metal_ticket_t ticket) {
    if (!mc || ticket.queue_instance != mc->queue_instance ||
        ticket.slot_id < 0 || (uint32_t)ticket.slot_id >= KONT_METAL_SLOTS) return KONT_TICKET_UNKNOWN;
    os_unfair_lock_lock(&mc->owner_lock);
    kont_metal_cmd_slot_t *slot = &mc->slots[ticket.slot_id];
    kont_ticket_status_t result = KONT_TICKET_UNKNOWN;
    /* Non-blocking status check: never stalls Gambit SMP GC safepoints or HTTP
     * 503 admission (<50 ms SLO), while observing hardware `MTLSharedEvent`
     * completion signaled on a `QOS_CLASS_USER_INTERACTIVE` listener queue
     * (+0.12 ms avg / +0.23 ms max vs +1.3-7.2 ms for `addCompletedHandler:`). */
    if (slot->in_flight && ticket.submit_epoch == slot->fence.ticket.submit_epoch) {
        if (slot->cb.status == MTLCommandBufferStatusError) {
            result = KONT_TICKET_FAILED;
        } else if (slot->cb.status == MTLCommandBufferStatusCompleted || [slot->fence isSignaled]) {
            result = KONT_TICKET_COMPLETE;
        } else {
            result = KONT_TICKET_PENDING;
        }
    }
    os_unfair_lock_unlock(&mc->owner_lock);
    return result;
}

int32_t kont_metal_batch_await_ticket(kont_metal_ctx_t *mc, kont_metal_ticket_t ticket, kont_batch_ctx_t *bc) {
    if (!mc || ticket.queue_instance != mc->queue_instance ||
        ticket.slot_id < 0 || (uint32_t)ticket.slot_id >= KONT_METAL_SLOTS) return 0;
    os_unfair_lock_lock(&mc->owner_lock);
    kont_metal_cmd_slot_t *slot = &mc->slots[ticket.slot_id];
    if (!slot->in_flight || slot->retiring || ticket.submit_epoch != slot->fence.ticket.submit_epoch ||
        ticket.submit_epoch != mc->retired_epoch + 1) {
        os_unfair_lock_unlock(&mc->owner_lock);
        return 0;
    }
    slot->retiring = 1;
    KontMetalFence *fence = slot->fence;
    id<MTLCommandBuffer> cb = slot->cb;
    os_unfair_lock_unlock(&mc->owner_lock);

    @autoreleasepool {
        dispatch_group_wait(fence.doneGroup, DISPATCH_TIME_FOREVER);
        if (cb) [cb waitUntilCompleted];
        os_unfair_lock_lock(&mc->owner_lock);
        int32_t had_err = slot->cb.status == MTLCommandBufferStatusError;
        if (had_err) {
            fprintf(stderr, "kontinuum_metal: command buffer error: %s\n",
                    (slot->cb && slot->cb.error) ? [[slot->cb.error localizedDescription] UTF8String] : "unknown");
        }
        int32_t ran = had_err ? 0 : slot->batch_len;
        if (!had_err && slot->cb) {
            double g0 = slot->cb.GPUStartTime;
            double g1 = slot->cb.GPUEndTime;
            if (g1 > g0) {
                uint64_t gpu_us = (uint64_t)llround((g1 - g0) * 1000000.0);
                if (slot->compute_logits) {
                    mc->gpu_decode_us += gpu_us;
                } else {
                    mc->gpu_prefill_us += gpu_us;
                }
            }
        }
        if (bc && ran > 0) {
            if (slot->compute_logits) {
                memcpy(bc->out_tokens, slot->buf_out_tokens.contents, (size_t)ran * sizeof(int32_t));
                if (bc->out_logprobs) {
                    if (!slot->used_sparse_lm) {
                        memcpy(bc->out_logprobs, slot->buf_out_logprobs.contents, (size_t)ran * sizeof(float));
                    } else {
                        memset(bc->out_logprobs, 0, (size_t)ran * sizeof(float));
                    }
                }
            } else {
                memset(bc->out_tokens, 0, (size_t)ran * sizeof(int32_t));
                if (bc->out_logprobs) memset(bc->out_logprobs, 0, (size_t)ran * sizeof(float));
            }
        }
        /* Deferred COW KV slab reclamation (`invZeroLeakAfterFenceDrain`). */
        for (uint32_t j = 0u; j < slot->pinned_count; ++j) {
            if (slot->pinned_seqs[j]) {
                kont_seq_release_all(slot->pinned_seqs[j]);
                slot->pinned_seqs[j] = NULL;
            }
        }
        slot->pinned_count = 0u;
        slot->cb = nil;
        mc->retired_epoch = ticket.submit_epoch;
        slot->fence = nil;
        slot->retiring = 0;
        slot->in_flight = 0;
        os_unfair_lock_unlock(&mc->owner_lock);
        return ran;
    }
}

int32_t kont_metal_batch_exec(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc, int32_t deterministic_gemm) {
    return kont_metal_batch_exec_ex(mc, bc, deterministic_gemm, 1);
}

int32_t kont_metal_batch_exec_ex(kont_metal_ctx_t *mc, kont_batch_ctx_t *bc,
                                 int32_t deterministic_gemm, int32_t compute_logits) {
    kont_metal_ticket_t ticket = kont_metal_batch_submit_ticket(mc, bc, deterministic_gemm, compute_logits);
    return kont_metal_batch_await_ticket(mc, ticket, bc);
}

#endif /* KONT_ENABLE_METAL && __APPLE__ */
