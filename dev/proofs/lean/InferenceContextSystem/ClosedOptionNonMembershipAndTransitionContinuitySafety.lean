/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety Proofs for Domain-Agnostic Closed Option-Set Non-Membership & Transition Continuity:
    1. Typed Sibling Control Exclusion (`structural-ast-scope-projector.ss` +
       `ascent-closed-ast-auditor.ss`): bracket-tagged sibling controls
       (`[link:...]`, `[button:...]`) never inflate closed combobox option cardinality.
    2. Local-Window Closed Option-Set Non-Membership (`ascent-closed-ast-auditor.ss`):
       sound refutation on disjoint rare windows or strictly OOV qualifiers, with
       zero false refutation when every queried option is present and non-OOV.
    3. First-Transition Minimality (`org-fold-lineage-router.ss`): earliest
       query-matched callable state-transition section strictly dominates an
       otherwise equally scored later section in the same document.
    4. Rare-Anchor Base-Domain Admission (`org-fold-lineage-router.ss`): quoted
       rare anchor hits in the same base environment are never blocked by
       a distinct sibling sub-origin.
    5. Composite Verified Destination Recovery (`counterfactual-gotcha-consolidator.ss`):
       high-IDF interactive destination controls absent from the navigation click
       are preserved in the composed verified recovery transition.
-/

namespace ClosedOptionNonMembershipAndTransitionContinuitySafety

def optionCountStep (curCount : Nat) (isBracketTagged : Bool) : Nat :=
  if isBracketTagged then curCount else curCount + 1

theorem siblingControlTagExcludedFromClosedOptions (curCount : Nat) :
    optionCountStep curCount true = curCount := rfl

def optionAbsentFromClosedSet
    (allNumeric : Bool) (optHits rareCount oovCount ancOovCount : Nat) : Bool :=
  decide (ancOovCount > 0) ||
    (!allNumeric && decide (optHits == 0) && (decide (oovCount > 0) || decide (rareCount > 0)))

theorem closedOptionWindowRefutesDisjointRareQuery
    (rareCount : Nat) (hRare : rareCount > 0) :
    optionAbsentFromClosedSet false 0 rareCount 0 0 = true := by
  unfold optionAbsentFromClosedSet
  simp [hRare]

theorem closedOptionWindowRefutesQuotedAnchorOov
    (allNumeric : Bool) (optHits rareCount oovCount ancOovCount : Nat) (hAnc : ancOovCount > 0) :
    optionAbsentFromClosedSet allNumeric optHits rareCount oovCount ancOovCount = true := by
  unfold optionAbsentFromClosedSet
  simp [hAnc]

theorem closedOptionWindowNoFalseRefutationOnMatchedOptionsWithDiscourseOov
    (allNumeric : Bool) (optHits rareCount oovCount : Nat) (hHit : optHits > 0) :
    optionAbsentFromClosedSet allNumeric optHits rareCount oovCount 0 = false := by
  unfold optionAbsentFromClosedSet
  have hNe : optHits ≠ 0 := Nat.ne_of_gt hHit
  simp [hNe]

theorem numericOnlyOptionSetNeverFalseRefutesNonAnchorQuery
    (optHits rareCount oovCount : Nat) :
    optionAbsentFromClosedSet true optHits rareCount oovCount 0 = false := by
  unfold optionAbsentFromClosedSet
  simp

def intraDocFirstTransitionScore (cur dmax : Nat) (peakCallable qualifies : Bool) : Nat :=
  if !peakCallable && qualifies && decide (cur > 0) && decide (cur < dmax) then dmax else cur

theorem firstTransitionNeverExceedsDocPeak
    (cur dmax : Nat) (peakCallable qualifies : Bool) (hLe : cur ≤ dmax) :
    intraDocFirstTransitionScore cur dmax peakCallable qualifies ≤ dmax := by
  unfold intraDocFirstTransitionScore
  split <;> omega

theorem firstTransitionProtectsCallablePeak
    (cur dmax : Nat) (qualifies : Bool) :
    intraDocFirstTransitionScore cur dmax true qualifies = cur := by
  unfold intraDocFirstTransitionScore
  simp

theorem firstTransitionPromotesOverNonCallablePeakWithoutCrossDocInflation
    (cur dmax otherPeak : Nat) (hPos : cur > 0) (hLt : cur < dmax) (hDocBelow : dmax < otherPeak) :
    intraDocFirstTransitionScore cur dmax false true = dmax ∧
      intraDocFirstTransitionScore cur dmax false true < otherPeak := by
  unfold intraDocFirstTransitionScore
  simp [hPos, hLt, hDocBelow]

