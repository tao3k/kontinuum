// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsEpistemicCollapseThinkOoppSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_epistemic_collapse_think_oopp_base {
  var callerCertRank: int
  var activeCertRank: int
  var inThinkPhase: int
  var thinkClosed: int
  var closeDelimLen: int
  var thinkToks: int
  var groundedHit: int
  var ooppActive: int
  var capturingSlab: int
  var peakTickets: int
  var pressureLevel: int
  var premountFilled: int
  var strictFpvLeakErr: int
  var slabOoppCorruptErr: int
  var noDelimCloseErr: int
  var answerCertDriftErr: int
  var staleDrafterErr: int
  var swapPressureFillErr: int
  var lowResKvCorruptErr: int
  var top1DropErr: int
  var coldModeBStormErr: int
  var modeBWinCooldownErr: int
  var overRamSwapLeakErr: int
  var modeAPrefixWasteErr: int
  var occupiedBaseOverwriteErr: int
  var overRamCapOversubErr: int
  var preadviseOverflowErr: int

  action init = all {
    callerCertRank' = 1,
    activeCertRank' = 1,
    inThinkPhase' = 0,
    thinkClosed' = 0,
    closeDelimLen' = 2,
    thinkToks' = 0,
    groundedHit' = 0,
    ooppActive' = 0,
    capturingSlab' = 0,
    peakTickets' = 1,
    pressureLevel' = 0,
    premountFilled' = 0,
    strictFpvLeakErr' = 0,
    slabOoppCorruptErr' = 0,
    noDelimCloseErr' = 0,
    answerCertDriftErr' = 0,
    staleDrafterErr' = 0,
    swapPressureFillErr' = 0,
    lowResKvCorruptErr' = 0,
    top1DropErr' = 0,
    coldModeBStormErr' = 0,
    modeBWinCooldownErr' = 0,
    overRamSwapLeakErr' = 0,
    modeAPrefixWasteErr' = 0,
    occupiedBaseOverwriteErr' = 0,
    overRamCapOversubErr' = 0,
    preadviseOverflowErr' = 0,
  }

  action beginQueryPrefillOopp: bool = all {
    (capturingSlab == 0),
    (callerCertRank < 2),
    ooppActive' = 1,
    peakTickets' = 3,
    activeCertRank' = callerCertRank,
    inThinkPhase' = 0,
    callerCertRank' = callerCertRank, thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks, groundedHit' = groundedHit, capturingSlab' = capturingSlab,
    pressureLevel' = pressureLevel, premountFilled' = premountFilled, strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr, noDelimCloseErr' = noDelimCloseErr, answerCertDriftErr' = answerCertDriftErr,
    staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr, lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr, modeBWinCooldownErr' = modeBWinCooldownErr,
    overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr, occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr, overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action enterThinkStratified: bool = all {
    (callerCertRank == 1),
    inThinkPhase' = 1,
    thinkClosed' = 0,
    thinkToks' = 0,
    groundedHit' = 0,
    ooppActive' = 0,
    activeCertRank' = 0,
    callerCertRank' = callerCertRank, closeDelimLen' = closeDelimLen, capturingSlab' = capturingSlab, peakTickets' = peakTickets, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr, noDelimCloseErr' = noDelimCloseErr, answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr,
    lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr, modeBWinCooldownErr' = modeBWinCooldownErr, overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr,
    occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr, overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action observeGroundedAndCollapseThink: bool = all {
    (inThinkPhase == 1),
    (thinkClosed == 0),
    (0 < closeDelimLen),
    groundedHit' = 1,
    thinkToks' = (thinkToks + 24),
    inThinkPhase' = 0,
    thinkClosed' = 1,
    activeCertRank' = callerCertRank,
    callerCertRank' = callerCertRank, closeDelimLen' = closeDelimLen, ooppActive' = ooppActive, capturingSlab' = capturingSlab, peakTickets' = peakTickets, pressureLevel' = pressureLevel,
    premountFilled' = premountFilled, strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr, noDelimCloseErr' = noDelimCloseErr, answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr,
    swapPressureFillErr' = swapPressureFillErr, lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr, modeBWinCooldownErr' = modeBWinCooldownErr, overRamSwapLeakErr' = overRamSwapLeakErr,
    modeAPrefixWasteErr' = modeAPrefixWasteErr, occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr, overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action runAnswerCollapseWave: bool = all {
    (inThinkPhase == 0),
    ooppActive' = 0,
    activeCertRank' = callerCertRank,
    peakTickets' = 1,
    callerCertRank' = callerCertRank, inThinkPhase' = inThinkPhase, thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks, groundedHit' = groundedHit,
    capturingSlab' = capturingSlab, pressureLevel' = pressureLevel, premountFilled' = premountFilled, strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr, noDelimCloseErr' = noDelimCloseErr,
    answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr, lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr,
    modeBWinCooldownErr' = modeBWinCooldownErr, overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr, occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr, overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action premountUnderPressure: bool = all {
    pressureLevel' = 1,
    premountFilled' = 0,
    callerCertRank' = callerCertRank, activeCertRank' = activeCertRank, inThinkPhase' = inThinkPhase, thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks,
    groundedHit' = groundedHit, ooppActive' = ooppActive, capturingSlab' = capturingSlab, peakTickets' = peakTickets, strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr,
    noDelimCloseErr' = noDelimCloseErr, answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr, lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr,
    coldModeBStormErr' = coldModeBStormErr, modeBWinCooldownErr' = modeBWinCooldownErr, overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr, occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr, overRamCapOversubErr' = overRamCapOversubErr,
    preadviseOverflowErr' = preadviseOverflowErr,
  }

  action baseStep = any {
    beginQueryPrefillOopp,
    enterThinkStratified,
    observeGroundedAndCollapseThink,
    runAnswerCollapseWave,
    premountUnderPressure,
  }

  val thinkOoppCollapseSafeInv = and {
    ((capturingSlab == 0) or (ooppActive == 0)),
    ((callerCertRank < 2) or (activeCertRank == 2)),
    ((inThinkPhase == 1) or (activeCertRank == callerCertRank)),
    (peakTickets <= 3),
    ((pressureLevel == 0) or (premountFilled == 0))
  }
  val zeroThinkOoppCollapseFaultsInv = and {
    (strictFpvLeakErr == 0),
    (slabOoppCorruptErr == 0),
    (noDelimCloseErr == 0),
    (answerCertDriftErr == 0),
    (staleDrafterErr == 0),
    (swapPressureFillErr == 0),
    (lowResKvCorruptErr == 0),
    (top1DropErr == 0),
    (coldModeBStormErr == 0),
    (modeBWinCooldownErr == 0),
    (overRamSwapLeakErr == 0),
    (modeAPrefixWasteErr == 0),
    (occupiedBaseOverwriteErr == 0),
    (overRamCapOversubErr == 0),
    (preadviseOverflowErr == 0)
  }

  val invAll = all {
    thinkOoppCollapseSafeInv,
    zeroThinkOoppCollapseFaultsInv,
  }
}

module ics_epistemic_collapse_think_oopp_spec {
  import ics_epistemic_collapse_think_oopp_base.*
  export ics_epistemic_collapse_think_oopp_base.*

  action step = baseStep

  run epistemicCollapseThinkOoppRun =
    init
      .then(beginQueryPrefillOopp)
      .then(enterThinkStratified)
      .then(observeGroundedAndCollapseThink)
      .then(runAnswerCollapseWave)
      .then(premountUnderPressure)
      .expect(and {
    ((capturingSlab == 0) or (ooppActive == 0)),
    ((callerCertRank < 2) or (activeCertRank == 2)),
    ((inThinkPhase == 1) or (activeCertRank == callerCertRank)),
    (peakTickets <= 3),
    ((pressureLevel == 0) or (premountFilled == 0)),
    (strictFpvLeakErr == 0),
    (slabOoppCorruptErr == 0),
    (noDelimCloseErr == 0),
    (answerCertDriftErr == 0),
    (staleDrafterErr == 0),
    (swapPressureFillErr == 0),
    (lowResKvCorruptErr == 0),
    (top1DropErr == 0),
    (coldModeBStormErr == 0),
    (modeBWinCooldownErr == 0),
    (overRamSwapLeakErr == 0),
    (modeAPrefixWasteErr == 0),
    (occupiedBaseOverwriteErr == 0),
    (overRamCapOversubErr == 0),
    (preadviseOverflowErr == 0)
  })
}

module neg1_strict_fpv_indirect_leak {
  import ics_epistemic_collapse_think_oopp_base.*

  action attackStrictFpvLeak: bool = all {
    strictFpvLeakErr' = 1,
    callerCertRank' = 2,
    activeCertRank' = 0,
    inThinkPhase' = inThinkPhase, thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks, groundedHit' = groundedHit, ooppActive' = ooppActive,
    capturingSlab' = capturingSlab, peakTickets' = peakTickets, pressureLevel' = pressureLevel, premountFilled' = premountFilled, slabOoppCorruptErr' = slabOoppCorruptErr, noDelimCloseErr' = noDelimCloseErr,
    answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr, lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr,
    modeBWinCooldownErr' = modeBWinCooldownErr, overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr, occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr, overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action step = any {
    baseStep,
    attackStrictFpvLeak,
  }
}

module neg2_slab_capture_oopp_corrupt {
  import ics_epistemic_collapse_think_oopp_base.*

  action attackSlabOoppCorrupt: bool = all {
    slabOoppCorruptErr' = 1,
    capturingSlab' = 1,
    ooppActive' = 1,
    callerCertRank' = callerCertRank, activeCertRank' = activeCertRank, inThinkPhase' = inThinkPhase, thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks,
    groundedHit' = groundedHit, peakTickets' = peakTickets, pressureLevel' = pressureLevel, premountFilled' = premountFilled, strictFpvLeakErr' = strictFpvLeakErr, noDelimCloseErr' = noDelimCloseErr,
    answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr, lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr,
    modeBWinCooldownErr' = modeBWinCooldownErr, overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr, occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr, overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action step = any {
    baseStep,
    attackSlabOoppCorrupt,
  }
}

module neg3_no_delimiter_force_close {
  import ics_epistemic_collapse_think_oopp_base.*

  action attackNoDelimForceClose: bool = all {
    noDelimCloseErr' = 1,
    closeDelimLen' = 0,
    thinkClosed' = 1,
    callerCertRank' = callerCertRank, activeCertRank' = activeCertRank, inThinkPhase' = inThinkPhase, thinkToks' = thinkToks, groundedHit' = groundedHit, ooppActive' = ooppActive,
    capturingSlab' = capturingSlab, peakTickets' = peakTickets, pressureLevel' = pressureLevel, premountFilled' = premountFilled, strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr,
    answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr, lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr,
    modeBWinCooldownErr' = modeBWinCooldownErr, overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr, occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr, overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action step = any {
    baseStep,
    attackNoDelimForceClose,
  }
}

module neg4_answer_cert_fails_snapback {
  import ics_epistemic_collapse_think_oopp_base.*

  action attackAnswerCertDrift: bool = all {
    answerCertDriftErr' = 1,
    inThinkPhase' = 0,
    callerCertRank' = 1,
    activeCertRank' = 0,
    thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks, groundedHit' = groundedHit, ooppActive' = ooppActive, capturingSlab' = capturingSlab,
    peakTickets' = peakTickets, pressureLevel' = pressureLevel, premountFilled' = premountFilled, strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr, noDelimCloseErr' = noDelimCloseErr,
    staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr, lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr, modeBWinCooldownErr' = modeBWinCooldownErr,
    overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr, occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr, overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action step = any {
    baseStep,
    attackAnswerCertDrift,
  }
}

module neg5_stale_drafter_cut_change {
  import ics_epistemic_collapse_think_oopp_base.*

  action attackStaleDrafterReuse: bool = all {
    staleDrafterErr' = 1,
    callerCertRank' = callerCertRank, activeCertRank' = activeCertRank, inThinkPhase' = inThinkPhase, thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks,
    groundedHit' = groundedHit, ooppActive' = ooppActive, capturingSlab' = capturingSlab, peakTickets' = peakTickets, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr, noDelimCloseErr' = noDelimCloseErr, answerCertDriftErr' = answerCertDriftErr, swapPressureFillErr' = swapPressureFillErr, lowResKvCorruptErr' = lowResKvCorruptErr,
    top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr, modeBWinCooldownErr' = modeBWinCooldownErr, overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr, occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr,
    overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action step = any {
    baseStep,
    attackStaleDrafterReuse,
  }
}

module neg6_pressure_premount_oversub {
  import ics_epistemic_collapse_think_oopp_base.*

  action attackPressurePremount: bool = all {
    swapPressureFillErr' = 1,
    pressureLevel' = 1,
    premountFilled' = 392,
    callerCertRank' = callerCertRank, activeCertRank' = activeCertRank, inThinkPhase' = inThinkPhase, thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks,
    groundedHit' = groundedHit, ooppActive' = ooppActive, capturingSlab' = capturingSlab, peakTickets' = peakTickets, strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr,
    noDelimCloseErr' = noDelimCloseErr, answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr, lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr,
    modeBWinCooldownErr' = modeBWinCooldownErr, overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr, occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr, overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action step = any {
    baseStep,
    attackPressurePremount,
  }
}

module neg7_low_res_prefill_union_kv_corrupt {
  import ics_epistemic_collapse_think_oopp_base.*

  action attackLowResPrefillUnion: bool = all {
    lowResKvCorruptErr' = 1,
    callerCertRank' = callerCertRank, activeCertRank' = activeCertRank, inThinkPhase' = inThinkPhase, thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks,
    groundedHit' = groundedHit, ooppActive' = ooppActive, capturingSlab' = capturingSlab, peakTickets' = peakTickets, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr, noDelimCloseErr' = noDelimCloseErr, answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr,
    top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr, modeBWinCooldownErr' = modeBWinCooldownErr, overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr, occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr,
    overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action step = any {
    baseStep,
    attackLowResPrefillUnion,
  }
}

module neg8_low_res_top1_drop {
  import ics_epistemic_collapse_think_oopp_base.*

  action attackLowResTop1Drop: bool = all {
    top1DropErr' = 1,
    callerCertRank' = callerCertRank, activeCertRank' = activeCertRank, inThinkPhase' = inThinkPhase, thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks,
    groundedHit' = groundedHit, ooppActive' = ooppActive, capturingSlab' = capturingSlab, peakTickets' = peakTickets, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr, noDelimCloseErr' = noDelimCloseErr, answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr,
    lowResKvCorruptErr' = lowResKvCorruptErr, coldModeBStormErr' = coldModeBStormErr, modeBWinCooldownErr' = modeBWinCooldownErr, overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr, occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr,
    overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action step = any {
    baseStep,
    attackLowResTop1Drop,
  }
}

module neg9_cold_e2addr_mode_b_storm {
  import ics_epistemic_collapse_think_oopp_base.*

  action attackColdModeBStorm: bool = all {
    coldModeBStormErr' = 1,
    callerCertRank' = callerCertRank, activeCertRank' = activeCertRank, inThinkPhase' = inThinkPhase, thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks,
    groundedHit' = groundedHit, ooppActive' = ooppActive, capturingSlab' = capturingSlab, peakTickets' = peakTickets, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr, noDelimCloseErr' = noDelimCloseErr, answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr,
    lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr, modeBWinCooldownErr' = modeBWinCooldownErr, overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr, occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr,
    overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action step = any {
    baseStep,
    attackColdModeBStorm,
  }
}

module neg10_mode_b_win_forced_cooldown {
  import ics_epistemic_collapse_think_oopp_base.*

  action attackModeBWinCooldown: bool = all {
    modeBWinCooldownErr' = 1,
    callerCertRank' = callerCertRank, activeCertRank' = activeCertRank, inThinkPhase' = inThinkPhase, thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks,
    groundedHit' = groundedHit, ooppActive' = ooppActive, capturingSlab' = capturingSlab, peakTickets' = peakTickets, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr, noDelimCloseErr' = noDelimCloseErr, answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr,
    lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr, overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr, occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr,
    overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action step = any {
    baseStep,
    attackModeBWinCooldown,
  }
}

module neg11_over_ram_page_cache_swap_leak {
  import ics_epistemic_collapse_think_oopp_base.*

  action attackOverRamSwapLeak: bool = all {
    overRamSwapLeakErr' = 1,
    callerCertRank' = callerCertRank, activeCertRank' = activeCertRank, inThinkPhase' = inThinkPhase, thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks,
    groundedHit' = groundedHit, ooppActive' = ooppActive, capturingSlab' = capturingSlab, peakTickets' = peakTickets, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr, noDelimCloseErr' = noDelimCloseErr, answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr,
    lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr, modeBWinCooldownErr' = modeBWinCooldownErr, modeAPrefixWasteErr' = modeAPrefixWasteErr, occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr,
    overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action step = any {
    baseStep,
    attackOverRamSwapLeak,
  }
}

module neg12_mode_a_miss_prefix_waste {
  import ics_epistemic_collapse_think_oopp_base.*

  action attackModeAPrefixWaste: bool = all {
    modeAPrefixWasteErr' = 1,
    callerCertRank' = callerCertRank, activeCertRank' = activeCertRank, inThinkPhase' = inThinkPhase, thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks,
    groundedHit' = groundedHit, ooppActive' = ooppActive, capturingSlab' = capturingSlab, peakTickets' = peakTickets, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr, noDelimCloseErr' = noDelimCloseErr, answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr,
    lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr, modeBWinCooldownErr' = modeBWinCooldownErr, overRamSwapLeakErr' = overRamSwapLeakErr, occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr,
    overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action step = any {
    baseStep,
    attackModeAPrefixWaste,
  }
}

module neg13_occupied_base_slot_overwrite {
  import ics_epistemic_collapse_think_oopp_base.*

  action attackOccupiedBaseOverwrite: bool = all {
    occupiedBaseOverwriteErr' = 1,
    callerCertRank' = callerCertRank, activeCertRank' = activeCertRank, inThinkPhase' = inThinkPhase, thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks,
    groundedHit' = groundedHit, ooppActive' = ooppActive, capturingSlab' = capturingSlab, peakTickets' = peakTickets, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr, noDelimCloseErr' = noDelimCloseErr, answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr,
    lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr, modeBWinCooldownErr' = modeBWinCooldownErr, overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr,
    overRamCapOversubErr' = overRamCapOversubErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action step = any {
    baseStep,
    attackOccupiedBaseOverwrite,
  }
}

module neg14_over_ram_cap_oversub {
  import ics_epistemic_collapse_think_oopp_base.*

  action attackOverRamCapOversub: bool = all {
    overRamCapOversubErr' = 1,
    callerCertRank' = callerCertRank, activeCertRank' = activeCertRank, inThinkPhase' = inThinkPhase, thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks,
    groundedHit' = groundedHit, ooppActive' = ooppActive, capturingSlab' = capturingSlab, peakTickets' = peakTickets, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr, noDelimCloseErr' = noDelimCloseErr, answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr,
    lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr, modeBWinCooldownErr' = modeBWinCooldownErr, overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr,
    occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr, preadviseOverflowErr' = preadviseOverflowErr,
  }

  action step = any {
    baseStep,
    attackOverRamCapOversub,
  }
}

module neg15_preadvise_overflow {
  import ics_epistemic_collapse_think_oopp_base.*

  action attackPreadviseOverflow: bool = all {
    preadviseOverflowErr' = 1,
    callerCertRank' = callerCertRank, activeCertRank' = activeCertRank, inThinkPhase' = inThinkPhase, thinkClosed' = thinkClosed, closeDelimLen' = closeDelimLen, thinkToks' = thinkToks,
    groundedHit' = groundedHit, ooppActive' = ooppActive, capturingSlab' = capturingSlab, peakTickets' = peakTickets, pressureLevel' = pressureLevel, premountFilled' = premountFilled,
    strictFpvLeakErr' = strictFpvLeakErr, slabOoppCorruptErr' = slabOoppCorruptErr, noDelimCloseErr' = noDelimCloseErr, answerCertDriftErr' = answerCertDriftErr, staleDrafterErr' = staleDrafterErr, swapPressureFillErr' = swapPressureFillErr,
    lowResKvCorruptErr' = lowResKvCorruptErr, top1DropErr' = top1DropErr, coldModeBStormErr' = coldModeBStormErr, modeBWinCooldownErr' = modeBWinCooldownErr, overRamSwapLeakErr' = overRamSwapLeakErr, modeAPrefixWasteErr' = modeAPrefixWasteErr,
    occupiedBaseOverwriteErr' = occupiedBaseOverwriteErr, overRamCapOversubErr' = overRamCapOversubErr,
  }

  action step = any {
    baseStep,
    attackPreadviseOverflow,
  }
}
