// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package AscentWaveCuts {
    private import ScalarValues::*;
    private import Kontinuum::*;

    requirement def ExactWavePartition :> KontinuumInvariant {
        doc /* Preserve upstream admission order and every row's numerical,
        state and publication contract. Quote a positive contiguous interval
        on one pinned snapshot. Count distinct physical pages, scratch and
        other live allocations against the same envelope. For each cut with
        identical future state, retain its earliest feasible finish. Record
        a tight predecessor to reconstruct an executable plan. Compare every
        qualified edge to certify the lower bound. An absent terminal means
        infeasibility only after the complete relation has settled. */
    }
    calc def Finish {
        in arrival : Integer; in ready : Integer; in ticks : Integer;
        return : Integer;
        if arrival > ready ? arrival + ticks else ready + ticks
    }
    calc def LegalWave {
        in startCut : Integer; in endCut : Integer; in arrival : Integer;
        in ready : Integer; in ticks : Integer; in stop : Integer;
        in pages : Integer; in scratch : Integer; in capacity : Integer;
        return : Boolean;
        startCut >= 0 and endCut > startCut and arrival >= 0 and ready >= 0 and ticks >= 0 and
        pages >= 0 and scratch >= 0 and pages+scratch <= capacity and
        Finish(arrival, ready, ticks) < stop
    }
    calc def MayUsePlan {
        in sameSnapshot : Boolean; in sameFutureState : Boolean;
        in completeQuotes : Boolean; in numericalAndEffectParity : Boolean;
        in settledWithinLimits : Boolean; in witnessAndBoundsChecked : Boolean;
        return : Boolean;
        sameSnapshot and sameFutureState and completeQuotes and numericalAndEffectParity and
        settledWithinLimits and witnessAndBoundsChecked
    }
    calc def HasPage {
        doc /* At endCut, stamp is zero for unseen or one plus the last
        touching row. With the same encoding for the last unknown row,
        an interval manifest is complete exactly when HasPage is false
        for that unknown-row stamp. */
        in startCut : Integer; in stamp : Integer; return : Boolean;
        startCut < stamp
    }
    calc def Audit {
        return : Boolean;
        LegalWave(0,2,0,0,5,20,1,1,2) and
        not LegalWave(0,3,0,0,6,20,2,1,2) and
        Finish(Finish(0,0,3),4,3)==7 and
        Finish(Finish(0,0,5),0,9)==14 and
        not LegalWave(1,3,3,4,3,7,2,0,2) and
        HasPage(1,2) and not HasPage(2,2) and not HasPage(0,0) and
        MayUsePlan(true,true,true,true,true,true) and
        not MayUsePlan(true,false,true,true,true,true) and
        not MayUsePlan(true,true,false,true,true,true) and
        not MayUsePlan(true,true,true,true,false,true)
    }
    dependency derives from kontinuumEngine::compilerPlane::ascentScheduler to ExactWavePartition;
    dependency verifies from kontinuumEngine::verificationPlane::ascentWaveCutsProof to ExactWavePartition;
    dependency admits from ExactWavePartition to MayUsePlan;
}