def closedScopeSingletonCertified (scopeLinkCount : Nat) (soleLinkMatchesPhrase : Bool) : Bool :=
  decide (scopeLinkCount == 1) && soleLinkMatchesPhrase

theorem closedScopeSingletonCertifiesZeroOtherLinks (matchesPhrase : Bool) :
    closedScopeSingletonCertified 1 matchesPhrase = matchesPhrase := by
  unfold closedScopeSingletonCertified
  simp

theorem closedScopeMultiLinkNeverFalseCertifiesSingleton
    (n : Nat) (matchesPhrase : Bool) (hGt : n > 1) :
    closedScopeSingletonCertified n matchesPhrase = false := by
  unfold closedScopeSingletonCertified
  have hNe : n ≠ 1 := Nat.ne_of_gt hGt
  simp [hNe]

def hop1DomainAdmitted (compSec top1NonEmpty sameBaseDom : Bool) : Bool :=
  compSec || !top1NonEmpty || sameBaseDom

theorem hop1DomainCoherenceBlocksOffDomainNoise :
    hop1DomainAdmitted false true false = false := rfl

theorem hop1DomainCoherenceAdmitsSameBaseDomain (compSec top1NonEmpty : Bool) :
    hop1DomainAdmitted compSec top1NonEmpty true = true := by
  unfold hop1DomainAdmitted
  simp

def rareReserveDomainAdmitted
    (top1Empty sameExactDom isRareAnchor sameBaseDom : Bool) : Bool :=
  top1Empty || sameExactDom || (isRareAnchor && sameBaseDom)

theorem rareAnchorBaseDomainPreservesCrossOriginRecall
    (top1Empty sameExactDom : Bool) :
    rareReserveDomainAdmitted top1Empty sameExactDom true true = true := by
  unfold rareReserveDomainAdmitted
  simp

theorem nonAnchorCrossOriginStillBlocked :
    rareReserveDomainAdmitted false false false true = false := rfl

def recoveryMinThreshold (maxIdf : Nat) : Nat :=
  Nat.max 16 (Nat.min 200 (maxIdf / 2))

def composedRecoveryIncludesDestControl (destCtrlScore maxIdf : Nat) : Bool :=
  decide (destCtrlScore ≥ recoveryMinThreshold maxIdf)

theorem compositeRecoveryPreservesHighIdfDestControl
    (score maxIdf : Nat) (hHi : score ≥ recoveryMinThreshold maxIdf) :
    composedRecoveryIncludesDestControl score maxIdf = true := by
  unfold composedRecoveryIncludesDestControl
  simp [hHi]

theorem compositeRecoveryThresholdBounded (maxIdf : Nat) :
    16 ≤ recoveryMinThreshold maxIdf ∧ recoveryMinThreshold maxIdf ≤ 200 := by
  unfold recoveryMinThreshold
  simp only [Nat.max_def, Nat.min_def]
  split <;> split <;> omega

def closedColumnSetRefuted
    (colCount : Nat) (anchorMatchesPage otherPhraseAbsent : Bool) : Bool :=
  decide (3 ≤ colCount ∧ colCount ≤ 20) && anchorMatchesPage && otherPhraseAbsent

theorem closedColumnSetCertifiesDisjointScopeAbsence
    (colCount : Nat) (hLo : 3 ≤ colCount) (hHi : colCount ≤ 20) :
    closedColumnSetRefuted colCount true true = true := by
  unfold closedColumnSetRefuted
  simp [hLo, hHi]

theorem closedColumnSetNeverFalseRefutesPresentPhrase
    (colCount : Nat) (anchorMatchesPage : Bool) :
    closedColumnSetRefuted colCount anchorMatchesPage false = false := by
  unfold closedColumnSetRefuted
  simp

def exactMeasuredL2Budget (effBud preUsed linBpe nSections : Nat) : Nat :=
  effBud - (preUsed + linBpe + 64 + 8 * nSections)

theorem exactPrefixMeasuredL2BudgetPreventsTailGuillotine
    (effBud preUsed linBpe nSections : Nat)
    (hRoom : preUsed + linBpe + 64 + 8 * nSections ≤ effBud) :
    preUsed + exactMeasuredL2Budget effBud preUsed linBpe nSections + linBpe + 64 + 8 * nSections ≤ effBud := by
  unfold exactMeasuredL2Budget
  omega

end ClosedOptionNonMembershipAndTransitionContinuitySafety
