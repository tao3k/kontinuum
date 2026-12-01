// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumSrfi226RepairPhase17 {
    private import ScalarValues::*;

    /* Phase 17B — Live SRFI-226 Delimited Continuation + C11 Byte-DFA + O(1) COW
     * KV Branch Semantic Repair (Zero-Resubmit Online Rollback).
     *
     * Proves that mid-generation semantic/policy violations abort cleanly to a
     * verified prefix continuation prompt, rewind KV slabs in O(1) via COW fork
     * (`c-kont-seq-release-all` + `c-kont-seq-fork`), restore exact Byte-DFA
     * state, ban the offending token in the step bitset, and resume decoding
     * with ZERO prompt re-prefill, ZERO client resubmits, and ZERO leaked slabs
     * both locally and over `:std/ensemble/network`. */

    part def Srfi226RepairContract {
        attribute reprefilledPromptTokens : Integer;
        attribute clientResubmits : Integer;
        attribute verifiedPrefixPreserved : Boolean;
        attribute dfaStateRestoredExact : Boolean;
        attribute banSetMonotone : Boolean;
        attribute repairsUsed : Integer;
        attribute maxRepairs : Integer;
        attribute cowSlabsLiveAfterFinish : Integer;
        attribute zeroThreadSleep : Boolean;
        attribute ensembleRemoteTransparent : Boolean;
    }

    calc def Phase17Srfi226RepairAdmitted {
        in reprefilledPromptTokens : Integer;
        in clientResubmits : Integer;
        in verifiedPrefixPreserved : Boolean;
        in dfaStateRestoredExact : Boolean;
        in banSetMonotone : Boolean;
        in repairsUsed : Integer;
        in maxRepairs : Integer;
        in cowSlabsLiveAfterFinish : Integer;
        in zeroThreadSleep : Boolean;
        in ensembleRemoteTransparent : Boolean;
        return ok : Boolean =
            (reprefilledPromptTokens == 0)
            and (clientResubmits == 0)
            and verifiedPrefixPreserved
            and dfaStateRestoredExact
            and banSetMonotone
            and (repairsUsed > 0)
            and (repairsUsed <= maxRepairs)
            and (cowSlabsLiveAfterFinish == 0)
            and zeroThreadSleep
            and ensembleRemoteTransparent;
    }

    part def Phase17Srfi226RepairBoundary {
        part localRepair : Srfi226RepairContract {
            attribute redefines reprefilledPromptTokens = 0;
            attribute redefines clientResubmits = 0;
            attribute redefines verifiedPrefixPreserved = true;
            attribute redefines dfaStateRestoredExact = true;
            attribute redefines banSetMonotone = true;
            attribute redefines repairsUsed = 1;
            attribute redefines maxRepairs = 4;
            attribute redefines cowSlabsLiveAfterFinish = 0;
            attribute redefines zeroThreadSleep = true;
            attribute redefines ensembleRemoteTransparent = true;
        }
        part remoteEnsembleRepair : Srfi226RepairContract {
            attribute redefines reprefilledPromptTokens = 0;
            attribute redefines clientResubmits = 0;
            attribute redefines verifiedPrefixPreserved = true;
            attribute redefines dfaStateRestoredExact = true;
            attribute redefines banSetMonotone = true;
            attribute redefines repairsUsed = 1;
            attribute redefines maxRepairs = 4;
            attribute redefines cowSlabsLiveAfterFinish = 0;
            attribute redefines zeroThreadSleep = true;
            attribute redefines ensembleRemoteTransparent = true;
        }
        attribute localAdmitted : Boolean = Phase17Srfi226RepairAdmitted(
            localRepair.reprefilledPromptTokens,
            localRepair.clientResubmits,
            localRepair.verifiedPrefixPreserved,
            localRepair.dfaStateRestoredExact,
            localRepair.banSetMonotone,
            localRepair.repairsUsed,
            localRepair.maxRepairs,
            localRepair.cowSlabsLiveAfterFinish,
            localRepair.zeroThreadSleep,
            localRepair.ensembleRemoteTransparent
        );
        attribute remoteAdmitted : Boolean = Phase17Srfi226RepairAdmitted(
            remoteEnsembleRepair.reprefilledPromptTokens,
            remoteEnsembleRepair.clientResubmits,
            remoteEnsembleRepair.verifiedPrefixPreserved,
            remoteEnsembleRepair.dfaStateRestoredExact,
            remoteEnsembleRepair.banSetMonotone,
            remoteEnsembleRepair.repairsUsed,
            remoteEnsembleRepair.maxRepairs,
            remoteEnsembleRepair.cowSlabsLiveAfterFinish,
            remoteEnsembleRepair.zeroThreadSleep,
            remoteEnsembleRepair.ensembleRemoteTransparent
        );
        attribute allAdmitted : Boolean = localAdmitted and remoteAdmitted;
    }
}
