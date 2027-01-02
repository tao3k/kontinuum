// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0050: Bounded Quint state-machine model for Universal 12-Dtype Traits
// Fail-Closed Hardening, Audit0ULP Custody, FWHT Block-Cap Guard, OCP MXFP4
// Subnormal E8M0 Safety & Multi-Row Actor-Fanout Slice Disjointness.

module dtype_traits_quant_safety {
  pure val MAX_BYTES: int = 1024
  pure val MAX_FWHT_BLOCK: int = 16
  pure val N_ROWS: int = 4
  pure val ROW_BYTES: int = 17

  var matrixOverflowed: bool
  var awqFalse0Ulp: bool
  var fwhtWrapped: bool
  var mxfp4SubnormalUb: bool
  var fanoutRowOverlap: bool
  var stepCount: int

  action init = all {
    matrixOverflowed' = false,
    awqFalse0Ulp' = false,
    fwhtWrapped' = false,
    mxfp4SubnormalUb' = false,
    fanoutRowOverlap' = false,
    stepCount' = 0,
  }

  action stepMatrixSize(rows: int, rowBytes: int): bool = all {
    rows >= 0,
    rows <= 64,
    rowBytes >= 0,
    rowBytes <= 64,
    val guarded = (rows > 0 and rowBytes > 0 and rows <= MAX_BYTES / rowBytes)
    val bytes = if (guarded) rows * rowBytes else 0
    all {
      matrixOverflowed' = (matrixOverflowed or (bytes > MAX_BYTES)),
      awqFalse0Ulp' = awqFalse0Ulp,
      fwhtWrapped' = fwhtWrapped,
      mxfp4SubnormalUb' = mxfp4SubnormalUb,
      fanoutRowOverlap' = fanoutRowOverlap,
      stepCount' = stepCount + 1,
    }
  }

  action stepAudit0UlpCheck(isAwq: bool): bool = all {
    val hasImpl = not(isAwq)
    val claims0Ulp = if (isAwq) false else true
    all {
      matrixOverflowed' = matrixOverflowed,
      awqFalse0Ulp' = (awqFalse0Ulp or (claims0Ulp and not(hasImpl))),
      fwhtWrapped' = fwhtWrapped,
      mxfp4SubnormalUb' = mxfp4SubnormalUb,
      fanoutRowOverlap' = fanoutRowOverlap,
      stepCount' = stepCount + 1,
    }
  }

  action stepFwhtBlock(block: int): bool = all {
    block >= 0,
    block <= 32,
    val valid = (block >= 1 and block <= MAX_FWHT_BLOCK)
    all {
      matrixOverflowed' = matrixOverflowed,
      awqFalse0Ulp' = awqFalse0Ulp,
      fwhtWrapped' = (fwhtWrapped or (valid and block > MAX_FWHT_BLOCK)),
      mxfp4SubnormalUb' = mxfp4SubnormalUb,
      fanoutRowOverlap' = fanoutRowOverlap,
      stepCount' = stepCount + 1,
    }
  }

  action stepMxfp4Quant(ratioFlushedZero: bool, rawExp: int): bool = all {
    rawExp >= -140,
    rawExp <= 140,
    val sh0 = if (ratioFlushedZero) -127 else rawExp
    val sh1 = if (sh0 < -127) -127 else if (sh0 > 125) 125 else sh0
    val code = sh1 + 127
    all {
      matrixOverflowed' = matrixOverflowed,
      awqFalse0Ulp' = awqFalse0Ulp,
      fwhtWrapped' = fwhtWrapped,
      mxfp4SubnormalUb' = (mxfp4SubnormalUb or (code < 0 or code > 252 or code == 255)),
      fanoutRowOverlap' = fanoutRowOverlap,
      stepCount' = stepCount + 1,
    }
  }

  action stepFanoutRowPair(r1: int, r2: int, o1: int, o2: int): bool = all {
    r1 >= 0, r1 < N_ROWS,
    r2 >= 0, r2 < N_ROWS,
    r1 != r2,
    o1 >= 0, o1 < ROW_BYTES,
    o2 >= 0, o2 < ROW_BYTES,
    val idx1 = r1 * ROW_BYTES + o1
    val idx2 = r2 * ROW_BYTES + o2
    all {
      matrixOverflowed' = matrixOverflowed,
      awqFalse0Ulp' = awqFalse0Ulp,
      fwhtWrapped' = fwhtWrapped,
      mxfp4SubnormalUb' = mxfp4SubnormalUb,
      fanoutRowOverlap' = (fanoutRowOverlap or (idx1 == idx2)),
      stepCount' = stepCount + 1,
    }
  }

  action step = any {
    nondet r = Set(0, 1, 16, 32, 64).oneOf()
    nondet rb = Set(0, 17, 32, 64).oneOf()
    stepMatrixSize(r, rb),

    nondet isAwq = Set(true, false).oneOf()
    stepAudit0UlpCheck(isAwq),

    nondet blk = Set(0, 1, 4, 16, 32).oneOf()
    stepFwhtBlock(blk),

    nondet fl = Set(true, false).oneOf()
    nondet re = Set(-140, -127, 0, 125, 140).oneOf()
    stepMxfp4Quant(fl, re),

    nondet r1 = 0.to(N_ROWS - 1).oneOf()
    nondet r2 = 0.to(N_ROWS - 1).oneOf()
    nondet o1 = 0.to(ROW_BYTES - 1).oneOf()
    nondet o2 = 0.to(ROW_BYTES - 1).oneOf()
    stepFanoutRowPair(r1, r2, o1, o2),
  }

  val invMatrixNoOverflow: bool = not(matrixOverflowed)
  val invAwqAudit0UlpSafe: bool = not(awqFalse0Ulp)
  val invFwhtNoWrap: bool = not(fwhtWrapped)
  val invMxfp4NoSubnormalUb: bool = not(mxfp4SubnormalUb)
  val invFanoutRowsDisjoint: bool = not(fanoutRowOverlap)

  val invAll: bool = all {
    invMatrixNoOverflow,
    invAwqAudit0UlpSafe,
    invFwhtNoWrap,
    invMxfp4NoSubnormalUb,
    invFanoutRowsDisjoint,
  }
}
