// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Model-checked behavioral specification for `SG-5..SG-7`:
//   1. Adaptive KV-Cache Repeated-Shape Self-Synthesizing POO Grammar (`0-ULP` Soft-Shadow)
//   2. Multi-Field Speculative Lookahead Verification in `B <= 16` Coalesced Wave
//   3. Zero-Recompute Verified Tail Retention Across Open-Span Delimiters

module shannon_adaptive_kv_grammar_and_multi_field_collapse_spec {
  var explicitSchema: bool
  var seenCount: int
  var synthReady: bool
  var synthHardForced: bool
  var lastDiverged: bool
  var ulpViolations: int
  var isRecurrent: bool
  var posBefore: int
  var posAfter: int
  var rewindTarget: int
  var multiFieldBatch: int
  var multiFieldPacked: int
  var multiFieldAdmitted: bool
  var verifiedTailLen: int
  var nextForcedLen: int
  var retainedMatch: int
  var dfCap: int
  var graftedTotal: int

  pure def kvSynthAdmissible(expl: bool, seen: int, saved: int, cost: int): bool =
    (not(expl)) and (seen >= 2) and (seen * saved >= cost)

  pure def specMultiFieldAdmissible(rec: bool, b: int, f: int): bool =
    (not(rec)) and (b >= 2) and (b <= 16) and (f >= 2)

  pure def clampMin(a: int, b: int): int =
    if (a <= b) a else b

  action init = all {
    explicitSchema' = false,
    seenCount' = 0,
    synthReady' = false,
    synthHardForced' = false,
    lastDiverged' = false,
    ulpViolations' = 0,
    isRecurrent' = false,
    posBefore' = 0,
    posAfter' = 0,
    rewindTarget' = 0,
    multiFieldBatch' = 1,
    multiFieldPacked' = 1,
    multiFieldAdmitted' = false,
    verifiedTailLen' = 0,
    nextForcedLen' = 0,
    retainedMatch' = 0,
    dfCap' = 16,
    graftedTotal' = 1,
  }

  // Turn completes unschema'd repeated JSON shape observation -> two-hit ROI synthesis
  action stepObserveKvShape = {
    nondet expl = oneOf(Set(false, true))
    nondet saved = oneOf(Set(32, 64, 96))
    nondet cost = oneOf(Set(64, 96, 128))
    val nextSeen = if (expl) seenCount else (if (seenCount < 6) seenCount + 1 else 6)
    val admit = kvSynthAdmissible(expl, nextSeen, saved, cost)
    all {
      explicitSchema' = expl,
      seenCount' = nextSeen,
      synthReady' = (synthReady or admit),
      // SG-5 law: auto-synthesized grammars NEVER hard-force unschema'd requests
      synthHardForced' = false,
      lastDiverged' = false,
      ulpViolations' = ulpViolations,
      isRecurrent' = isRecurrent,
      posBefore' = posBefore,
      posAfter' = posAfter,
      rewindTarget' = rewindTarget,
      multiFieldBatch' = multiFieldBatch,
      multiFieldPacked' = multiFieldPacked,
      multiFieldAdmitted' = multiFieldAdmitted,
      verifiedTailLen' = verifiedTailLen,
      nextForcedLen' = nextForcedLen,
      retainedMatch' = retainedMatch,
      dfCap' = dfCap,
      graftedTotal' = graftedTotal,
    }
  }

  // Soft-shadow KV grammar grafts into DFlash wave (possibly diverging on Turn 3+)
  action stepSoftShadowWave = {
    nondet div = oneOf(Set(false, true))
    nondet dfN = oneOf(Set(2, 4, 8, 12, 16))
    nondet softN = oneOf(Set(2, 4, 6, 8))
    nondet cap = oneOf(Set(8, 16))
    val gTot = clampMin(cap, dfN + (if (synthReady) softN else 0))
    val badUlp = if (synthHardForced and div) 1 else 0
    all {
      explicitSchema' = explicitSchema,
      seenCount' = seenCount,
      synthReady' = synthReady,
      synthHardForced' = false,
      lastDiverged' = div,
      ulpViolations' = ulpViolations + badUlp,
      isRecurrent' = isRecurrent,
      posBefore' = posBefore,
      posAfter' = posAfter,
      rewindTarget' = rewindTarget,
      multiFieldBatch' = multiFieldBatch,
      multiFieldPacked' = multiFieldPacked,
      multiFieldAdmitted' = multiFieldAdmitted,
      verifiedTailLen' = verifiedTailLen,
      nextForcedLen' = nextForcedLen,
      retainedMatch' = retainedMatch,
      dfCap' = cap,
      graftedTotal' = gTot,
    }
  }

