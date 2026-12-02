// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumSpecExecAndTreeRepair {
    private import ScalarValues::*;

    /* Executing ModelSpec Graph IR, Live FastCommodity MPS
     * Activation, and Batched Multi-Branch Shared-Prefix SRFI-226 + Byte-DFA +
     * O(1) COW Tree-Race & Zero-Stall Per-Branch Rollback. */

    part def SpecDrivenBackendContract {
        attribute specDerivedAtCtxCreate : Boolean;
        attribute layerLoopWalksOpSchedule : Boolean;
        attribute zeroFamilyNameDispatch : Boolean;
        attribute fastModeRegistersMpsExt : Boolean;
        attribute auditModeExternalDispatches : Integer;
        attribute realModelFp16ParityOk : Boolean;
    }

    part def BatchedTreeRepairContract {
        attribute branchCount : Integer;
        attribute promptPrefillCount : Integer;
        attribute reprefilledPromptTokens : Integer;
        attribute siblingIsolatedOnAbort : Boolean;
        attribute uniqueAtomicCasWinner : Boolean;
        attribute loserSlabsReclaimedImmediately : Boolean;
        attribute liveSlabsAfterFinish : Integer;
        attribute zeroThreadSleep : Boolean;
    }

    calc def SpecTreeRepairAdmitted {
        in specAtCreate : Boolean;
        in walksOpSched : Boolean;
        in zeroFamDispatch : Boolean;
        in fastRegMps : Boolean;
        in auditExtDispatches : Integer;
        in fp16ParityOk : Boolean;
        in branchCount : Integer;
        in prefillCount : Integer;
        in reprefillToks : Integer;
        in siblingIsolated : Boolean;
        in uniqueWinner : Boolean;
        in losersReclaimed : Boolean;
        in liveSlabsDone : Integer;
        in zeroSleep : Boolean;
        return ok : Boolean =
            specAtCreate
            and walksOpSched
            and zeroFamDispatch
            and fastRegMps
            and (auditExtDispatches == 0)
            and fp16ParityOk
            and (branchCount >= 2)
            and (prefillCount == 1)
            and (reprefillToks == 0)
            and siblingIsolated
            and uniqueWinner
            and losersReclaimed
            and (liveSlabsDone == 0)
            and zeroSleep;
    }

    part def SpecTreeRepairBoundary {
        part specExec : SpecDrivenBackendContract {
            attribute redefines specDerivedAtCtxCreate = true;
            attribute redefines layerLoopWalksOpSchedule = true;
            attribute redefines zeroFamilyNameDispatch = true;
            attribute redefines fastModeRegistersMpsExt = true;
            attribute redefines auditModeExternalDispatches = 0;
            attribute redefines realModelFp16ParityOk = true;
        }
        part treeRepair : BatchedTreeRepairContract {
            attribute redefines branchCount = 4;
            attribute redefines promptPrefillCount = 1;
            attribute redefines reprefilledPromptTokens = 0;
            attribute redefines siblingIsolatedOnAbort = true;
            attribute redefines uniqueAtomicCasWinner = true;
            attribute redefines loserSlabsReclaimedImmediately = true;
            attribute redefines liveSlabsAfterFinish = 0;
            attribute redefines zeroThreadSleep = true;
        }
        attribute admitted : Boolean = SpecTreeRepairAdmitted(
            specExec.specDerivedAtCtxCreate,
            specExec.layerLoopWalksOpSchedule,
            specExec.zeroFamilyNameDispatch,
            specExec.fastModeRegistersMpsExt,
            specExec.auditModeExternalDispatches,
            specExec.realModelFp16ParityOk,
            treeRepair.branchCount,
            treeRepair.promptPrefillCount,
            treeRepair.reprefilledPromptTokens,
            treeRepair.siblingIsolatedOnAbort,
            treeRepair.uniqueAtomicCasWinner,
            treeRepair.loserSlabsReclaimedImmediately,
            treeRepair.liveSlabsAfterFinish,
            treeRepair.zeroThreadSleep
        );
    }
}
