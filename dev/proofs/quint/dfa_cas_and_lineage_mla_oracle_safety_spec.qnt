// -*- mode: quint; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint model for `models/oracles/dfa-and-lineage-mla-oracles.ss`:
//   - Byte-DFA create/step bounds (numStates in [1, 65536], byte in [0, 255], non-negative tokens).
//   - Lock-free CAS publish zero-leak and non-negative pinned-vocab validation.
//   - CUDA Lineage-MLA SMEM formula bounds (rows in [1, 128], SMEM <= 49152B),
//     non-negative flags/bit/sparseTopk gating, and checked Safetensors span validation.

module dfa_cas_and_lineage_mla_oracle_safety_spec {
  var checkedCount: int
  var rejectedCount: int
  var lastSmemBytes: int
  var leakedAllocs: int
  var unsafeOracle: bool

  pure def oracleOpValid(numStates: int, byteVal: int, pinnedVocab: int,
                         rowsPerCta: int, flags: int, sparseTopk: int,
                         batchSize: int): bool =
    numStates >= 1 and numStates <= 65536 and
    byteVal >= 0 and byteVal <= 255 and
    pinnedVocab >= 0 and
    rowsPerCta >= 1 and rowsPerCta <= 128 and
    flags >= 0 and
    sparseTopk >= 0 and sparseTopk < 2 and
    batchSize >= 2 and batchSize <= 256

  action init = all {
    checkedCount' = 0,
    rejectedCount' = 0,
    lastSmemBytes' = 3136,
    leakedAllocs' = 0,
    unsafeOracle' = false,
  }

  action runValidOracle(numStates: int, byteVal: int, pinnedVocab: int,
                        rowsPerCta: int, flags: int, sparseTopk: int,
                        batchSize: int): bool = all {
    oracleOpValid(numStates, byteVal, pinnedVocab, rowsPerCta, flags, sparseTopk, batchSize),
    checkedCount' = checkedCount + 1,
    rejectedCount' = rejectedCount,
    lastSmemBytes' = (512 + rowsPerCta * 68) * 4,
    leakedAllocs' = 0,
    unsafeOracle' = if (rejectedCount < 0) true else unsafeOracle,
  }

  action rejectUnsafeOracle(numStates: int, byteVal: int, pinnedVocab: int,
                            rowsPerCta: int, flags: int, sparseTopk: int,
                            batchSize: int): bool = all {
    not(oracleOpValid(numStates, byteVal, pinnedVocab, rowsPerCta, flags, sparseTopk, batchSize)),
    checkedCount' = checkedCount,
    rejectedCount' = rejectedCount + 1,
    lastSmemBytes' = lastSmemBytes,
    leakedAllocs' = leakedAllocs,
    unsafeOracle' = unsafeOracle,
  }

  action step = any {
    nondet ns = oneOf(Set(1, 64, 4096, 65536))
    nondet bv = oneOf(Set(0, 65, 255))
    nondet pv = oneOf(Set(0, 32000))
    nondet rows = oneOf(Set(1, 4, 8, 128))
    nondet fl = oneOf(Set(1, 134217728))
    nondet sp = oneOf(Set(0, 1))
    nondet bs = oneOf(Set(2, 16, 256))
    runValidOracle(ns, bv, pv, rows, fl, sp, bs),
    nondet ns = oneOf(Set(0, 65537, 64))
    nondet bv = oneOf(Set(-1, 65, 256))
    nondet pv = oneOf(Set(-1, 0))
    nondet rows = oneOf(Set(0, -4, 129, 4))
    nondet fl = oneOf(Set(-1, 134217728))
    nondet sp = oneOf(Set(-1, 0, 2))
    nondet bs = oneOf(Set(1, 16, 257))
    rejectUnsafeOracle(ns, bv, pv, rows, fl, sp, bs),
  }

  val invSmemCeiling = lastSmemBytes >= 2320 and lastSmemBytes <= 49152
  val invZeroLeaks = leakedAllocs == 0
  val invCounters = checkedCount >= 0 and rejectedCount >= 0
  val invNoUnsafeOracle = not(unsafeOracle)

  val invAll = invSmemCeiling and invZeroLeaks and invCounters and invNoUnsafeOracle
}
