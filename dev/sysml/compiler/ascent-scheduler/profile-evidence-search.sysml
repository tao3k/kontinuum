// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ProfileEvidenceSearch {
    private import ScalarValues::*;
    item def RegionProof {
        attribute design : Integer;
        attribute contextCut : Integer;
        attribute grantView : Integer;
        attribute effectRevision : Integer;
        doc /* The read set includes negative dependencies, all consumers of the
           lowered Profile, and resource interference of every arm. A route
           observer has the same semantics and authority throughout the design. */
    }
    calc def MayUseRegion {
        in coversAllCandidates : Boolean; in unaffectedOrDominated : Boolean;
        in routeIndependentOfPatch : Boolean; in sameObservationScope : Boolean;
        in currentGrant : Boolean; in nonInvasive : Boolean; return : Boolean;
        coversAllCandidates and unaffectedOrDominated and routeIndependentOfPatch and
            sameObservationScope and currentGrant and nonInvasive
    }
    calc def CommonWinner {
        in possibleWorlds : Integer; in worldsWhereThisCandidateIsBestAndSafe : Integer;
        return : Boolean;
        possibleWorlds > 0 and possibleWorlds == worldsWhereThisCandidateIsBestAndSafe
    }
    calc def BranchCost {
        doc /* Binary instance of the maximum over reachable replies. A missing
           continuation for one reachable reply makes this probe insufficient. */
        in fee : Integer; in leftCost : Integer; in rightCost : Integer; return : Integer;
        if fee <= 0 or leftCost < 0 or rightCost < 0 ? -1 else
            fee + (if leftCost >= rightCost ? leftCost else rightCost)
    }
    calc def Pays {
        in regions : Integer; in routeFee : Integer; in localFee : Integer;
        in setupFee : Integer; in extraPerUse : Integer; in uses : Integer; return : Boolean;
        regions >= 2 and routeFee > 0 and localFee > 0 and setupFee >= 0 and extraPerUse >= 0 and uses > 0 and
            setupFee + uses * (routeFee + localFee + extraPerUse) < uses * (routeFee + regions * localFee)
    }
}
