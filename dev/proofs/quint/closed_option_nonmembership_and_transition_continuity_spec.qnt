// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Specification for Domain-Agnostic Closed Option-Set Non-Membership & Transition Continuity:
//   - Typed sibling control exclusion from closed combobox cardinality
//   - Local-window closed option-set non-membership (zero false refutations)
//   - First-transition minimality & rare-anchor base-domain admission
//   - Composite destination recovery control preservation

module closed_option_nonmembership_and_transition_continuity_spec {
  var optCountBefore: int
  var isSiblingTagged: bool
  var optCountAfter: int

  var allNumeric: bool
  var optHits: int
  var rareCount: int
  var oovCount: int
  var ancOovCount: int
  var refuted: bool

  var curScore: int
  var docPeakScore: int
  var peakCallable: bool
  var qualifiesFirst: bool
  var promotedScore: int

  var scopeLinkCount: int
  var soleMatchesPhrase: bool
  var singletonScopeCert: bool

  var compSec: bool
  var top1DomNonEmpty: bool
  var hop1SameBaseDom: bool
  var hop1Admitted: bool

  var sameExactDom: bool
  var isRareAnchor: bool
  var sameBaseDom: bool
  var rareAdmitted: bool

  var maxIdf: int
  var destCtrlScore: int
  var composedHasCtrl: bool
  var effBud: int
  var preUsed: int
  var linBpe: int
  var nSecs: int
  var l2Eff: int

  pure def evalRefuted(numOnly: bool, oh: int, rc: int, oc: int, aoc: int): bool =
    (aoc > 0) or (not(numOnly) and oh == 0 and (oc > 0 or rc > 0))

  pure def evalIntraDocFirst(cur: int, dmax: int, pkCall: bool, qual: bool): int =
    if (not(pkCall) and qual and cur > 0 and cur < dmax) dmax else cur

  pure def evalSingletonScope(cnt: int, mp: bool): bool =
    cnt == 1 and mp

  pure def evalHop1Admitted(comp: bool, hasTop1: bool, sameBase: bool): bool =
    comp or not(hasTop1) or sameBase

  pure def minCtrlThresh(mi: int): int =
    val half = mi / 2
    val capped = if (half < 200) half else 200
    if (capped > 16) capped else 16

  action init = all {
    optCountBefore' = 3,
    isSiblingTagged' = true,
    optCountAfter' = 3,
    allNumeric' = false,
    optHits' = 0,
    rareCount' = 1,
    oovCount' = 0,
    ancOovCount' = 0,
    refuted' = true,
    curScore' = 800,
    docPeakScore' = 2000,
    peakCallable' = false,
    qualifiesFirst' = true,
    promotedScore' = 2000,
    scopeLinkCount' = 1,
    soleMatchesPhrase' = true,
    singletonScopeCert' = true,
    compSec' = false,
    top1DomNonEmpty' = true,
    hop1SameBaseDom' = true,
    hop1Admitted' = true,
    sameExactDom' = false,
    isRareAnchor' = true,
    sameBaseDom' = true,
    rareAdmitted' = true,
    maxIdf' = 500,
    destCtrlScore' = 320,
    composedHasCtrl' = true,
    effBud' = 3200,
    preUsed' = 1400,
    linBpe' = 40,
    nSecs' = 6,
    l2Eff' = 1648,
  }

