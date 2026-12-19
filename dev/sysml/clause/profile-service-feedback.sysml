// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ProfileServiceFeedbackClause {
    private import ScalarValues::*;
    private import Kontinuum::*;
    private import InferenceProfileFeedback::*;
    requirement def TrialDisposition :> KontinuumInvariant {
        doc /* The proposer receives service evidence and submits Interface values.
           InferenceProfiles resolves the binding and inherits fixed constraints.
           The coalescer records the action actually issued. The evaluator groups
           interfering episodes, retains missing arms and charges the declared fee.
           The Gerbil owner serializes close and restore against the live trial.
           At expiry it cuts off trial issues even with unresolved evidence. A
           refused restore keeps that issue gate closed. On success restore old
           values under fresh publication authority. Native tickets retain custody. */
    }
    dependency proposes from kontinuumEngine::profilesPlane::inferenceProfiles to TrialDisposition;
    dependency records from kontinuumEngine::runtimePlane::batchCoalescer to TrialDisposition;
    dependency closes from kontinuumEngine::runtimePlane::fiberScheduler to TrialDisposition;
    calc def MayProbe {
        in live : Boolean; in stopping : Boolean; in boundsQualified : Boolean;
        in lastDelivery : Integer; in gapBudget : Integer; in nowTick : Integer;
        in expiry : Integer; in queued : Integer; in chunk : Integer; in finish : Integer;
        return : Boolean;
        live and not stopping and boundsQualified and lastDelivery >= 0 and
            nowTick >= lastDelivery and gapBudget >= 0 and queued >= 0 and
            chunk >= 0 and finish >= 0 and nowTick < expiry and
            nowTick + queued + chunk + finish <= lastDelivery + gapBudget
    }
    calc def MayRestore {
        in currentTrial : Boolean; in stopping : Boolean; in providerAccepted : Boolean;
        return : Boolean;
        currentTrial and stopping and providerAccepted
    }
    calc def Acceptance {
        return : Boolean;
        Decision(true,0,0,true,6,1,0) == 0 and Decision(true,2,0,true,6,1,0) == 1 and
        Decision(true,0,1,true,0,1,0) == 2 and Decision(true,2,1,true,6,1,0) == 0 and
        Decision(false,2,0,true,6,1,0) == -1 and Decision(true,1,0,true,1,1,0) == 2 and
        MayProbe(true,false,true,100,20,109,120,3,5,3) and
        not MayProbe(true,false,true,100,20,109,120,3,6,3) and
        not MayProbe(true,false,true,100,20,109,109,3,5,3) and
        not MayProbe(true,false,false,100,20,109,120,3,5,3) and
        MayRestore(OwnsTrial(41,41,8,8,11,11),true,true) and
        not MayRestore(OwnsTrial(41,42,8,8,11,11),true,true) and
        not MayRestore(OwnsTrial(41,41,8,10,11,11),true,true) and
        not MayRestore(OwnsTrial(41,41,8,8,11,12),true,true) and
        not MayRestore(true,true,false)
    }
}
