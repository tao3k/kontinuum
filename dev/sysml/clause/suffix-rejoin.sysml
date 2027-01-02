// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ClauseSuffixReuse {
    private import ScalarValues::*;
    private import Kontinuum::*;

    requirement def EarliestCertifiedSuffix :> KontinuumInvariant {
        doc /* After a revision, examine aligned occurrences in the order reached
        by the repaired branch. POO certifies the old suffix delta and all
        observations up to its effect horizon. ASCENT answers on one live head.
        A known empty relation answer is a value. An unavailable answer blocks
        reuse. The owner consumes the grant once and keeps the repaired prefix. */
    }
    calc def CanAttach {
        in aligned : Boolean;
        in complete : Boolean;
        in missingAnswer : Boolean;
        in differentAnswer : Boolean;
        in ownerReady : Boolean;
        return : Boolean;
        aligned and complete and not missingAnswer and not differentAnswer and ownerReady
    }
    action def AdoptSuffix {
        in aligned : Boolean;
        in complete : Boolean;
        in missingAnswer : Boolean;
        in differentAnswer : Boolean;
        in ownerReady : Boolean;
        in earlierCertified : Boolean;
        out attachHere : Boolean;
        assert constraint {
            attachHere == (not earlierCertified and
                CanAttach(aligned, complete, missingAnswer, differentAnswer, ownerReady))
        }
    }
    dependency tracks from kontinuumEngine::verificationPlane::paper to EarliestCertifiedSuffix;
    dependency verifies from kontinuumEngine::verificationPlane::clauseSuffixRejoinProof to AdoptSuffix;
    dependency selects from kontinuumEngine::compilerPlane::ascentScheduler to CanAttach;
    requirement def DeferredDecisionObservation :> KontinuumInvariant {
        doc /* For every admitted resume event, observe the committed value and
        ordered effects with their delivery addresses. A closed stable relation
        can certify a common continuation across all future events. At a
        single common step the owner may advance both alternatives, issue one
        common intent and retain the original scorer input for a later split. */
    }
    calc def ResumeChoice {
        doc /* 0 drops the choice, 1 advances and keeps it, 2 forces the
        original scorer. -1 withholds this optimization. */
        in currentOwner : Boolean; in closedContract : Boolean; in pureScore : Boolean;
        in commonForAllEvents : Boolean; in commonNow : Boolean;
        in originalHeld : Boolean; in originalReadable : Boolean; return : Integer;
        if not (currentOwner and closedContract and pureScore) ? -1
        else if commonForAllEvents and commonNow ? 0
        else if commonForAllEvents or not originalHeld ? -1
        else if commonNow ? 1 else if originalReadable ? 2 else -1
    }
    dependency studies from kontinuumEngine::verificationPlane::paper to DeferredDecisionObservation;
    dependency analyzes from kontinuumEngine::compilerPlane::ascentScheduler to ResumeChoice;
    calc def MayRepairDemandedReduction {
        doc /* When a choice becomes observable, replay the changed path in its
        original ordered expression. Each retained sibling supplies the exact
        value its current subtree would produce. */
        in demanded : Boolean; in originalOperatorsAndOrder : Boolean; in numericBinding : Boolean;
        in allSiblingReadsQualified : Boolean; in grantedAndResident : Boolean; return : Boolean;
        demanded and originalOperatorsAndOrder and numericBinding and allSiblingReadsQualified and grantedAndResident
    }
}
