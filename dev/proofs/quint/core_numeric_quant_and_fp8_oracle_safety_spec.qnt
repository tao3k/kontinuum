// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `models/oracles/core-oracles.ss`
// (Target: `core-numeric-quant-and-fp8-oracle-safety`).

module core_numeric_quant_and_fp8_oracle_safety_spec {
  var headDim: int
  var ropeDim: int
  var scaleCols: int
  var colIdx: int
  var blockCol: int
  var finiteInputs: bool
  var unsafeObserved: bool

  action init = all {
    headDim' = 8,
    ropeDim' = 4,
    scaleCols' = 2,
    colIdx' = 0,
    blockCol' = 4,
    finiteInputs' = true,
    unsafeObserved' = false,
  }

  action stepOracleGeometry(nextRope: int, nextCol: int): bool = all {
    nextRope >= 0,
    nextRope <= headDim,
    nextRope % 2 == 0,
    nextCol >= 0,
    nextCol < scaleCols * blockCol,
    headDim' = headDim,
    ropeDim' = nextRope,
    scaleCols' = scaleCols,
    colIdx' = nextCol,
    blockCol' = blockCol,
    finiteInputs' = true,
    unsafeObserved' = if (nextCol >= scaleCols * blockCol or nextRope > headDim) true else unsafeObserved,
  }

  action step = any {
    nondet r = oneOf(Set(2, 4, 6, 8))
    nondet c = oneOf(Set(0, 3, 4, 7))
    stepOracleGeometry(r, c),
  }

  val invAll =
    headDim >= 2 and
    ropeDim >= 0 and ropeDim <= headDim and ropeDim % 2 == 0 and
    scaleCols >= 1 and blockCol >= 1 and
    colIdx >= 0 and colIdx < scaleCols * blockCol and
    finiteInputs and
    not(unsafeObserved)
}
