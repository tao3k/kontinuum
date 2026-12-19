// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ProfileRepairPortfolio {
    private import ScalarValues::*;
    calc def CanRetainEpoch {
        in contiguous : Boolean; in sameDesignAndScope : Boolean;
        in oldConclusionsPreserved : Boolean; return : Boolean;
        contiguous and sameDesignAndScope and oldConclusionsPreserved
    }
    calc def CanReplaceRepair {
        doc /* One replacement identity qualifies in every possible governed
               demand served by the removed identity over the pricing epoch. */
        in commonRepresentative : Boolean; in completeCoverage : Boolean;
        in oldPrice : Integer; in candidatePrice : Integer; return : Boolean;
        commonRepresentative and completeCoverage and candidatePrice >= 0 and candidatePrice <= oldPrice
    }
    calc def CanRankFirst {
        doc /* The owner's current eligible row sets the minimum residual.
               A model may order ties after C4 Interface validation. */
        in eligible : Boolean; in residualPrice : Integer; in minResidual : Integer; return : Boolean;
        eligible and minResidual >= 0 and residualPrice == minResidual
    }
    calc def RankingPaysOnTrial {
        doc /* The two audited traces save two units on shared demand and lose one
               on private demand. Charge the entire differential proposal cost. */
        in sharedEpisodes : Integer; in privateEpisodes : Integer; in proposalFee : Integer;
        return : Boolean;
        sharedEpisodes >= 0 and privateEpisodes >= 0 and proposalFee >= 0 and
        privateEpisodes + proposalFee < 2 * sharedEpisodes
    }
    calc def CanBuyForFirmDemand {
        in beforeFirstPurchase : Boolean; in firmCurrent : Boolean; in coversFutureDomain : Boolean;
        in checkedFloor : Integer; in price : Integer; return : Boolean;
        beforeFirstPurchase and firmCurrent and coversFutureDomain and price >= 0 and checkedFloor >= price
    }
}
