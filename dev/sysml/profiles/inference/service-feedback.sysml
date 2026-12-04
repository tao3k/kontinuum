// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package InferenceProfileFeedback {
    private import ScalarValues::*;
    item def ProfileTrial {
        attribute designId : Integer;
        attribute incumbentPublication : Integer;
        attribute candidatePublication : Integer;
        attribute comparisonCut : Integer;
        attribute expiryTick : Integer;
        doc /* The owner freezes the offered logical episodes, weights, protected
           streams, clock, starting Context and cache state, interference blocks,
           horizon and fee under this design. Each arm records the effective actions.
           The proposer can change an existing hot value through its Interface. */
    }
    calc def Decision {
        doc /* Inputs come from nonempty qualified joint menus. Worst gain and
           most new misses need separate universal bounds. Best feasible gain
           is a single budget-constrained joint optimum. The result is -1 for
           unusable evidence, 0 for pending, 1 for adopt and 2 for reject. */
        in qualified : Boolean; in gainFloor : Integer; in mostMisses : Integer;
        in feasible : Boolean; in bestFeasibleGain : Integer;
        in fee : Integer; in missBudget : Integer; return : Integer;
        if not qualified or fee < 0 or missBudget < 0 or mostMisses < 0 or
           (mostMisses <= missBudget and not feasible) or
           (feasible and bestFeasibleGain < gainFloor) ? -1 else
        (if gainFloor > fee and mostMisses <= missBudget ? 1 else
        (if not feasible or bestFeasibleGain <= fee ? 2 else 0))
    }
    calc def OwnsTrial {
        in expectedDesign : Integer; in activeDesign : Integer;
        in expectedPublication : Integer; in activePublication : Integer;
        in expectedCut : Integer; in activeCut : Integer; return : Boolean;
        expectedDesign == activeDesign and expectedPublication == activePublication and
            expectedCut == activeCut
    }
}
