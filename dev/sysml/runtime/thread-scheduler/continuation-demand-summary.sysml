// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ContinuationDemandHome {
    private import ScalarValues::*;
    item def LaneManifest {
        attribute sharingDomain : Integer; attribute familyEpoch : Integer; attribute indexHead : Integer;
        attribute parkSite : Integer; attribute homeReader : Integer; attribute registration : Integer;
        attribute grantRevision : Integer; attribute profileRevision : Integer;
        attribute coveredPortfolio : Integer; attribute choiceValuation : Integer;
        doc /* The home supplies the current registration and effective Profile.
               Each receipt belongs to a specific entry of the original table. */
    }
    calc def RetireDisposition {
        doc /* 0 ignores foreign or repeated delivery. 1 consumes the original
               pending ticket with a negative result. 2 records its qualified
               table. A group receipt can wake multiple waiting readers. */
        in sameOriginal : Boolean; in pending : Boolean; in currentStamp : Boolean; return : Integer;
        if not sameOriginal or not pending ? 0 else if currentStamp ? 2 else 1
    }
    calc def MayAdopt {
        in groupPositive : Boolean; in sameCurrentStamp : Boolean; in sameLiveWait : Boolean;
        in uniqueOwnClosedEntry : Boolean; in homeLinked : Boolean; in currentGrant : Boolean; return : Boolean;
        groupPositive and sameCurrentStamp and sameLiveWait and uniqueOwnClosedEntry and homeLinked and currentGrant
    }
}
