// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package RegionalRepairIssue {
    private import ScalarValues::*;
    calc def MayCarryFloor {
        in authorityCurrent : Boolean; in priorPaidSurvives : Boolean;
        in allNewRegionalHitsAlreadyFree : Boolean; return : Boolean;
        authorityCurrent and priorPaidSurvives and allNewRegionalHitsAlreadyFree
    }
    calc def MayReserve {
        in floorCurrent : Boolean; in liveGrant : Boolean; in alreadyPurchased : Boolean;
        in price : Integer; in funds : Integer; in freeSlots : Integer; return : Boolean;
        floorCurrent and liveGrant and not alreadyPurchased and price >= 0 and
        funds >= price and freeSlots > 0
    }
    calc def MayPublish {
        in expectedPool : Integer; in livePool : Integer;
        in sampledRevision : Integer; in currentRevision : Integer; return : Boolean;
        expectedPool == livePool and sampledRevision == currentRevision
    }
}
