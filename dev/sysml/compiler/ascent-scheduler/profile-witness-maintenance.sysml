// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ProfileWitnessMaintenance {
    private import ScalarValues::*;
    item def BlockingWitness {
        attribute design : Integer; attribute ruleRevision : Integer;
        attribute sourceHead : Integer; attribute registration : Integer;
        doc /* The compiler resolves typed guard identities, the source-side
           vertex set, protected sinks, comparison scope and every possible
           effect edge. A registered guard currently prevents traversal.
           Several edges can depend on the same governed observation. */
    }
    calc def CoversNewEdge {
        in sourceInside : Boolean; in destinationInside : Boolean;
        in guardRegistered : Boolean; return : Boolean;
        not sourceInside or destinationInside or guardRegistered
    }
    calc def SelectRegistration {
        doc /* Membership in the source-side reverse posting, excluding the
           destination-side posting and the covered guard posting. */
        in inSourcePosting : Boolean; in inDestinationPosting : Boolean;
        in inGuardPosting : Boolean; return : Boolean;
        inSourcePosting and not inDestinationPosting and not inGuardPosting
    }
    calc def CanCarry {
        in completeInterval : Boolean; in sameSemantics : Boolean;
        in allNewCrossingsCovered : Boolean; in selectedGuardsStillBlock : Boolean;
        return : Boolean;
        completeInterval and sameSemantics and allNewCrossingsCovered and selectedGuardsStillBlock
    }
    calc def ProvesMinimum {
        in coverageAndBlocked : Boolean; in pathsReal : Boolean; in allEligibleCapacitiesFit : Boolean;
        in cutPrice : Integer; in packedUnits : Integer; return : Boolean;
        coverageAndBlocked and pathsReal and allEligibleCapacitiesFit and cutPrice >= 0 and cutPrice == packedUnits
    }
    calc def RotationPays {
        in extraBuild : Integer; in sideIndexWork : Integer; in distinctBatches : Integer; return : Boolean;
        extraBuild >= 0 and sideIndexWork >= 0 and distinctBatches >= 0 and 66 + extraBuild + sideIndexWork < distinctBatches
    }
}
