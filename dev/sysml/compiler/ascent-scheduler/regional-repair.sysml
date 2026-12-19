// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package RegionalRepairEvidence {
    private import ScalarValues::*;
    item def RegionalProposal {
        attribute governedScope : Integer; attribute profileRevision : Integer;
        attribute choiceFrame : Integer; attribute repairIdentity : Integer;
        doc /* The proposed zone, original choice keys, outside incidence and
               witness rows resolve against the POO structural snapshot. ASCENT
               checks membership and price for every eligible alternative. */
    }
    calc def Crossing {
        in hitsRegion : Boolean; in hitsPossibleOutside : Boolean; return : Boolean;
        hitsRegion and hitsPossibleOutside
    }
    calc def CanCertify {
        in completeChoices : Boolean; in completeIncidence : Boolean;
        in coversRegion : Boolean; in allSunkAndCrossingGiven : Boolean;
        in smallestCertifiedFloor : Integer; in regionalPrice : Integer; return : Boolean;
        completeChoices and completeIncidence and coversRegion and allSunkAndCrossingGiven and
        regionalPrice >= 0 and smallestCertifiedFloor >= regionalPrice
    }
    calc def ExtraWorkBound {
        doc /* Requires a current certified residual floor and complete regional
               coverage. The zero-premium issuance policy uses equality with zero. */
        in regionalPrice : Integer; in residualFloor : Integer; return : Integer;
        if regionalPrice < 0 or residualFloor < 0 ? -1
        else if regionalPrice > residualFloor ? regionalPrice - residualFloor else 0
    }
    calc def PairCapacity {
        doc /* Two distinct demanded rows have price weights of two units each.
               A single repair may cover both when it pays their combined weight. */
        in distinctHits : Integer; in alternativePrice : Integer; return : Boolean;
        distinctHits >= 0 and distinctHits <= 2 and 2 * distinctHits <= alternativePrice
    }
}
