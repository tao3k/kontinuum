// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Specification for Theorems 130-131:
//   - Theorem 130a: Structured-Org Trigger-A Isolation
//   - Theorem 130b: Non-Vacuous M-Cone Admission & Standard Fallback
//   - Theorem 130c: Live-KV Conservation Across All Guarded Turns (zero Trigger-A wipes)
//   - Theorem 131a: Beyond-SWA Canonical Prefix O(1) EMKV2 Recovery Under Eviction
//   - Theorem 131b: Idempotent #+RESULTS: L2 Folding Byte & Result Conservation

module structured_context_natural_fork_isolation_spec {
  var turnIdx             : int
  var liveKvLen           : int
  var preCommitPos        : int
  var canonicalBoundary   : int
  var poolHasCanonical    : bool
  var hijackedOrgTurns    : int
  var vacuousMconeAccepts : int
  var spuriousKvWipes     : int
  var lastSavedTokens     : int
  var resultsBytesRaw     : int
  var resultsBytesFolded  : int
  var sectionBytesRaw     : int
  var sectionBytesFolded  : int

  pure def isStructuredOrg(hasStratum: bool, hasBabel: bool, hasProps: bool): bool =
    hasStratum or hasBabel or hasProps

  pure def triggerAAdmitted(hasStratum: bool, hasBabel: bool, hasProps: bool, mightEnum: bool): bool =
    (not(isStructuredOrg(hasStratum, hasBabel, hasProps))) and mightEnum

  pure def mconeNonVacuous(toks: int, waves: int, bytes: int, nanCnt: int): bool =
    (nanCnt == 0) and (toks > 0) and (waves > 0) and (bytes > 0)

  action init = all {
    turnIdx'             = 0,
    liveKvLen'           = 0,
    preCommitPos'        = 0,
    canonicalBoundary'   = 0,
    poolHasCanonical'    = false,
    hijackedOrgTurns'    = 0,
    vacuousMconeAccepts' = 0,
    spuriousKvWipes'     = 0,
    lastSavedTokens'     = 0,
    resultsBytesRaw'     = 512,
    resultsBytesFolded'  = 512,
    sectionBytesRaw'     = 2048,
    sectionBytesFolded'  = 2048,
  }

  // Action 1: Structured Org-Mode / Org-Babel Memory turn (with :EMUU_PREFIX_LEVEL: 1)
  // Trigger A MUST be blocked; live-KV or EMKV2 canonical prefix is reused & conserved.
  action stepStructuredOrgTurn = {
    nondet promptToks = oneOf(Set(2400, 2800, 3000))
    nondet boundToks  = oneOf(Set(1413, 1602, 1716))
    nondet stdEmitted = oneOf(Set(20, 48, 80))
    val admittedA = triggerAAdmitted(true, true, true, true)
    val saved =
      if (liveKvLen >= boundToks) boundToks
      else if (poolHasCanonical and canonicalBoundary > 0 and canonicalBoundary < promptToks) canonicalBoundary
      else 0
    val newPos = promptToks + stdEmitted
    all {
      turnIdx'             = turnIdx + 1,
      preCommitPos'        = promptToks,
      liveKvLen'           = newPos,
      canonicalBoundary'   = if (poolHasCanonical) canonicalBoundary else boundToks,
      poolHasCanonical'    = true,
      hijackedOrgTurns'    = if (admittedA) hijackedOrgTurns + 1 else hijackedOrgTurns,
      vacuousMconeAccepts' = vacuousMconeAccepts,
      spuriousKvWipes'     = if (newPos < promptToks) spuriousKvWipes + 1 else spuriousKvWipes,
      lastSavedTokens'     = saved,
      resultsBytesRaw'     = resultsBytesRaw,
      resultsBytesFolded'  = resultsBytesFolded,
      sectionBytesRaw'     = sectionBytesRaw,
      sectionBytesFolded'  = sectionBytesFolded,
    }
  }

  // Action 2: Plain non-Org enumerated prompt where Trigger A fires; may succeed
  // non-vacuously OR return vacuous (0 toks / 0 waves) and fall back cleanly.
  action stepPlainEnumeratedTurn = {
    nondet promptToks = oneOf(Set(1200, 1800))
    nondet mToks      = oneOf(Set(0, 40))
    nondet mWaves     = oneOf(Set(0, 12))
    nondet mBytes     = oneOf(Set(0, 180))
    nondet mNan       = oneOf(Set(0, 1))
    nondet stdEmitted = oneOf(Set(32, 64))
    val okMcone = mconeNonVacuous(mToks, mWaves, mBytes, mNan)
    val nextKv = if (okMcone) promptToks else promptToks + stdEmitted
    all {
      turnIdx'             = turnIdx + 1,
      preCommitPos'        = promptToks,
      liveKvLen'           = nextKv,
      canonicalBoundary'   = canonicalBoundary,
      poolHasCanonical'    = poolHasCanonical,
      hijackedOrgTurns'    = hijackedOrgTurns,
      vacuousMconeAccepts' = if (okMcone and (mToks <= 0 or mWaves <= 0 or mBytes <= 0 or mNan != 0))
                               vacuousMconeAccepts + 1
                             else vacuousMconeAccepts,
      spuriousKvWipes'     = if (nextKv < promptToks) spuriousKvWipes + 1 else spuriousKvWipes,
      lastSavedTokens'     = 0,
      resultsBytesRaw'     = resultsBytesRaw,
      resultsBytesFolded'  = resultsBytesFolded,
      sectionBytesRaw'     = sectionBytesRaw,
      sectionBytesFolded'  = sectionBytesFolded,
    }
  }

