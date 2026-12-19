// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ContinuationDemandSummaryClause {
    private import ScalarValues::*;
    private import Kontinuum::*;
    private import ContinuationDemandIR::*;
    private import ContinuationDemandEvidence::*;
    private import ContinuationDemandHome::*;
    requirement def EvaluateSharedContinuation :> KontinuumInvariant {
        doc /* InferenceProfiles supplies proposed policy values. POO resolves
               stable structural row and governed view identities. Graph IR
               publishes the finite effect projection by exit and choice key.
               ASCENT evaluates authorized columns and checks supported deltas.
               The flight owner retires the original evaluation ticket once.
               Each reader's Gerbil home checks its own linked registration,
               grant and result entry before consuming its one-shot. */
    }
    dependency profile from kontinuumEngine::profilesPlane::inferenceProfiles to EvaluateSharedContinuation;
    dependency identities from kontinuumEngine::compilerPlane::c4GraphKv to EvaluateSharedContinuation;
    dependency effects from kontinuumEngine::compilerPlane::graphIr to EvaluateSharedContinuation;
    dependency coverage from kontinuumEngine::compilerPlane::ascentScheduler to EvaluateSharedContinuation;
    dependency dispatch from kontinuumEngine::runtimePlane::fiberScheduler to EvaluateSharedContinuation;
    calc def Acceptance {
        return : Boolean;
        ProductClean(true,true) and not ProductClean(false,true) and
        ProductEscapes(false,true,true,false) and not ProductEscapes(false,true,false,false) and
        ChoiceBit(false,false,true) and not ChoiceBit(true,false,true) and
        ProductClean(ChoiceBit(true,true,false),ChoiceBit(true,true,false)) and
        not ProductClean(ChoiceBit(true,true,false),ChoiceBit(true,false,true)) and
        not ProductClean(ChoiceBit(false,true,false),ChoiceBit(false,false,true)) and
        TailEnabled(0,0,0,0) and TailEnabled(3,3,7,7) and not TailEnabled(3,3,7,9) and
        not TailEnabled(1,1,0,0) and not TailEnabled(2,2,0,0) and
        CoveredAtExit(true,false) and not CoveredAtExit(true,true) and not CoveredAtExit(false,false) and
        ExcludeCheaperPlans(true,true,true,false) and not ExcludeCheaperPlans(true,true,true,true) and
        not ExcludeCheaperPlans(false,true,true,false) and not ExcludeCheaperPlans(true,true,false,false) and
        CarryEvaluation(true,true,true,true) and not CarryEvaluation(true,true,false,true) and
        CohortPays(1984,31,1952) and not CohortPays(1984,31,1953) and
        MeetsTenfoldWorkTarget(1984,31,167) and not MeetsTenfoldWorkTarget(1984,31,168) and
        not CohortPays(31,31,0) and
        RetireDisposition(true,true,true) == 2 and RetireDisposition(true,true,false) == 1 and
        RetireDisposition(false,true,true) == 0 and RetireDisposition(true,false,true) == 0 and
        MayAdopt(true,true,true,true,true,true) and not MayAdopt(true,true,true,false,true,true) and
        not MayAdopt(true,false,true,true,true,true) and not MayAdopt(true,true,true,true,true,false)
    }
}
