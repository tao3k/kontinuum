// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Executable Architecture Contract:
//   Boundary A — Multi-Actor Epistemic Admission, SRFI-226 Delimited
//   Continuation Preemption, Epoch-Paced Seqlock Writers, and Global
//   120Hz Host VSync FrameQuantumBank.

package KontinuumMultiActorEpistemicAdmissionQos {
    private import ScalarValues::*;

    part def GlobalFrameQuantumBank {
        attribute yuanxuNamespace : String = "Server.scheduler-plane";
        attribute vsyncPeriodUs : Integer = 8333;
        attribute uiReserveUs : Integer = 2500;
        attribute slcGuardUs : Integer = 1833;
        attribute frameGpuBankUs : Integer = 4000;
        attribute fgReserveUs : Integer = 2500;
        attribute bgSurplusCapUs : Integer = 1500;
        attribute maxSingleQuantumUs : Integer = 1500;
    }

    part def DelimitedPreemptionArena {
        attribute yuanxuNamespace : String = "Server.delimited-control";
        attribute featureMount : String = "+preemption";
        attribute maxParkedSlots : Integer = 4;
        attribute maxParkedBytesKib : Integer = 1024;
        attribute overflowPolicyCancelCleanly : Boolean = true;
        attribute preemptDuringLeafCommitForbidden : Boolean = true;
    }

    part def EpochPacedSlabWriterGovernor {
        attribute yuanxuNamespace : String = "Runtime.emmu";
        attribute featureMount : String = "+scheme-pure-boundary";
        attribute maxWritesPerProbeWindow : Integer = 1;
        attribute fgSeqlockRetryCap : Integer = 8;
        attribute leafCommitMaxUs : Integer = 2;
        attribute zeroSpuriousL3Escalation : Boolean = true;
    }

    part def MicroQuantumGpuDispatcher {
        attribute yuanxuNamespace : String = "Kernel.tile-schedule";
        attribute featureMount : String = "+roofline-tile-engine";
        attribute localCapAloneInsufficient : Boolean = true;
        attribute globalBankCheckMandatory : Boolean = true;
    }

    part def EpistemicAdmissionBroker {
        attribute yuanxuNamespace : String = "Server.epistemic-plane";
        attribute bgBlockedWhenFgWaiting : Boolean = true;
        attribute bgBlockedUnderHostPressure : Boolean = true;
        attribute calmSurplusLivenessGuaranteed : Boolean = true;
    }

    part def MultiActorEpistemicAdmissionSystem {
        part frameBank : GlobalFrameQuantumBank;
        part preemptionArena : DelimitedPreemptionArena;
        part writerGovernor : EpochPacedSlabWriterGovernor;
        part gpuDispatcher : MicroQuantumGpuDispatcher;
        part admissionBroker : EpistemicAdmissionBroker;
    }

    requirement <'REQ-MAEA-1'> GlobalFrameQuantumBankRequirement {
        doc /* Server.scheduler-plane MUST enforce a global per-VSync FrameQuantumBank
             * (`fgUsed + bgUsed <= 4000 us`) across ALL concurrent actors rather than
             * per-actor local caps alone, preserving `>= 2500 us` WindowServer UI
             * composition margin and `>= 1833 us` SLC guard inside the `8333 us` 120Hz frame. */
    }

    requirement <'REQ-MAEA-2'> StrictForegroundIsolationRequirement {
        doc /* Server.epistemic-plane and Server.scheduler-plane MUST grant background
             * condensation or speculative actors strictly `0 us` GPU budget whenever
             * `fgWaiting > 0` OR `hostPressure > 0`, while capping background surplus
             * at `frameGpuBankUs - fgReserveUs` (`1500 us`). */
    }

    requirement <'REQ-MAEA-3'> EpochPacedSeqlockWriterRequirement {
        doc /* Runtime.emmu MUST pace background slab writes to `<= 1` commit per foreground
             * probe window so foreground L0 probes complete in `<= 2` retries (well within
             * `seqlockRetryCap = 8`) with `0` spurious L3 DRAM escalations. */
    }

    requirement <'REQ-MAEA-4'> BoundedContinuationPreemptionArenaRequirement {
        doc /* Server.delimited-control +preemption MUST cap parked background SRFI-226
             * continuations at `<= 4` slots and `<= 1024 KiB`, cleanly cancelling overflow
             * speculative branches with zero slab mutation to prevent STW-GC storms. */
    }

    requirement <'REQ-MAEA-5'> NonPreemptibleLeafAndLatencyBoundRequirement {
        doc /* Slab compilation MUST execute off-slab in preemptible Scheme code; only the
             * O(1) Seqlock flip and word store (`<= 2 us`, zero loops) runs non-preemptibly,
             * bounding foreground preemption latency to `<= 1502 us` (`< 20%` of VSync). */
    }

    calc def AuditMultiActorAdmissionQos {
        in vsyncUs : Integer;
        in uiReserveUs : Integer;
        in slcGuardUs : Integer;
        in frameGpuBankUs : Integer;
        in fgReserveUs : Integer;
        in bgSurplusCapUs : Integer;
        in maxQuantumUs : Integer;
        in maxWritesPerWindow : Integer;
        in retryCap : Integer;
        in leafMaxUs : Integer;
        in maxParkedSlots : Integer;
        in maxParkedKib : Integer;
        in globalBankMandatory : Boolean;
        in cancelOnArenaFull : Boolean;
        in leafPreemptForbidden : Boolean;
        return ok : Boolean =
            (frameGpuBankUs + uiReserveUs + slcGuardUs <= vsyncUs) and
            (bgSurplusCapUs == frameGpuBankUs - fgReserveUs) and
            (maxQuantumUs <= 1500) and
            (maxWritesPerWindow <= 1) and
            (maxWritesPerWindow + 1 <= retryCap) and
            (maxQuantumUs + leafMaxUs <= 1502) and
            (maxParkedSlots <= 4) and
            (maxParkedKib <= 1024) and
            globalBankMandatory and
            cancelOnArenaFull and
            leafPreemptForbidden;
    }

    calc def Audit {
        return ok : Boolean = AuditMultiActorAdmissionQos(
            8333,
            2500,
            1833,
            4000,
            2500,
            1500,
            1500,
            1,
            8,
            2,
            4,
            1024,
            true,
            true,
            true
        );
    }
}
