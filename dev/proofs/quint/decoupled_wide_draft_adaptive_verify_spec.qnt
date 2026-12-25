// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine Specification for Decoupled Wide-Block Async Drafting,
// Prefetch-Width Coherence, and Per-Wave Renewal-Optimal Verify-Width Selection
// (`dev/proofs/quint/decoupled_wide_draft_adaptive_verify_spec.qnt`).

module decoupled_wide_draft_adaptive_verify_spec {
  var inram: bool
  var maxBlk: int
  var activeBd: int
  var rawCap: int
  var pfValid: bool
  var pfAnchor: int
  var pfEpoch: int
  var pfTk: int
  var pfBd: int
  var ctxEpoch: int
  var pendingStash: int
  var vetoActive: bool
  var hardEscape: bool
  var lastReuseOk: bool
  var lastReuseMatchedBd: bool
  var lastVerifyWidth: int
  var lastChosenDominant: bool
  var extraRamBytes: int

  pure def pfReuseAdmissible(
      v: bool, pa: int, pe: int, pt: int, pb: int,
      ra: int, re: int, st: int, vet: bool, he: bool, rb: int): bool =
    v and pt >= 0 and pa == ra and pe == re and st == 0 and
    not(vet) and not(he) and (rb <= 0 or pb == rb)

  pure def wideDraftAdmissible(ir: bool, mb: int, rcap: int): bool =
    ir and mb >= 16 and rcap > 8

  pure def effDraftBd(ir: bool, mb: int, cur: int, rcap: int): int =
    if (wideDraftAdmissible(ir, mb, rcap)) 16
    else if (mb >= 8) (if (cur >= 16 and mb >= 16) 16 else 8)
    else 4

  pure def effVerifyCap(ir: bool, bd: int, rcap: int, ccap: int): int = {
    val rc = if (rcap < 1) 1 else rcap
    val cc = if (ccap < 1) 1 else ccap
    if (ir and bd >= 16 and rc > 8) (if (rc <= bd) rc else bd)
    else (if (cc <= rc) cc else rc)
  }

  pure def renewalBetter(elA: int, tauA: int, elB: int, tauB: int): bool =
    elA > 0 and tauA > 0 and elB > 0 and tauB > 0 and (elA * tauB > elB * tauA)

  pure def pickWidth(bBase: int, bWide: int, elB: int, tauB: int, elW: int, tauW: int): int =
    if (bWide > bBase and renewalBetter(elW, tauW, elB, tauB)) bWide else bBase

  action init = all {
    inram' = true,
    maxBlk' = 16,
    activeBd' = 16,
    rawCap' = 16,
    pfValid' = false,
    pfAnchor' = -1,
    pfEpoch' = 0,
    pfTk' = -1,
    pfBd' = 0,
    ctxEpoch' = 0,
    pendingStash' = 0,
    vetoActive' = false,
    hardEscape' = false,
    lastReuseOk' = false,
    lastReuseMatchedBd' = true,
    lastVerifyWidth' = 8,
    lastChosenDominant' = true,
    extraRamBytes' = 0,
  }

  action launchPrefetch = {
    nondet anc = oneOf(Set(10, 20, 30))
    nondet bd = oneOf(Set(8, 16))
    val effBd = if (bd <= maxBlk) bd else maxBlk
    all {
      pfValid' = true,
      pfAnchor' = anc,
      pfEpoch' = ctxEpoch,
      pfTk' = 1,
      pfBd' = effBd,
      activeBd' = effBd,
      inram' = inram, maxBlk' = maxBlk, rawCap' = rawCap,
      ctxEpoch' = ctxEpoch, pendingStash' = pendingStash,
      vetoActive' = vetoActive, hardEscape' = hardEscape,
      lastReuseOk' = lastReuseOk, lastReuseMatchedBd' = lastReuseMatchedBd,
      lastVerifyWidth' = lastVerifyWidth, lastChosenDominant' = lastChosenDominant,
      extraRamBytes' = 0,
    }
  }

  action tryReuseAndSelectWidth = {
    nondet anc = oneOf(Set(10, 20, 30))
    nondet reqBd = oneOf(Set(8, 16))
    nondet el8 = oneOf(Set(2200, 3200, 4200, 5500))
    nondet tailGain = oneOf(Set(0, 600, 1800, 3200))
    nondet tau8 = oneOf(Set(1800, 2000))
    nondet tau16 = oneOf(Set(2400, 2800))
    val effReq = if (reqBd <= maxBlk) reqBd else maxBlk
    val ok = pfReuseAdmissible(pfValid, pfAnchor, pfEpoch, pfTk, pfBd,
                               anc, ctxEpoch, pendingStash, vetoActive, hardEscape, effReq)
    val vcap = effVerifyCap(inram, effReq, rawCap, 8)
    val el16 = el8 + tailGain
    val chosen = if (vcap >= 16) pickWidth(8, 16, el8, tau8, el16, tau16) else 8
    val dom = if (chosen == 16) (el16 * tau8 > el8 * tau16) else true
    all {
      lastReuseOk' = ok,
      lastReuseMatchedBd' = (not(ok) or pfBd == effReq),
      lastVerifyWidth' = chosen,
      lastChosenDominant' = dom,
      pfValid' = false,
      pfTk' = -1,
      activeBd' = effDraftBd(inram, maxBlk, effReq, rawCap),
      inram' = inram, maxBlk' = maxBlk, rawCap' = rawCap,
      pfAnchor' = pfAnchor, pfEpoch' = pfEpoch, pfBd' = pfBd,
      ctxEpoch' = ctxEpoch, pendingStash' = pendingStash,
      vetoActive' = vetoActive, hardEscape' = hardEscape,
      extraRamBytes' = 0,
    }
  }

  action toggleRegime = {
    nondet ir = oneOf(Set(true, false))
    nondet rcap = oneOf(Set(8, 16))
    nondet vet = oneOf(Set(false, true))
    nondet he = oneOf(Set(false, true))
    nondet st = oneOf(Set(0, 1))
    all {
      inram' = ir,
      rawCap' = rcap,
      vetoActive' = vet,
      hardEscape' = he,
      pendingStash' = st,
      activeBd' = effDraftBd(ir, maxBlk, activeBd, rcap),
      ctxEpoch' = ctxEpoch + 1,
      maxBlk' = maxBlk, pfValid' = pfValid, pfAnchor' = pfAnchor,
      pfEpoch' = pfEpoch, pfTk' = pfTk, pfBd' = pfBd,
      lastReuseOk' = lastReuseOk, lastReuseMatchedBd' = lastReuseMatchedBd,
      lastVerifyWidth' = lastVerifyWidth, lastChosenDominant' = lastChosenDominant,
      extraRamBytes' = 0,
    }
  }

  action step = any { launchPrefetch, tryReuseAndSelectWidth, toggleRegime }

  val invPrefetchWidthCoherent = lastReuseMatchedBd
  val invActiveBdWithinMaxBlk  = activeBd >= 4 and activeBd <= maxBlk
  val invVerifyWidthBounded    = lastVerifyWidth >= 1 and lastVerifyWidth <= maxBlk
  val invWideDominant          = lastChosenDominant
  val invZeroExtraRam          = extraRamBytes == 0
  val invOverRamConservative   = inram or not(wideDraftAdmissible(inram, maxBlk, rawCap))

  val invAll =
    invPrefetchWidthCoherent and
    invActiveBdWithinMaxBlk and
    invVerifyWidthBounded and
    invWideDominant and
    invZeroExtraRam and
    invOverRamConservative
}
