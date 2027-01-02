// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package ContinuationChoiceElimination {
    private import ScalarValues::*;
    calc def FromReceipts {
        doc /* Union negative masks and remove those cells from the universe.
               Intersect every positive mask with the remainder. A positive
               reduced to empty contradicts the receipts. Integers denote
               invalid (-2), undecided (-1), impossible (0), possible (1). */
        in sameGovernedCutAndMode : Boolean; in evidenceSupportsPolarity : Boolean;
        in everyPositiveHasSurvivor : Boolean;
        in queryHasAllowedCell : Boolean; in aSurvivingPositiveIsSubset : Boolean; return : Integer;
        if not sameGovernedCutAndMode or not evidenceSupportsPolarity or not everyPositiveHasSurvivor ? -2
        else if not queryHasAllowedCell ? 0 else if aSurvivingPositiveIsSubset ? 1 else -1
    }
    calc def MixedReceiptSearchPays {
        doc /* At least one unresolved query pays the same single fetch as the
               eager cohort. The saved resident probes must fund the checks. */
        in setup : Integer; in count : Integer; in checkPrice : Integer; in unresolved : Integer;
        in probePrice : Integer; return : Boolean;
        setup >= 0 and checkPrice >= 0 and probePrice >= 0 and unresolved > 0 and
        unresolved <= count and setup + count * checkPrice + unresolved * probePrice < count * probePrice
    }
}
