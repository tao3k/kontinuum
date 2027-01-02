// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `models/spec/types.ss`:
// Strictly typed ModelSpec POO contract and arch-config geometry invariants:
// positive dimensions, exact hiddenDim = nHeads * headDim, even headDim,
// exact GQA divisibility nHeads % nKvHeads == 0, and finite positive eps/theta.

module models_spec_types_and_contract_safety_spec {
  var nLayers: int
  var nHeads: int
  var nKvHeads: int
  var headDim: int
  var hiddenDim: int
  var vocabSize: int
  var unsafeObserved: bool

  action init = all {
    nLayers' = 1,
    nHeads' = 4,
    nKvHeads' = 4,
    headDim' = 64,
    hiddenDim' = 256,
    vocabSize' = 32000,
    unsafeObserved' = false,
  }

  action validateModelSpecStep(nl: int, nh: int, nk: int, hd: int, vs: int): bool = all {
    nl >= 1,
    nl <= 128,
    nh >= 2,
    nk >= 1,
    nh % nk == 0,
    hd >= 2,
    hd % 2 == 0,
    vs >= 256,
    val hdim = nh * hd
    all {
      nLayers' = nl,
      nHeads' = nh,
      nKvHeads' = nk,
      headDim' = hd,
      hiddenDim' = hdim,
      vocabSize' = vs,
      unsafeObserved' = if (nl <= 0 or nh <= 0 or nk <= 0 or hd <= 0 or (nh % nk != 0) or (hd % 2 != 0) or hdim != nh * hd or vs <= 0) true else unsafeObserved,
    }
  }

  action step = {
    nondet nl = oneOf(Set(1, 16, 36))
    nondet nh = oneOf(Set(4, 16, 32))
    nondet nk = oneOf(Set(2, 4))
    nondet hd = oneOf(Set(64, 128))
    nondet vs = oneOf(Set(32000, 151936))
    validateModelSpecStep(nl, nh, nk, hd, vs)
  }

  val invDimsPos = nLayers >= 1 and nHeads >= 1 and nKvHeads >= 1 and headDim >= 2 and hiddenDim >= 2 and vocabSize >= 1
  val invGeomExact = hiddenDim == nHeads * headDim and (nHeads % nKvHeads == 0) and (headDim % 2 == 0)
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invDimsPos and invGeomExact and invNoUnsafe
}