  action step = {
    nondet ob = oneOf(0.to(18))
    nondet stag = oneOf(Set(false, true))
    nondet numo = oneOf(Set(false, true))
    nondet oh = oneOf(0.to(3))
    nondet rc = oneOf(0.to(3))
    nondet oc = oneOf(0.to(2))
    nondet aoc = oneOf(0.to(1))
    nondet cs = oneOf(Set(0, 500, 1000, 2000))
    nondet dp = oneOf(Set(1000, 2000, 3000))
    nondet pkc = oneOf(Set(false, true))
    nondet qf = oneOf(Set(false, true))
    nondet slc = oneOf(0.to(4))
    nondet smp = oneOf(Set(false, true))
    nondet cmp = oneOf(Set(false, true))
    nondet t1n = oneOf(Set(false, true))
    nondet hsb = oneOf(Set(false, true))
    nondet sed = oneOf(Set(false, true))
    nondet ira = oneOf(Set(false, true))
    nondet sbd = oneOf(Set(false, true))
    nondet mi = oneOf(Set(26, 120, 500))
    nondet dcs = oneOf(Set(0, 52, 150, 200, 450))
    nondet pu = oneOf(Set(1000, 1400, 1800, 2200))
    nondet lb = oneOf(Set(0, 40, 120))
    nondet ns = oneOf(1.to(6))
    val eb = 3200
    val overhead = pu + lb + 64 + 8 * ns
    val l2b = if (eb >= overhead) (eb - overhead) else 0
    all {
      optCountBefore' = ob,
      isSiblingTagged' = stag,
      optCountAfter' = if (stag) ob else (ob + 1),
      allNumeric' = numo,
      optHits' = oh,
      rareCount' = rc,
      oovCount' = oc,
      ancOovCount' = aoc,
      refuted' = evalRefuted(numo, oh, rc, oc, aoc),
      curScore' = if (cs <= dp) cs else dp,
      docPeakScore' = dp,
      peakCallable' = pkc,
      qualifiesFirst' = qf,
      promotedScore' = evalIntraDocFirst(if (cs <= dp) cs else dp, dp, pkc, qf),
      scopeLinkCount' = slc,
      soleMatchesPhrase' = smp,
      singletonScopeCert' = evalSingletonScope(slc, smp),
      compSec' = cmp,
      top1DomNonEmpty' = t1n,
      hop1SameBaseDom' = hsb,
      hop1Admitted' = evalHop1Admitted(cmp, t1n, hsb),
      sameExactDom' = sed,
      isRareAnchor' = ira,
      sameBaseDom' = sbd,
      rareAdmitted' = (sed or (ira and sbd)),
      maxIdf' = mi,
      destCtrlScore' = dcs,
      composedHasCtrl' = (dcs >= minCtrlThresh(mi)),
      effBud' = eb,
      preUsed' = pu,
      linBpe' = lb,
      nSecs' = ns,
      l2Eff' = l2b,
    }
  }

  val invSiblingNeverInflatesOptions: bool =
    isSiblingTagged implies (optCountAfter == optCountBefore)

  val invMatchedNonAnchorOovNeverRefuted: bool =
    (optHits > 0 and ancOovCount == 0) implies not(refuted)

  val invNumericOptionsNeverFalseRefuteNonAnchor: bool =
    (allNumeric and ancOovCount == 0) implies not(refuted)

  val invDisjointRareOrAnchorOovAlwaysRefuted: bool =
    ((ancOovCount > 0) or (not(allNumeric) and optHits == 0 and (oovCount > 0 or rareCount > 0))) implies refuted

  val invFirstTransitionNoCrossDocInflation: bool =
    (curScore <= docPeakScore) implies (promotedScore <= docPeakScore)

  val invFirstTransitionProtectsCallablePeak: bool =
    peakCallable implies (promotedScore == curScore)

  val invFirstTransitionReachesDocPeakOverNonCallable: bool =
    (not(peakCallable) and qualifiesFirst and curScore > 0 and curScore < docPeakScore) implies (promotedScore == docPeakScore)

  val invSingletonScopeSound: bool =
    singletonScopeCert iff (scopeLinkCount == 1 and soleMatchesPhrase)

  val invHop1DomainCoherence: bool =
    (not(compSec) and top1DomNonEmpty and not(hop1SameBaseDom)) implies not(hop1Admitted)

  val invRareAnchorCrossOriginAdmitted: bool =
    (isRareAnchor and sameBaseDom) implies rareAdmitted

  val invScaleInvariantDestControlPreserved: bool =
    (destCtrlScore >= minCtrlThresh(maxIdf)) implies composedHasCtrl

  val invExactPrefixMeasuredL2FitsBudget: bool =
    (preUsed + linBpe + 64 + 8 * nSecs <= effBud) implies
      (preUsed + l2Eff + linBpe + 64 + 8 * nSecs <= effBud)

  val invAll: bool = all {
    invSiblingNeverInflatesOptions,
    invMatchedNonAnchorOovNeverRefuted,
    invNumericOptionsNeverFalseRefuteNonAnchor,
    invDisjointRareOrAnchorOovAlwaysRefuted,
    invFirstTransitionNoCrossDocInflation,
    invFirstTransitionProtectsCallablePeak,
    invFirstTransitionReachesDocPeakOverNonCallable,
    invSingletonScopeSound,
    invHop1DomainCoherence,
    invRareAnchorCrossOriginAdmitted,
    invScaleInvariantDestControlPreserved,
    invExactPrefixMeasuredL2FitsBudget,
  }
}
