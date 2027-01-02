// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stage B: Recurrent GDN-Snapshot Multi-Field Structural Collapse Spec.

module recurrent_multi_field_collapse_spec {

  pure def multiFieldRecurrentWaveAdmissible(
    isRecurrent: bool,
    recurSnapReady: bool,
    ooppCompacted: bool,
    batchN: int,
    fieldCnt: int,
    maxBatch: int,
    uCnt: int,
    slMaxU: int
  ): bool =
    (not(isRecurrent) or (recurSnapReady and not(ooppCompacted) and maxBatch <= 64)) and
    fieldCnt >= 2 and batchN >= 2 and batchN <= maxBatch and
    uCnt >= 2 and uCnt <= slMaxU

  var kvPos: int
  var gdnPos: int
  var multiFieldWaves: int
  var exactFullHits: int
  var partialReplays: int
  var overflowViolations: int

  action init = all {
    kvPos' = 41,
    gdnPos' = 41,
    multiFieldWaves' = 0,
    exactFullHits' = 0,
    partialReplays' = 0,
    overflowViolations' = 0,
  }

  action stepRecurrentMultiFieldWave = {
    nondet batchN = oneOf(Set(24, 36, 48, 60))
    nondet fieldCnt = oneOf(Set(2, 3, 4, 6))
    nondet matchKind = oneOf(Set(0, 1, 2)) // 0=full match, 1=partial mismatch, 2=zero-prefix rewind
    val adm = multiFieldRecurrentWaveAdmissible(true, true, false, batchN, fieldCnt, 64, 8, 15)
    val rTgt =
      if (matchKind == 0) kvPos + batchN
      else if (matchKind == 1) kvPos + (batchN / 2)
      else kvPos
    // After snapshot + wave + exact restore/replay:
    val newGdnPos =
      if (rTgt >= kvPos + batchN) kvPos + batchN
      else if (rTgt <= kvPos) kvPos
      else kvPos + (rTgt - kvPos)
    all {
      adm,
      kvPos' = rTgt,
      gdnPos' = newGdnPos,
      multiFieldWaves' = multiFieldWaves + 1,
      exactFullHits' = exactFullHits + (if (matchKind == 0) 1 else 0),
      partialReplays' = partialReplays + (if (matchKind == 1) 1 else 0),
      overflowViolations' = overflowViolations + (if (batchN > 64) 1 else 0),
    }
  }

  action stepFailClosedNoSnap = {
    val adm = multiFieldRecurrentWaveAdmissible(true, false, false, 48, 4, 64, 8, 15)
    all {
      not(adm),
      kvPos' = kvPos,
      gdnPos' = gdnPos,
      multiFieldWaves' = multiFieldWaves,
      exactFullHits' = exactFullHits,
      partialReplays' = partialReplays,
      overflowViolations' = overflowViolations,
    }
  }

  action step = any { stepRecurrentMultiFieldWave, stepFailClosedNoSnap }

  val invAll =
    kvPos == gdnPos and
    overflowViolations == 0
}
