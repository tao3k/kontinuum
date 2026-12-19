// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for ADR-0192 (Wave-10C):
//   Live Post-Bandwidth Server Execution Spine (`Server.scheduler-plane`
//   `epistemic-frame-scheduler.ss`, `Server.epistemic-plane`
//   `frontier-governance.ss`, `Server.speculative-plane` VSync clamp) and
//   Lock-Sharded Ascent-Calibrated `LineagePoolDrafter.` (`std/algorithms/lineage-pool.ss`).

package PostBandwidthServerSpineProtocols {
    private import ScalarValues::*;

    part def EpistemicFrameSchedulerAudit {
        attribute vsyncFrameUs : Integer;
        attribute bankCapUs : Integer;
        attribute fgUsedUs : Integer;
        attribute bgUsedUs : Integer;
        attribute uiHeadroomUs : Integer;
        attribute sliceMinUs : Integer;
        attribute sliceMaxUs : Integer;
        attribute slcUsedMib : Integer;
        attribute slcCapMib : Integer;
        attribute zeroNewFfi : Boolean;
        attribute zeroSpinWait : Boolean;

        attribute compliant : Boolean =
            (vsyncFrameUs == 8333) and
            (bankCapUs == 4000) and
            (fgUsedUs >= 0) and
            (bgUsedUs >= 0) and
            (fgUsedUs + bgUsedUs <= bankCapUs) and
            (uiHeadroomUs == vsyncFrameUs - (fgUsedUs + bgUsedUs)) and
            (uiHeadroomUs >= 4333) and
            (sliceMinUs == 800) and
            (sliceMaxUs == 1500) and
            (slcUsedMib <= slcCapMib) and
            (slcCapMib == 24) and
            zeroNewFfi and
            zeroSpinWait;
    }

    part def ShardedLineageAndQuarantineBridgeAudit {
        attribute poolLockRank : Integer;
        attribute slotLockRank : Integer;
        attribute maxVsyncTreeWidth : Integer;
        attribute forcedSingletonDrafts : Integer;
        attribute quarantinedLineageDrafts : Integer;
        attribute unverifiedCensorshipBlocked : Boolean;
        attribute witnessedQuarantinePropagated : Boolean;
        attribute atomicCountersLockFree : Boolean;

        attribute compliant : Boolean =
            (poolLockRank < slotLockRank) and
            (maxVsyncTreeWidth <= 16) and
            (forcedSingletonDrafts == 0) and
            (quarantinedLineageDrafts == 0) and
            unverifiedCensorshipBlocked and
            witnessedQuarantinePropagated and
            atomicCountersLockFree;
    }

    part def FrontierGovernanceBridgeAudit {
        attribute maxWaveOps : Integer;
        attribute maxWaveRetries : Integer;
        attribute ecoreAntiDosCapUs : Integer;
        attribute ecoreVerifyUs : Integer;
        attribute tornAstCommits : Integer;
        attribute byzantinePoisonedAdmissions : Integer;
        attribute autonomousGodelianMutations : Integer;
        attribute zeroProdFanoutFilenames : Boolean;

        attribute compliant : Boolean =
            (maxWaveOps <= 16) and
            (maxWaveRetries <= 2) and
            (ecoreAntiDosCapUs == 500) and
            (ecoreVerifyUs <= ecoreAntiDosCapUs) and
            (tornAstCommits == 0) and
            (byzantinePoisonedAdmissions == 0) and
            (autonomousGodelianMutations == 0) and
            zeroProdFanoutFilenames;
    }

    part schedulerWitness : EpistemicFrameSchedulerAudit {
        attribute :>> vsyncFrameUs = 8333;
        attribute :>> bankCapUs = 4000;
        attribute :>> fgUsedUs = 2400;
        attribute :>> bgUsedUs = 500;
        attribute :>> uiHeadroomUs = 5433;
        attribute :>> sliceMinUs = 800;
        attribute :>> sliceMaxUs = 1500;
        attribute :>> slcUsedMib = 21;
        attribute :>> slcCapMib = 24;
        attribute :>> zeroNewFfi = true;
        attribute :>> zeroSpinWait = true;
    }

    part lineageBridgeWitness : ShardedLineageAndQuarantineBridgeAudit {
        attribute :>> poolLockRank = 0;
        attribute :>> slotLockRank = 1;
        attribute :>> maxVsyncTreeWidth = 16;
        attribute :>> forcedSingletonDrafts = 0;
        attribute :>> quarantinedLineageDrafts = 0;
        attribute :>> unverifiedCensorshipBlocked = true;
        attribute :>> witnessedQuarantinePropagated = true;
        attribute :>> atomicCountersLockFree = true;
    }

    part frontierWitness : FrontierGovernanceBridgeAudit {
        attribute :>> maxWaveOps = 16;
        attribute :>> maxWaveRetries = 2;
        attribute :>> ecoreAntiDosCapUs = 500;
        attribute :>> ecoreVerifyUs = 320;
        attribute :>> tornAstCommits = 0;
        attribute :>> byzantinePoisonedAdmissions = 0;
        attribute :>> autonomousGodelianMutations = 0;
        attribute :>> zeroProdFanoutFilenames = true;
    }

    part adversarialVsyncOverflow : EpistemicFrameSchedulerAudit {
        attribute :>> vsyncFrameUs = 8333;
        attribute :>> bankCapUs = 4000;
        attribute :>> fgUsedUs = 3200;
        attribute :>> bgUsedUs = 1200;
        attribute :>> uiHeadroomUs = 3933;
        attribute :>> sliceMinUs = 800;
        attribute :>> sliceMaxUs = 1500;
        attribute :>> slcUsedMib = 28;
        attribute :>> slcCapMib = 24;
        attribute :>> zeroNewFfi = true;
        attribute :>> zeroSpinWait = false;
    }

    part adversarialDeadConeLeak : ShardedLineageAndQuarantineBridgeAudit {
        attribute :>> poolLockRank = 1;
        attribute :>> slotLockRank = 0;
        attribute :>> maxVsyncTreeWidth = 32;
        attribute :>> forcedSingletonDrafts = 4;
        attribute :>> quarantinedLineageDrafts = 6;
        attribute :>> unverifiedCensorshipBlocked = false;
        attribute :>> witnessedQuarantinePropagated = false;
        attribute :>> atomicCountersLockFree = false;
    }

    calc def Audit {
        schedulerWitness.compliant and
        lineageBridgeWitness.compliant and
        frontierWitness.compliant and
        (not adversarialVsyncOverflow.compliant) and
        (not adversarialDeadConeLeak.compliant)
    }
}
