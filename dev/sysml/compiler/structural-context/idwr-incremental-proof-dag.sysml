// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Kontinuum IDWR Structural Context — Feature Namespace: Incremental Proof DAG
// (dirty-cone selective re-verification, O(k log N) WitnessTree surgical patching,
//  and dynamic epistemic DAG maintenance).

package KontinuumIdwrIncrementalProofDag {
    private import ScalarValues::*;

    // -----------------------------------------------------------------------
    // Incremental Dirty-Cone Selective Re-Verification & WitnessTree Patching
    // -----------------------------------------------------------------------
    requirement <'REQ-IDWR-56'> IncrementalDirtyConeReverifyContractRequirement {
        doc /* Given validated invalidated seed node key(s) in a multi-branch proof-carrying
             * session DAG, POST /v1/sessions/reverify-cone and CLI /reverify-cone compute
             * the exact minimal transitive dirty cone via :std/algorithm/graph
             * compact-graph-dirty-cone, preserve all clean prefix and unrelated branch nodes
             * with zero redundant re-execution, perform O(k log N) structural-sharing
             * witness-tree-update leaf patching whose witness-tree-diff matches the exact
             * dirty-cone ordinals, re-verify only the dirty cone via zero-RAM-park dual
             * formal oracle + ProofOracleCache., reject unknown seeds fail-closed (400),
             * and stream live SSE frames + [DONE] under active_big <= 1. */
    }

    part def IncrementalDirtyConeReverifyContract {
        attribute dirtyConeNodes : Integer;
        attribute cleanNodesPreserved : Integer;
        attribute witnessPatchExact : Integer;
        attribute reverifiedCertOk : Integer;
        attribute invalidSeedRejected : Integer;
        attribute sseFramesAndDone : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def IncrementalDirtyConeReverifyAdmitted {
        in c : IncrementalDirtyConeReverifyContract;
        return ok : Boolean =
            c.dirtyConeNodes >= 1 and
            c.dirtyConeNodes <= 256 and
            c.cleanNodesPreserved >= 1 and
            c.cleanNodesPreserved <= 256 and
            c.witnessPatchExact == 1 and
            c.reverifiedCertOk == 1 and
            c.invalidSeedRejected == 1 and
            c.sseFramesAndDone == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedSurgicalDirtyConeReverifySse : IncrementalDirtyConeReverifyContract {
        attribute :>> dirtyConeNodes = 2; attribute :>> cleanNodesPreserved = 3;
        attribute :>> witnessPatchExact = 1; attribute :>> reverifiedCertOk = 1;
        attribute :>> invalidSeedRejected = 1; attribute :>> sseFramesAndDone = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part admittedDeepBranchDirtyConeReverify : IncrementalDirtyConeReverifyContract {
        attribute :>> dirtyConeNodes = 4; attribute :>> cleanNodesPreserved = 7;
        attribute :>> witnessPatchExact = 1; attribute :>> reverifiedCertOk = 1;
        attribute :>> invalidSeedRejected = 1; attribute :>> sseFramesAndDone = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedIrevSkipDirtyCone : IncrementalDirtyConeReverifyContract {
        attribute :>> dirtyConeNodes = 0; attribute :>> cleanNodesPreserved = 3;
        attribute :>> witnessPatchExact = 1; attribute :>> reverifiedCertOk = 1;
        attribute :>> invalidSeedRejected = 0; attribute :>> sseFramesAndDone = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedIrevSkipWitnessPatch : IncrementalDirtyConeReverifyContract {
        attribute :>> dirtyConeNodes = 2; attribute :>> cleanNodesPreserved = 3;
        attribute :>> witnessPatchExact = 0; attribute :>> reverifiedCertOk = 0;
        attribute :>> invalidSeedRejected = 1; attribute :>> sseFramesAndDone = 1;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    part rejectedIrevSkipCleanPreserve : IncrementalDirtyConeReverifyContract {
        attribute :>> dirtyConeNodes = 2; attribute :>> cleanNodesPreserved = 0;
        attribute :>> witnessPatchExact = 1; attribute :>> reverifiedCertOk = 1;
        attribute :>> invalidSeedRejected = 1; attribute :>> sseFramesAndDone = 0;
        attribute :>> maxActiveBigModels = 1; attribute :>> coordGpuMb = 0; attribute :>> totalNanInf = 0;
    }

    calc def Audit {
        return ok : Boolean =
            IncrementalDirtyConeReverifyAdmitted(c = admittedSurgicalDirtyConeReverifySse) and
            IncrementalDirtyConeReverifyAdmitted(c = admittedDeepBranchDirtyConeReverify) and
            not IncrementalDirtyConeReverifyAdmitted(c = rejectedIrevSkipDirtyCone) and
            not IncrementalDirtyConeReverifyAdmitted(c = rejectedIrevSkipWitnessPatch) and
            not IncrementalDirtyConeReverifyAdmitted(c = rejectedIrevSkipCleanPreserve);
    }
}
