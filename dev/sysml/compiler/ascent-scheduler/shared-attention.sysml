// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package SharedAttentionRules {
    private import ScalarValues::*;
    private import SequenceFunctions::includes;
    private import ExecutionLineage::*;

    calc def TwoForecastRows {
        doc /* One row at each distinct proper prefix needed for the requested number of greedy outputs. Both forecasts must supply the first outputs-1 IDs. commonIds is their longest common prefix, measured from the same immutable pending-input root. */
        in outputs : Integer; in leftLength : Integer; in rightLength : Integer; in commonIds : Integer;
        return : Integer;
        if outputs < 0 or commonIds < 0 or commonIds > leftLength or commonIds > rightLength or
            outputs > leftLength+1 or outputs > rightLength+1 ? -1
        else if outputs == 0 ? 0
        else if commonIds >= outputs-1 ? outputs else 2*outputs-1-commonIds
    }
    calc def MayVerifyPrefixTree {
        doc /* Ascent derives eligibility on the frozen plan. The backend attests ancestor-only per-layer state and position-specific numerical/selector equivalence. The actor reserves the original ticket, state views, output and peer service before issue. */
        in rows : Integer; in rowBudget : Integer; in sameRoot : Boolean; in causalEntry : Boolean;
        in recoverableWinner : Boolean; in resourceOffer : Boolean; return : Boolean;
        rows > 0 and rows <= rowBudget and sameRoot and causalEntry and recoverableWinner and resourceOffer
    }
    calc def ShareTile {
        in sameSpan : Boolean; in sealedAndPinned : Boolean; in qualifiedWordSchedule : Boolean;
        in completeReadFootprints : Boolean; in compatibleRows : Boolean;
        return : Boolean;
        sameSpan and sealedAndPinned and qualifiedWordSchedule and completeReadFootprints and compatibleRows
    }
    calc def ReuseAttentionValue {
        in item a : AttentionUse; in item b : AttentionUse; in completeAndCurrent : Boolean;
        return : Boolean;
        completeAndCurrent and a.pure and b.pure and SamePrefixRead(a.span,b.span) and
        a.inputRevision == b.inputRevision and a.numericId == b.numericId
    }

    calc def RequiredTileCuts {
        doc /* Finite contiguous input run on one path. A position in seedPositions supplies the serial pre-write image on this physical page generation; seed identities of shared rows must agree. Count boundaries before later writes not covered by that grant. */
        in start : Integer; in edges : Integer; in width : Integer;
        in seedPositions : Integer[0..*]; return : Integer;
        if start < 0 or edges < 0 or width < 1 ? -1 else if edges == 0 ? 0
        else RequiredTileCuts(start,edges-1,width,seedPositions) +
            (if (start+edges) % width != 0 and not seedPositions->includes(start+edges) ? 1 else 0)
    }
    calc def CoversTileOrder {
        in start : Integer; in edges : Integer; in width : Integer;
        in seedPositions : Integer[0..*]; in phaseStarts : Integer[0..*]; return : Boolean;
        if start < 0 or edges < 0 or width < 1 ? false else if edges == 0 ? true
        else ((start+edges) % width == 0 or seedPositions->includes(start+edges) or phaseStarts->includes(start+edges)) and
          CoversTileOrder(start,edges-1,width,seedPositions,phaseStarts)
    }
}
