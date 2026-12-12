/*
 * SPDX-FileCopyrightText: 2026 tao3k team and Contributors
 * SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
 *
 * Namespace: SysML.Server.ActorProtocol
 * Feature:   ActorTransportStageProtocol
 */

package ActorTransportStageProtocol {
  private import ScalarValues::*;

  requirement def ZeroCondvarTreiberSlabStageRequirement {
    doc /* REQ-NATSP-1: `server/actor-protocol/pd-slab-stage.ss` replaces per-stream
         * mutexes and condition variables with a sealed `final: #t` inline-atomic
         * Treiber slab stack (`slabs-slot` holding either an open list or the
         * unique closed sentinel) and single-CAS push-vs-steal/purge transitions,
         * releasing late arrivals immediately with zero buffer leaks. */
  }

  requirement def NativeCompletionSlabRendezvousRequirement {
    doc /* REQ-NATSP-2: Blocking `pd-slab-stage-take!` coordinates with concurrent
         * slab producers via Dekker `seq_cst` inline `count-slot`/`expected-slot`
         * ordering and Gerbil-Actor's zero-allocation 4-state `:std/sync/completion`
         * (`%completion-wait-deadline!`), while keeping global `live-count >= 0`
         * across every interleaving. */
  }

  requirement def NativeTxWriterActorWakeupRequirement {
    doc /* REQ-NATSP-3: `server/actor-protocol/ensemble-peer-tx.ss` spawns each
         * per-peer TX coalescing writer as a native Gerbil-Actor `:std/actor`
         * (`spawn/actor` with `ActorState` adaptive `inbox-seq` spin-before-park)
         * and replaces `tx-mu`/`tx-cv` with single-winner `tx-sleeping-slot`
         * (`1 -> 0` SeqCst CAS) mailbox wakeup via `thread-send-fast!` and
         * `mailbox-take-deadline!` / `mailbox-take-nonblocking!`. */
  }

  requirement def CacheLineIsolatedPeerChannelAndCompletionDrainRequirement {
    doc /* REQ-NATSP-4: `peer-channel` stores all hot TX and waiter state fields
         * as 128-byte cache-line-isolated inline MOP atomic slots (`struct-atomic-*`)
         * instead of heap-allocated `atomic-fxbox` wrappers, and `close-data-channel!`
         * awaits pre-close in-flight producers via a native `:std/sync/completion`
         * (`inflight-done`) while preserving exact-once graceful drain on double close. */
  }

  requirement def NativeAdaptiveSpinCompanionFastLanesRequirement {
    doc /* REQ-NATSP-5: `server/actor-protocol/engine-fast-lanes.ss` runs `<aname>/kv`
         * and `<aname>/ctrl` companion actors as native `:std/actor` (`spawn/actor`)
         * with `mailbox-take-deadline!` + `mailbox-take-nonblocking!` burst drain,
         * eliminating condition variables across all 65 files of `server/actor-protocol/`. */
  }

  requirement def DualFormalVerificationAndFanoutBenchmarkRequirement {
    doc /* REQ-NATSP-6: Unbounded slab-stage conservation, non-negative live
         * accounting, and TX pre-close inflight fence invariants are mechanized in
         * Lean 4 on `tao3k/lean-poo`; bounded fine-grained multi-Actor interleavings
         * are checked in Quint with zero duplicated proof obligations; compiled
         * 12-core fan-out stress and `Std.Testing` PBT/complexity/bench verify zero
         * leaks, zero condition variables in `server/actor-protocol/`, and
         * `RAW_MUTEX_REPO_WIDE_19_TREES=0`. */
  }

  part def InlineAtomicPdSlabStage {
    doc /* Zero-mutex zero-condvar inline-atomic Treiber KV-slab stage
         * (`server/actor-protocol/pd-slab-stage.ss`). */
  }

  part def NativeEnsemblePeerTxActor {
    doc /* Native `:std/actor` per-peer TX coalescing writer and cache-line-isolated
         * `peer-channel` (`server/actor-protocol/ensemble-peer-tx.ss` and
         * `server/actor-protocol/ensemble-host.ss`). */
  }

  part def NativeAdaptiveSpinCompanionLanes {
    doc /* Native `spawn/actor` adaptive-spin `<aname>/kv` and `<aname>/ctrl`
         * companion lanes (`server/actor-protocol/engine-fast-lanes.ss`). */
  }

  part def NativeActorTransportStageSystem {
    part slabStage      : InlineAtomicPdSlabStage;
    part peerTxActor    : NativeEnsemblePeerTxActor;
    part companionLanes : NativeAdaptiveSpinCompanionLanes;

    requirement reqNatspTreiberSlab    : ZeroCondvarTreiberSlabStageRequirement;
    requirement reqNatspComplRendez    : NativeCompletionSlabRendezvousRequirement;
    requirement reqNatspTxActorWake    : NativeTxWriterActorWakeupRequirement;
    requirement reqNatspPeerChannel    : CacheLineIsolatedPeerChannelAndCompletionDrainRequirement;
    requirement reqNatspCompanionLanes : NativeAdaptiveSpinCompanionFastLanesRequirement;
    requirement reqNatspDualFormal     : DualFormalVerificationAndFanoutBenchmarkRequirement;

    satisfy reqNatspTreiberSlab    by slabStage;
    satisfy reqNatspComplRendez    by slabStage;
    satisfy reqNatspTxActorWake    by peerTxActor;
    satisfy reqNatspPeerChannel    by peerTxActor;
    satisfy reqNatspCompanionLanes by companionLanes;
    satisfy reqNatspDualFormal     by peerTxActor;
  }
}
