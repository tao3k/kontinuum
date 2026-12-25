// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ProfileEvidenceSearchClause {
    private import ScalarValues::*;
    private import Kontinuum::*;
    private import ProfileEvidenceSearch::*;
    requirement def AdaptiveProfileEvidence :> KontinuumInvariant {
        doc /* The proposer supplies alternative values and may suggest a probe
           tree. InferenceProfiles fixes the validated menu and incumbent.
           ASCENT certifies the route, full effects and safe optimal leaves.
           Each in-scope Gerbil continuation can await the next qualified
           receipt. Recheck scope and grants at delivery. Missing observations
           leave a partial result. Publication belongs to the active trial owner. */
    }
    dependency menu from kontinuumEngine::profilesPlane::inferenceProfiles to AdaptiveProfileEvidence;
    dependency proves from kontinuumEngine::compilerPlane::ascentScheduler to AdaptiveProfileEvidence;
    dependency observes from kontinuumEngine::runtimePlane::batchCoalescer to AdaptiveProfileEvidence;
    dependency awaits from kontinuumEngine::runtimePlane::fiberScheduler to AdaptiveProfileEvidence;
    calc def Acceptance {
        return : Boolean;
        attribute route : Boolean = MayUseRegion(true,true,true,true,true,true);
        attribute safeWin : Boolean = InferenceProfileFeedback::Decision(true,3,0,true,3,1,0) == 1;
        route and safeWin and CommonWinner(2,2) and not CommonWinner(3,2) and not CommonWinner(0,0) and
        not MayUseRegion(true,false,true,true,true,true) and not MayUseRegion(true,true,false,true,true,true) and
        not MayUseRegion(true,true,true,true,false,true) and not MayUseRegion(true,true,true,true,true,false) and
        BranchCost(1,2,3) == 4 and BranchCost(1,0,-1) == -1 and
        not Pays(64,1,3,189,0,1) and Pays(64,1,3,189,0,2) and not Pays(64,1,3,0,189,2) and
        InferenceProfileFeedback::OwnsTrial(42,42,8,8,11,11) and
        not InferenceProfileFeedback::OwnsTrial(42,43,8,8,11,11) and
        not ProfileServiceFeedbackClause::MayProbe(true,false,true,100,20,109,120,3,6,3)
    }
}