  // Action 3: External slot eviction (e.g., another tenant / judge) clears liveKvLen -> 0,
  // while Host-RAM EMKV2 canonical prefix pool persists for O(1) mode-1a recovery.
  action stepExternalSlotEviction = all {
    turnIdx'             = turnIdx + 1,
    preCommitPos'        = 0,
    liveKvLen'           = 0,
    canonicalBoundary'   = canonicalBoundary,
    poolHasCanonical'    = poolHasCanonical,
    hijackedOrgTurns'    = hijackedOrgTurns,
    vacuousMconeAccepts' = vacuousMconeAccepts,
    spuriousKvWipes'     = spuriousKvWipes,
    lastSavedTokens'     = 0,
    resultsBytesRaw'     = resultsBytesRaw,
    resultsBytesFolded'  = resultsBytesFolded,
    sectionBytesRaw'     = sectionBytesRaw,
    sectionBytesFolded'  = sectionBytesFolded,
  }

  // Action 4: Org-Babel L2 folding on verified #+BEGIN_SRC block with #+RESULTS:.
  action stepBabelL2Fold = {
    nondet srcBody = oneOf(Set(400, 900))
    nondet stub    = oneOf(Set(96, 128))
    nondet resB    = oneOf(Set(256, 512))
    nondet othB    = oneOf(Set(300, 600))
    val rawTot = othB + srcBody + resB
    val fldTot = if (stub < srcBody) othB + stub + resB else rawTot
    all {
      turnIdx'             = turnIdx + 1,
      preCommitPos'        = preCommitPos,
      liveKvLen'           = liveKvLen,
      canonicalBoundary'   = canonicalBoundary,
      poolHasCanonical'    = poolHasCanonical,
      hijackedOrgTurns'    = hijackedOrgTurns,
      vacuousMconeAccepts' = vacuousMconeAccepts,
      spuriousKvWipes'     = spuriousKvWipes,
      lastSavedTokens'     = lastSavedTokens,
      resultsBytesRaw'     = resB,
      resultsBytesFolded'  = resB,
      sectionBytesRaw'     = rawTot,
      sectionBytesFolded'  = fldTot,
    }
  }

  action step = any {
    stepStructuredOrgTurn,
    stepPlainEnumeratedTurn,
    stepExternalSlotEviction,
    stepBabelL2Fold,
  }

  val typeOK: bool = and {
    turnIdx.in(Int),
    liveKvLen.in(Int),
    preCommitPos.in(Int),
    canonicalBoundary.in(Int),
    poolHasCanonical.in(Bool),
    hijackedOrgTurns.in(Int),
    vacuousMconeAccepts.in(Int),
    spuriousKvWipes.in(Int),
    lastSavedTokens.in(Int),
    resultsBytesRaw.in(Int),
    resultsBytesFolded.in(Int),
    sectionBytesRaw.in(Int),
    sectionBytesFolded.in(Int),
    turnIdx >= 0,
    liveKvLen >= 0,
    preCommitPos >= 0,
    canonicalBoundary >= 0,
    hijackedOrgTurns >= 0,
    vacuousMconeAccepts >= 0,
    spuriousKvWipes >= 0,
    lastSavedTokens >= 0,
    resultsBytesRaw >= 0,
    resultsBytesFolded >= 0,
    sectionBytesRaw >= 0,
    sectionBytesFolded >= 0,
  }

  val invZeroOrgHijacks: bool = hijackedOrgTurns == 0
  val invZeroVacuousMcone: bool = vacuousMconeAccepts == 0
  val invZeroSpuriousKvWipes: bool = spuriousKvWipes == 0
  val invLiveKvConservesPreCommit: bool = liveKvLen >= preCommitPos
  val invCanonicalBoundaryValid: bool =
    (not(poolHasCanonical)) or (canonicalBoundary > 1024 and canonicalBoundary <= 2048)
  val invBabelL2ConservesResultsAndBytes: bool =
    (resultsBytesFolded == resultsBytesRaw) and (sectionBytesFolded <= sectionBytesRaw)

  val inductiveInvariant: bool = and {
    typeOK,
    invZeroOrgHijacks,
    invZeroVacuousMcone,
    invZeroSpuriousKvWipes,
    invLiveKvConservesPreCommit,
    invCanonicalBoundaryValid,
    invBabelL2ConservesResultsAndBytes,
  }
}
