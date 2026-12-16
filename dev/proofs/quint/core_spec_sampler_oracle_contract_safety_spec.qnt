// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `models/oracles/core-spec-sampler-oracles.ss`
// (Target: `core-spec-sampler-oracle-contract-safety`).

module core_spec_sampler_oracle_contract_safety_spec {
  var vocabSize: int
  var allowedPopcount: int
  var draftLen: int
  var acceptedLen: int
  var splitCount: int
  var chosenToken: int
  var unsafeObserved: bool

  action init = all {
    vocabSize' = 16,
    allowedPopcount' = 8,
    draftLen' = 3,
    acceptedLen' = 1,
    splitCount' = 2,
    chosenToken' = 0,
    unsafeObserved' = false,
  }

  action stepSpecAndSample(vSize: int, pop: int, dLen: int, acc: int, splits: int, tok: int): bool = all {
    vSize >= 4,
    vSize <= 32,
    pop >= 1,
    pop <= vSize,
    dLen >= 0,
    dLen <= 4,
    acc >= 1,
    acc <= dLen + 1,
    splits >= 1,
    splits <= 4,
    tok >= 0,
    tok < vSize,
    vocabSize' = vSize,
    allowedPopcount' = pop,
    draftLen' = dLen,
    acceptedLen' = acc,
    splitCount' = splits,
    chosenToken' = tok,
    unsafeObserved' = if (tok >= vSize or splits <= 0) true else unsafeObserved,
  }

  action step = any {
    nondet v = oneOf(Set(8, 16, 24))
    nondet p = oneOf(Set(2, 6, 8))
    nondet d = oneOf(Set(1, 2, 3))
    nondet a = oneOf(Set(1, 2))
    nondet s = oneOf(Set(1, 2, 4))
    nondet t = oneOf(Set(0, 1, 3))
    stepSpecAndSample(v, p, d, a, s, t),
  }

  val invAll =
    vocabSize >= 4 and
    allowedPopcount >= 1 and allowedPopcount <= vocabSize and
    draftLen >= 0 and
    acceptedLen >= 1 and acceptedLen <= draftLen + 1 and
    splitCount >= 1 and
    chosenToken >= 0 and chosenToken < vocabSize and
    not(unsafeObserved)
}
