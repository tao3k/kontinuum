// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ContinuationPaperObligations {
    private import ScalarValues::*;
    private import Kontinuum::*;

    requirement def NestedStoreIsolation :> KontinuumInvariant {
        doc /* Forcing a lazy cell in one nested resumption preserves the value
        observed by each sibling on its own store root, including unforced cells. */
    }
    calc def SiblingPreserved {
        in siblingBefore : Integer; in siblingAfter : Integer; return : Boolean;
        siblingBefore == siblingAfter
    }
    requirement def LocalStateResumption :> KontinuumInvariant {
        doc /* Transfer an exclusive one-shot stack once. Before multi-shot
        replay, capture each branch's local mutable state. Measure capture,
        promotion and restore separately from this ownership obligation. */
    }
    calc def MayMoveStack {
        in exclusive : Boolean; in consumed : Boolean; return : Boolean;
        exclusive and not consumed
    }
    requirement def WeightedParticleResampling :> KontinuumInvariant {
        doc /* For each parent of a finite weighted population, the expected
        offspring count is population size times normalized weight. Preserve
        ancestor identity and branch-local random state on resampling. */
    }
    calc def CorrectExpectedCount {
        in particles : Integer; in weight : Integer; in total : Integer;
        in countNumerator : Integer; in countDenominator : Integer; return : Boolean;
        particles > 0 and total > 0 and weight >= 0 and weight <= total and
            countDenominator > 0 and countNumerator * total == particles * weight * countDenominator
    }
    requirement def RecoverableTreeEviction :> KontinuumInvariant {
        doc /* Before recycling a physical page, account for shared owners
        and in-flight tickets. A live logical prefix needs an exact replay
        source within the declared precision and state contract. */
    }
    calc def MayRecycle {
        in physicalOwners : Integer; in inFlight : Integer; in logicalLive : Boolean;
        in exactReplay : Boolean; return : Boolean;
        physicalOwners == 0 and inFlight == 0 and (not logicalLive or exactReplay)
    }
    requirement def MatchedSearchPolicies :> KontinuumInvariant {
        doc /* Compare sequential backtracking and branching with the same
        initial information, task distribution, verifier, horizon and cost cap.
        Charge failed search and restoration work to the policy that incurs it. */
    }
    calc def Comparable {
        in leftBudget : Integer; in rightBudget : Integer; in sameEvaluation : Boolean; return : Boolean;
        leftBudget >= 0 and leftBudget == rightBudget and sameEvaluation
    }
    dependency nest from kontinuumEngine::verificationPlane::paper to NestedStoreIsolation;
    dependency localState from kontinuumEngine::verificationPlane::paper to LocalStateResumption;
    dependency particles from kontinuumEngine::verificationPlane::paper to WeightedParticleResampling;
    dependency treeCache from kontinuumEngine::verificationPlane::paper to RecoverableTreeEviction;
    dependency searchPolicy from kontinuumEngine::verificationPlane::paper to MatchedSearchPolicies;
}
