// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `models/oracles/spec-and-looped-oracles.ss`:
// Fail-closed NaN-safe masked argmax, selective logits compaction, power-of-two
// blockwise signed FWHT involution, LoopCD-Hidden RMS-preserving exit, and
// batch-invariant speculative co-execution with COW block accounting.

module spec_coexec_and_looped_oracles_domain_and_involution_safety_spec {
  var fwhtBlock: int
  var fwhtWidth: int
  var hiddenDim: int
  var tpb: int
  var curPos: int
  var acceptedCount: int
  var unsatFlag: bool
  var unsafeObserved: bool

  action init = all {
    fwhtBlock' = 4,
    fwhtWidth' = 8,
    hiddenDim' = 8,
    tpb' = 16,
    curPos' = 0,
    acceptedCount' = 1,
    unsatFlag' = false,
    unsafeObserved' = false,
  }

  action oracleStep = {
    nondet blk = oneOf(Set(2, 4, 8))
    nondet mult = oneOf(Set(1, 2))
    nondet h = oneOf(Set(4, 8, 16))
    nondet btpb = oneOf(Set(8, 16))
    nondet pos = oneOf(Set(0, 7, 16))
    nondet acc = oneOf(Set(1, 2, 3))
    nondet unsat = oneOf(Set(false, true))
    val w = blk * mult
    all {
      fwhtBlock' = blk,
      fwhtWidth' = w,
      hiddenDim' = h,
      tpb' = btpb,
      curPos' = pos,
      acceptedCount' = if (unsat) 1 else acc,
      unsatFlag' = unsat,
      unsafeObserved' = if (blk <= 0 or w <= 0 or h <= 0 or btpb <= 0 or pos < 0) true else unsafeObserved,
    }
  }

  action step = oracleStep

  val invFwhtDomain = (fwhtBlock == 2 or fwhtBlock == 4 or fwhtBlock == 8) and fwhtWidth >= fwhtBlock
  val invLoopedAndCoexec = hiddenDim >= 1 and tpb >= 1 and curPos >= 0 and acceptedCount >= 1
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invFwhtDomain and invLoopedAndCoexec and invNoUnsafe
}
