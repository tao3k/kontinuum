// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ContinuationChoiceEliminationClause {
    private import ScalarValues::*;
    private import Kontinuum::*;
    private import ContinuationChoiceBoundary::*;
    private import ContinuationChoiceElimination::*;
    requirement def ResolveLocalProfile :> KontinuumInvariant {
        doc /* InferenceProfiles proposes local masks and elimination orders.
               Graph IR preserves exit and choice identity. ASCENT checks the
               full scope split, budgets the elimination and can retain its
               projected relation or certified probe answers. An undecided
               query reads the current relation or requests full evaluation.
               Only a matching reader at the Gerbil home can use a result. */
    }
    dependency proposes from kontinuumEngine::profilesPlane::inferenceProfiles to ResolveLocalProfile;
    dependency resolves from kontinuumEngine::compilerPlane::c4GraphKv to ResolveLocalProfile;
    dependency scopes from kontinuumEngine::compilerPlane::graphIr to ResolveLocalProfile;
    dependency evidence from kontinuumEngine::compilerPlane::ascentScheduler to ResolveLocalProfile;
    dependency consumes from kontinuumEngine::runtimePlane::fiberScheduler to ResolveLocalProfile;
    calc def Acceptance {
        return : Boolean;
        MaySeal(true,true,true,true,2,2,3,3) and not MaySeal(true,true,true,true,2,9,0,2) and
        not MaySeal(true,true,true,true,2,2,3,2) and not MaySeal(true,true,false,true,2,2,1,3) and
        not MaySeal(true,true,true,false,2,2,1,3) and not MaySeal(false,true,true,true,2,2,1,3) and
        FromReceipts(true,true,true,true,true) == 1 and FromReceipts(true,true,true,false,false) == 0 and
        FromReceipts(true,true,true,true,false) == -1 and FromReceipts(false,true,true,true,true) == -2 and
        FromReceipts(true,true,false,true,true) == -2 and FromReceipts(true,false,true,true,true) == -2 and
        MixedReceiptSearchPays(0,16,1,4,2) and not MixedReceiptSearchPays(0,16,2,4,1) and
        ContinuationDemandEvidence::ExcludeCheaperPlans(true,true,true,false) and
        not ContinuationDemandHome::MayAdopt(true,true,false,true,true,true)
    }
}
