// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumGerbilActorSmpPhase15 {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-PHASE15-GERBIL-ACTOR-GAMBIT-SMP'> gerbilActorAndGambitSmpCore : 'KontinuumInvariant' {
        doc /* Phase 15 Gerbil Actor Protocol Core & Gambit SMP Performance Foundation:
           (1) `kontinuum-serve` exposes a typed distributed/concurrent Gerbil Actor service (`proto:/tao3k/kontinuum/engine/v1`) using `:std/actor` (`LocalActor` zero-hop `DirectReplyPeer` / remote `:std/ensemble` `Handle`), `with-actor-nursery` structured branch supervision (zero orphan actors), and SRFI-226 `with-actor-context` continuation-mark propagation;
           (2) Non-streaming request completion and single-writer COW session reclamation use lock-free `:std/sync/completion` (`completion-try-post!` / `completion-wait!`), eliminating `thread-sleep! 0.005` polling and cross-thread `session-seqs` hash-table data races;
           (3) Hardware `MTLSharedEvent` (`QOS_CLASS_USER_INTERACTIVE`) signals a non-blocking pipe `wake_fd` AFTER release-storing `signaled = 1`, and Gambit SMP parks natively on `##wait-for-io!` (`device-wait-input!`) using drain-then-recheck ordering (zero lost wakeups, zero `thread-sleep!` GPU polling, zero GC safepoint stall, `<50 ms` 503 backpressure SLO). */
    }

    part def Phase15ActorSmpContract {
        attribute typedGerbilActorProtocol : Boolean;
        attribute directReplyCompletionFastPath : Boolean;
        attribute continuationActorContextMarks : Boolean;
        attribute actorNurseryZeroOrphans : Boolean;
        attribute zeroSleepSessionReclaimReceipt : Boolean;
        attribute singleWriterSessionTableOnly : Boolean;
        attribute eventPipeDrainBeforeRecheck : Boolean;
        attribute signalReleaseBeforePipeWrite : Boolean;
        attribute zeroGpuSleepPolling : Boolean;
        attribute median503BackpressureMs : Integer;
    }

    calc def Phase15ActorSmpAdmitted {
        in c : Phase15ActorSmpContract;
        return : Boolean =
            c.typedGerbilActorProtocol and
            c.directReplyCompletionFastPath and
            c.continuationActorContextMarks and
            c.actorNurseryZeroOrphans and
            c.zeroSleepSessionReclaimReceipt and
            c.singleWriterSessionTableOnly and
            c.eventPipeDrainBeforeRecheck and
            c.signalReleaseBeforePipeWrite and
            c.zeroGpuSleepPolling and
            c.median503BackpressureMs < 50;
    }

    part admittedPhase15ActorSmpEngine : Phase15ActorSmpContract {
        attribute :>> typedGerbilActorProtocol = true;
        attribute :>> directReplyCompletionFastPath = true;
        attribute :>> continuationActorContextMarks = true;
        attribute :>> actorNurseryZeroOrphans = true;
        attribute :>> zeroSleepSessionReclaimReceipt = true;
        attribute :>> singleWriterSessionTableOnly = true;
        attribute :>> eventPipeDrainBeforeRecheck = true;
        attribute :>> signalReleaseBeforePipeWrite = true;
        attribute :>> zeroGpuSleepPolling = true;
        attribute :>> median503BackpressureMs = 8;
    }

    part rejectedCrossThreadHashPoll : Phase15ActorSmpContract {
        attribute :>> typedGerbilActorProtocol = true;
        attribute :>> directReplyCompletionFastPath = true;
        attribute :>> continuationActorContextMarks = true;
        attribute :>> actorNurseryZeroOrphans = true;
        attribute :>> zeroSleepSessionReclaimReceipt = false;
        attribute :>> singleWriterSessionTableOnly = false;
        attribute :>> eventPipeDrainBeforeRecheck = true;
        attribute :>> signalReleaseBeforePipeWrite = true;
        attribute :>> zeroGpuSleepPolling = true;
        attribute :>> median503BackpressureMs = 8;
    }

    part rejectedLostWakeupOrdering : Phase15ActorSmpContract {
        attribute :>> typedGerbilActorProtocol = true;
        attribute :>> directReplyCompletionFastPath = true;
        attribute :>> continuationActorContextMarks = true;
        attribute :>> actorNurseryZeroOrphans = true;
        attribute :>> zeroSleepSessionReclaimReceipt = true;
        attribute :>> singleWriterSessionTableOnly = true;
        attribute :>> eventPipeDrainBeforeRecheck = false;
        attribute :>> signalReleaseBeforePipeWrite = false;
        attribute :>> zeroGpuSleepPolling = true;
        attribute :>> median503BackpressureMs = 8;
    }

    part rejectedLegacyGpuSleepPoll : Phase15ActorSmpContract {
        attribute :>> typedGerbilActorProtocol = false;
        attribute :>> directReplyCompletionFastPath = false;
        attribute :>> continuationActorContextMarks = false;
        attribute :>> actorNurseryZeroOrphans = false;
        attribute :>> zeroSleepSessionReclaimReceipt = false;
        attribute :>> singleWriterSessionTableOnly = true;
        attribute :>> eventPipeDrainBeforeRecheck = false;
        attribute :>> signalReleaseBeforePipeWrite = false;
        attribute :>> zeroGpuSleepPolling = false;
        attribute :>> median503BackpressureMs = 17;
    }

    calc def Phase15ActorSmpBoundary {
        return : Boolean =
            Phase15ActorSmpAdmitted(admittedPhase15ActorSmpEngine) and
            not Phase15ActorSmpAdmitted(rejectedCrossThreadHashPoll) and
            not Phase15ActorSmpAdmitted(rejectedLostWakeupOrdering) and
            not Phase15ActorSmpAdmitted(rejectedLegacyGpuSleepPoll);
    }
}
