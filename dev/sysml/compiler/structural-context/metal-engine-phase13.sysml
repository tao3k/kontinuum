// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumMetalEnginePhase13 {
    private import ScalarValues::*;
    private import Kontinuum::KontinuumInvariant;

    requirement <'REQ-PHASE13-FLASH-SEQFMA-FENCE'> phase13FlashSeqFmaAndFence : 'KontinuumInvariant' {
        doc /* Phase 13 pure-engine Metal invariants: (1) Bank-conflict-free Zero-MMA Sequential-FMA FlashGQA kernels (`1row_4sg_seqfma_{d64,d128}`, `cow2_8sg_seqfma_d128`) MUST be gated by startup 0-ULP silicon verification (`seqfma_0ulp_verified`) and restricted to decode/non-uniform batches while keeping uniform chunked prefill on hardware MMA; (2) Hardware `MTLSharedEvent` completion wakeup on a `QOS_CLASS_USER_INTERACTIVE` queue uses atomic single-leave fallback on `addCompletedHandler:` and keeps `kont_metal_ticket_status` strictly non-blocking so Gambit multicore GC safepoints and HTTP 503 backpressure stay below the 50 ms SLO; (3) All `csrc/metal/{shaders,runtime,exec}/` modules stay under 1,000 lines. */
    }

    part def Phase13MetalEngineContract {
        attribute seqfmaStartupVerified : Boolean;
        attribute flashGqaZeroUlpParity : Boolean;
        attribute prefillUsesHardwareMma : Boolean;
        attribute sharedEventUiQosWake : Boolean;
        attribute atomicSingleLeaveFallback : Boolean;
        attribute statusCheckNonBlocking : Boolean;
        attribute unretainedCbDrainedOnDestroy : Boolean;
        attribute maxMetalFileLines : Integer;
        attribute median503BackpressureMs : Integer;
    }

    calc def Phase13EngineAdmitted {
        in c : Phase13MetalEngineContract;
        return : Boolean =
            c.seqfmaStartupVerified and
            c.flashGqaZeroUlpParity and
            c.prefillUsesHardwareMma and
            c.sharedEventUiQosWake and
            c.atomicSingleLeaveFallback and
            c.statusCheckNonBlocking and
            c.unretainedCbDrainedOnDestroy and
            c.maxMetalFileLines < 1000 and
            c.median503BackpressureMs < 50;
    }

    part admittedPhase13MetalEngine : Phase13MetalEngineContract {
        attribute :>> seqfmaStartupVerified = true;
        attribute :>> flashGqaZeroUlpParity = true;
        attribute :>> prefillUsesHardwareMma = true;
        attribute :>> sharedEventUiQosWake = true;
        attribute :>> atomicSingleLeaveFallback = true;
        attribute :>> statusCheckNonBlocking = true;
        attribute :>> unretainedCbDrainedOnDestroy = true;
        attribute :>> maxMetalFileLines = 878;
        attribute :>> median503BackpressureMs = 17;
    }

    part rejectedBlockingStatusStall : Phase13MetalEngineContract {
        attribute :>> seqfmaStartupVerified = true;
        attribute :>> flashGqaZeroUlpParity = true;
        attribute :>> prefillUsesHardwareMma = true;
        attribute :>> sharedEventUiQosWake = true;
        attribute :>> atomicSingleLeaveFallback = true;
        attribute :>> statusCheckNonBlocking = false;
        attribute :>> unretainedCbDrainedOnDestroy = true;
        attribute :>> maxMetalFileLines = 878;
        attribute :>> median503BackpressureMs = 142;
    }

    part rejectedUnverifiedFlashSeqFma : Phase13MetalEngineContract {
        attribute :>> seqfmaStartupVerified = false;
        attribute :>> flashGqaZeroUlpParity = true;
        attribute :>> prefillUsesHardwareMma = true;
        attribute :>> sharedEventUiQosWake = true;
        attribute :>> atomicSingleLeaveFallback = true;
        attribute :>> statusCheckNonBlocking = true;
        attribute :>> unretainedCbDrainedOnDestroy = true;
        attribute :>> maxMetalFileLines = 878;
        attribute :>> median503BackpressureMs = 17;
    }

    part rejectedMonolithicMetalFile : Phase13MetalEngineContract {
        attribute :>> seqfmaStartupVerified = true;
        attribute :>> flashGqaZeroUlpParity = true;
        attribute :>> prefillUsesHardwareMma = true;
        attribute :>> sharedEventUiQosWake = true;
        attribute :>> atomicSingleLeaveFallback = true;
        attribute :>> statusCheckNonBlocking = true;
        attribute :>> unretainedCbDrainedOnDestroy = true;
        attribute :>> maxMetalFileLines = 2773;
        attribute :>> median503BackpressureMs = 17;
    }

    calc def Phase13FlashAndFenceBoundary {
        return : Boolean =
            Phase13EngineAdmitted(admittedPhase13MetalEngine) and
            not Phase13EngineAdmitted(rejectedBlockingStatusStall) and
            not Phase13EngineAdmitted(rejectedUnverifiedFlashSeqFma) and
            not Phase13EngineAdmitted(rejectedMonolithicMetalFile);
    }
}
