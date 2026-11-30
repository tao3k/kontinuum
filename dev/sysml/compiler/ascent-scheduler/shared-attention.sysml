// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
package SharedAttentionRules {
    private import ScalarValues::*;
    private import SequenceFunctions::includes;
    private import ExecutionLineage::*;
    enum def LateGreedy { enum ordinary; enum returnedId; enum residual; }
    item def CompletedMask { attribute ids : Integer[0..*] ordered; }
    calc def SameGuardClasses {
        in item a : ClauseReads::TerminalGuardPlan; in item b : ClauseReads::TerminalGuardPlan;
        return : Boolean;
        a.form == ClauseReads::TerminalGuardForm::twoWholeClasses and a.form == b.form and
            a.terminalProgram >= 0 and a.terminalProgram == b.terminalProgram and
            a.orderedClasses >= 0 and a.orderedClasses == b.orderedClasses
    }
    calc def CoveredByRankedWord {
        doc /* Graph IR binds the score expression, read versions, dtype and numeric order. Every future completed mask lies within upper. The ranked word also classifies old NaNs when a later mask removes them. */
        in dictionary : Integer[0..*] ordered; in upper : Integer[0..*] ordered;
        in width : Integer; in checkedTokenOnly : Boolean; in upperSound : Boolean; in sameRead : Boolean; return : Boolean;
        width > 0 and width <= 2147483648 and dictionary->ControlFunctions::forAll { in t : Integer; t >= 0 and t < width } and
            checkedTokenOnly and upperSound and sameRead and UncoveredIds(dictionary,upper,1) == 0
    }
    calc def MemoWord {
        doc /* After an original successful checked-greedy receipt on this projection, -1 is empty and -3 requests numerical work. The old clean support also certifies an eligible losing singleton. Both supports are complete and unique. */
        in prior : Integer[0..*]; in winner : Integer; in fresh : Integer[0..*] ordered; return : Integer;
        if fresh->SequenceFunctions::size() == 0 ? -1 else
        if winner < 0 or not prior->includes(winner) or UncoveredIds(prior,fresh,1) > 0 ? -3 else
        if fresh->includes(winner) ? winner else if fresh->SequenceFunctions::size() == 1 ? fresh#(1) else -3
    }
    calc def MayDropHeadBackup {
        in prior : Integer[0..*]; in winner : Integer; in masks : CompletedMask[0..*];
        in envelopeComplete : Boolean; return : Boolean;
        envelopeComplete and masks->ControlFunctions::forAll { in m : CompletedMask; MemoWord(prior,winner,m.ids) != -3 }
    }
    calc def CoveredMaskInterval {
        doc /* For unique IDs, lower is contained in every completion and upper contains every completion. Two extremal masks decide the whole interval. A tighter correlated family can use MayDropHeadBackup. */
        in prior : Integer[0..*]; in winner : Integer; in lower : Integer[0..*] ordered; in upper : Integer[0..*] ordered;
        in boundsSound : Boolean; return : Boolean;
        boundsSound and winner >= 0 and prior->includes(winner) and UncoveredIds(upper,lower,1) == 0 and
            UncoveredIds(prior,upper,1) == 0 and (lower->includes(winner) or UncoveredIds(winner,upper,1) <= 1)
    }
    private calc def UncoveredIds {
        in prior : Integer[0..*]; in fresh : Integer[0..*] ordered; in pos : Integer; return : Integer;
        if pos > fresh->SequenceFunctions::size() ? 0 else
            (if prior->includes(fresh#(pos)) ? 0 else 1) + UncoveredIds(prior,fresh,pos+1)
    }
    calc def LateGreedyChoice {
        doc /* Both candidate collections are complete and unique under their own masks. The original checked signed result attests that every allowed producer score participated. The client observes only the checked greedy result of the same projection. */
        in prior : Integer[0..*]; in fresh : Integer[0..*] ordered; in winner : Integer;
        in sameOperand : Boolean; in checkedGreedyOnly : Boolean; in masksComplete : Boolean;
        return : LateGreedy;
        if not sameOperand or not checkedGreedyOnly or not masksComplete or winner < 0 or
            not prior->includes(winner) or not fresh->includes(winner) ? LateGreedy::ordinary
        else if UncoveredIds(prior,fresh,1) == 0 ? LateGreedy::returnedId
        else if UncoveredIds(prior,fresh,1)+1 < fresh->SequenceFunctions::size() ?
            LateGreedy::residual else LateGreedy::ordinary
    }
    private calc def DepthFor {
        in item anchor : FullBlockView; in item row : FullBlockView; in book : AnchorComparison[0..*] ordered nonunique;
        in i : Integer; in found : Integer; return : Integer;
        if i > book->SequenceFunctions::size() ? found
        else if not SameBlockView(anchor,book#(i).anchor) or not SameBlockView(row,book#(i).member) ?
            DepthFor(anchor,row,book,i+1,found)
        else if found >= 0 or anchor.domainId != row.domainId or book#(i).depth < 0 or
            book#(i).depth > anchor.extent or book#(i).depth > row.extent ? -1
        else DepthFor(anchor,row,book,i+1,book#(i).depth)
    }
    private calc def GroupFloorFrom {
        in item anchor : FullBlockView; in rows : FullBlockView[1..*] ordered nonunique;
        in book : AnchorComparison[0..*] ordered nonunique; in i : Integer; in depth : Integer; return : Integer;
        attribute current : Integer = if i > rows->SequenceFunctions::size() ? depth else DepthFor(anchor,rows#(i),book,1,-1);
        if current < 0 or i > rows->SequenceFunctions::size() ? current
        else GroupFloorFrom(anchor,rows,book,i+1,if current < depth ? current else depth)
    }
    calc def CertifiedGroupFloor {
        doc /* Look up each active member independently of physical order. A negative result requires fresh qualification. With the anchor present the minimum is exact. Otherwise the compiler may check only the remaining suffixes to extend it. All admitted reads require the original live page pins. */
        in item anchor : FullBlockView; in rows : FullBlockView[1..*] ordered nonunique;
        in book : AnchorComparison[0..*] ordered nonunique; return : Integer;
        GroupFloorFrom(anchor,rows,book,1,anchor.extent)
    }
    calc def FamilyStageLoads {
        doc /* Two ready groups share one sealed interval per family. The interval contributes once to each group that actually contains a consumer. The root and private tails are accounted separately. */
        in n : Integer; in left : Integer; in depth : Integer; return : Integer;
        if n <= 0 or left < 0 or left > n or depth < 0 ? -1
        else if left == n or left == 0 ? depth else 2*depth
    }
    calc def IndependentPeerCut {
        in item effects : InferenceRegion::PeerCutUses; return : Boolean;
        effects.complete and not effects.jointCommit and
            effects.peerDependsOn->ControlFunctions::forAll { in dep : Integer;
                not includes(effects.childMayChange,dep) }
    }
    calc def LegalSelectedChild {
        doc /* POO freezes all byte and terminal reads at each original ID. Every materialized edge has the serial successor mask and permits preview. A missing edge returns the first result and its state. Promising both results requires complete support. */
        in item ports : InferenceRegion::SelectedChildUse; in exactPresentEdges : Boolean;
        in frozenInputs : Boolean; in allLegalIdsCovered : Boolean; in allResultsFitCut : Boolean; in promisesTwo : Boolean;
        return : Boolean;
        InferenceRegion::SelectedChildOperands(ports) and exactPresentEdges and frozenInputs and
            (not promisesTwo or (allLegalIdsCovered and allResultsFitCut))
    }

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
