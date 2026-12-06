// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Sibling SysML v2 Formal Contract Package for Phase 50+ Epistemic DAG &
// Pluggable Judge Control Plane (`REQ-IDWR-47+`).
// Split cleanly from `idwr-phase6-delimited-serving.sysml` (`741L`) so every
// SysML specification stays `< 800L`.

package KontinuumIdwrPhase7EpistemicDag {
    private import ScalarValues::*;

    requirement def <'REQ-IDWR-47'> EpistemicJudgeAutomergeRequirement {
        doc /* Phase 50: Pluggable Live `EpistemicBranchJudge.` Driving Adaptive
             * `abort-current-continuation` Pruning & Winner Selection inside COW
             * Multi-Shot DAG Auto-Merge (`server/delimited-control/dag-auto-merge.ss`,
             * `server/delimited-control/http-session-routes.ss`). Must evaluate live
             * probe telemetry against `pruneThresholdMilli`, dynamically prune any
             * branch with `confMilli < pruneThresholdMilli`, select & merge the
             * highest-confidence surviving winner (`winnerConfMilli >= pruneThresholdMilli`),
             * and uphold `active_big <= 1`, `0 MB` Coordinator GPU, and `0` NaN/Inf. */
    }

    part def EpistemicJudgeAutomergeContract {
        attribute pruneThresholdMilli : Integer;
        attribute prunedBranchConfMilli : Integer;
        attribute winnerBranchConfMilli : Integer;
        attribute adaptivePrunedCount : Integer;
        attribute tokensSavedByJudge : Integer;
        attribute winnerMergedOk : Integer;
        attribute maxActiveBigModels : Integer;
        attribute coordGpuMb : Integer;
        attribute totalNanInf : Integer;
    }

    calc def EpistemicJudgeAutomergeAdmitted {
        in c : EpistemicJudgeAutomergeContract;
        return ok : Boolean =
            c.pruneThresholdMilli >= 100 and c.pruneThresholdMilli <= 950 and
            c.prunedBranchConfMilli < c.pruneThresholdMilli and
            c.winnerBranchConfMilli >= c.pruneThresholdMilli and
            c.winnerBranchConfMilli > c.prunedBranchConfMilli and
            c.winnerBranchConfMilli <= 1000 and
            c.adaptivePrunedCount >= 1 and
            c.tokensSavedByJudge >= 4 and
            c.winnerMergedOk == 1 and
            c.maxActiveBigModels <= 1 and
            c.coordGpuMb == 0 and
            c.totalNanInf == 0;
    }

    part admittedStrictJudgeQwenWinner : EpistemicJudgeAutomergeContract {
        attribute :>> pruneThresholdMilli = 650;
        attribute :>> prunedBranchConfMilli = 420;
        attribute :>> winnerBranchConfMilli = 910;
        attribute :>> adaptivePrunedCount = 1;
        attribute :>> tokensSavedByJudge = 8;
        attribute :>> winnerMergedOk = 1;
        attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0;
        attribute :>> totalNanInf = 0;
    }

    part admittedCustomPluggableJudge : EpistemicJudgeAutomergeContract {
        attribute :>> pruneThresholdMilli = 700;
        attribute :>> prunedBranchConfMilli = 510;
        attribute :>> winnerBranchConfMilli = 880;
        attribute :>> adaptivePrunedCount = 2;
        attribute :>> tokensSavedByJudge = 16;
        attribute :>> winnerMergedOk = 1;
        attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0;
        attribute :>> totalNanInf = 0;
    }

    part rejectedJudgeIgnoreThreshold : EpistemicJudgeAutomergeContract {
        attribute :>> pruneThresholdMilli = 650;
        attribute :>> prunedBranchConfMilli = 720;
        attribute :>> winnerBranchConfMilli = 910;
        attribute :>> adaptivePrunedCount = 1;
        attribute :>> tokensSavedByJudge = 8;
        attribute :>> winnerMergedOk = 1;
        attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0;
        attribute :>> totalNanInf = 0;
    }

    part rejectedJudgeSkipAdaptivePrune : EpistemicJudgeAutomergeContract {
        attribute :>> pruneThresholdMilli = 650;
        attribute :>> prunedBranchConfMilli = 420;
        attribute :>> winnerBranchConfMilli = 910;
        attribute :>> adaptivePrunedCount = 0;
        attribute :>> tokensSavedByJudge = 0;
        attribute :>> winnerMergedOk = 1;
        attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0;
        attribute :>> totalNanInf = 0;
    }

    part rejectedJudgePickLoser : EpistemicJudgeAutomergeContract {
        attribute :>> pruneThresholdMilli = 650;
        attribute :>> prunedBranchConfMilli = 420;
        attribute :>> winnerBranchConfMilli = 910;
        attribute :>> adaptivePrunedCount = 1;
        attribute :>> tokensSavedByJudge = 8;
        attribute :>> winnerMergedOk = 0;
        attribute :>> maxActiveBigModels = 1;
        attribute :>> coordGpuMb = 0;
        attribute :>> totalNanInf = 0;
    }

    calc def Audit {
        return ok : Boolean =
            EpistemicJudgeAutomergeAdmitted(c = admittedStrictJudgeQwenWinner) and
            EpistemicJudgeAutomergeAdmitted(c = admittedCustomPluggableJudge) and
            not EpistemicJudgeAutomergeAdmitted(c = rejectedJudgeIgnoreThreshold) and
            not EpistemicJudgeAutomergeAdmitted(c = rejectedJudgeSkipAdaptivePrune) and
            not EpistemicJudgeAutomergeAdmitted(c = rejectedJudgePickLoser);
    }
}