  // Multi-field speculative lookahead verification in B <= 16 coalesced wave
  action stepMultiFieldSpec = {
    nondet rec = oneOf(Set(false, true))
    nondet b = oneOf(Set(1, 6, 12, 16, 20, 24))
    nondet f = oneOf(Set(1, 2, 3, 4))
    nondet p0 = oneOf(Set(32, 64, 128))
    nondet row = oneOf(Set(0, 3, 7, 11))
    nondet altOk = oneOf(Set(false, true))
    val adm = specMultiFieldAdmissible(rec, b, f)
    val effB = if (adm) b else 1
    val p1 = p0 + effB
    val rTgt = clampMin(p1, p0 + row + (if (altOk) 1 else 0))
    all {
      explicitSchema' = true,
      seenCount' = seenCount,
      synthReady' = synthReady,
      synthHardForced' = false,
      lastDiverged' = false,
      ulpViolations' = ulpViolations,
      isRecurrent' = rec,
      posBefore' = p0,
      posAfter' = p1,
      rewindTarget' = rTgt,
      multiFieldBatch' = b,
      multiFieldPacked' = f,
      multiFieldAdmitted' = adm,
      verifiedTailLen' = verifiedTailLen,
      nextForcedLen' = nextForcedLen,
      retainedMatch' = retainedMatch,
      dfCap' = dfCap,
      graftedTotal' = graftedTotal,
    }
  }

  // Open-span delimiter closes with already-verified trailing tokens matching next forced key
  action stepOpenSpanTailRetain = {
    nondet p0 = oneOf(Set(32, 64, 128))
    nondet body = oneOf(Set(1, 4, 8))
    nondet closeN = oneOf(Set(1))
    nondet vTail = oneOf(Set(0, 3, 6, 10))
    nondet nextF = oneOf(Set(2, 5, 8))
    nondet mRaw = oneOf(Set(0, 2, 5, 8))
    val m = clampMin(mRaw, clampMin(vTail, nextF))
    val p1 = p0 + 1 + body + closeN + vTail
    val rTgt = clampMin(p1, p0 + 1 + body + closeN + m)
    all {
      explicitSchema' = true,
      seenCount' = seenCount,
      synthReady' = synthReady,
      synthHardForced' = false,
      lastDiverged' = false,
      ulpViolations' = ulpViolations,
      isRecurrent' = false,
      posBefore' = p0,
      posAfter' = p1,
      rewindTarget' = rTgt,
      multiFieldBatch' = multiFieldBatch,
      multiFieldPacked' = multiFieldPacked,
      multiFieldAdmitted' = false,
      verifiedTailLen' = vTail,
      nextForcedLen' = nextF,
      retainedMatch' = m,
      dfCap' = dfCap,
      graftedTotal' = graftedTotal,
    }
  }

  action step = any {
    stepObserveKvShape,
    stepSoftShadowWave,
    stepMultiFieldSpec,
    stepOpenSpanTailRetain,
  }

  val invSoftShadowZeroUlp =
    (not(synthHardForced)) and (ulpViolations == 0)

  val invOneShotNeverSynthesizes =
    (seenCount < 2) implies (not(synthReady))

  val invSoftGraftBounded =
    graftedTotal <= dfCap

  val invMultiFieldSafeBounds =
    multiFieldAdmitted implies ((not(isRecurrent)) and (multiFieldBatch >= 2) and (multiFieldBatch <= 16) and (multiFieldPacked >= 2))

  val invRewindStrictlyInBounds =
    (posBefore <= rewindTarget) and (rewindTarget <= posAfter)

  val invRetainedPrefixValid =
    (retainedMatch <= verifiedTailLen) and (retainedMatch <= nextForcedLen)

  val invAll =
    invSoftShadowZeroUlp and
    invOneShotNeverSynthesizes and
    invSoftGraftBounded and
    invMultiFieldSafeBounds and
    invRewindStrictlyInBounds and
    invRetainedPrefixValid
}
