// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ProfileDemandRepairClause {
    private import ScalarValues::*;
    private import Kontinuum::*;
    private import ProfileRepairPortfolio::*;
    private import ProfileRepairHome::*;
    requirement def RepairAtDemand :> KontinuumInvariant {
        doc /* The source publishes a snapshot with its family invalidation fence.
               Coverage uncertainty fences the family. A delayed ASCENT index blocks admission.
               InferenceProfiles resolves proposed order against the existing Interface and C4
               identities. ASCENT qualifies the governed menu and its prices. Gerbil coalesces
               live demand by ticket and keeps wait registrations separate. Home rechecks after
               arming and validates current authority at the consumer's point of use. */
    }
    dependency profile from kontinuumEngine::profilesPlane::inferenceProfiles to RepairAtDemand;
    dependency graph from kontinuumEngine::compilerPlane::c4GraphKv to RepairAtDemand;
    dependency eligibility from kontinuumEngine::compilerPlane::ascentScheduler to RepairAtDemand;
    dependency adoption from kontinuumEngine::runtimePlane::fiberScheduler to RepairAtDemand;
    calc def Acceptance {
        return : Boolean;
        CanRetainEpoch(true,true,true) and not CanRetainEpoch(false,true,true) and
        not CanRetainEpoch(true,true,false) and
        CanReplaceRepair(true,true,2,1) and not CanReplaceRepair(false,true,2,1) and
        not CanReplaceRepair(true,false,2,1) and not CanReplaceRepair(true,true,2,3) and
        CanRankFirst(true,0,0) and not CanRankFirst(true,10,2) and not CanRankFirst(false,1,1) and
        RankingPaysOnTrial(3,3,2) and not RankingPaysOnTrial(3,3,3) and
        CanBuyForFirmDemand(true,true,true,10,10) and not CanBuyForFirmDemand(true,true,true,8,10) and
        not CanBuyForFirmDemand(true,false,true,10,10) and not CanBuyForFirmDemand(true,true,false,10,10) and
        CanDispatchResult(true,true,true,3,3,2,2,true,true) and
        not CanDispatchResult(true,true,true,3,2,1,1,true,true) and
        not CanDispatchResult(true,true,true,3,3,2,1,true,true) and
        not CanDispatchResult(false,true,true,3,3,2,2,true,true) and
        not CanDispatchResult(true,true,false,3,3,2,2,true,true) and
        not CanDispatchResult(true,true,true,3,3,2,2,false,true) and
        not CanDispatchResult(true,true,true,3,3,2,2,true,false)
    }
}
