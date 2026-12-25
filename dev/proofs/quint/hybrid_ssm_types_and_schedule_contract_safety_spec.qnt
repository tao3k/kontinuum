// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for Hybrid Gated DeltaNet SSM types, geometry bounds,
// and layer-schedule contract validation (`models/hybrid-ssm/types.ss`).

module hybrid_ssm_types_and_schedule_contract_safety_spec {
  var ssmHeads : int
  var headKDim : int
  var headVDim : int
  var convKernel : int
  var schedLen : int
  var layerKindCode : int
  var unsafeObserved : bool

  val invAll : bool =
    not(unsafeObserved) and
    ssmHeads >= 1 and headKDim >= 1 and headVDim >= 1 and
    convKernel >= 2 and schedLen >= 1 and
    layerKindCode >= 1 and layerKindCode <= 2

  action init = all {
    ssmHeads' = 4,
    headKDim' = 64,
    headVDim' = 64,
    convKernel' = 4,
    schedLen' = 4,
    layerKindCode' = 1,
    unsafeObserved' = false,
  }

  action validateHybridSsmTypesStep = {
    nondet nh = oneOf(Set(4, 16, 32))
    nondet kd = oneOf(Set(32, 64, 128))
    nondet vd = oneOf(Set(32, 64, 128))
    nondet ck = oneOf(Set(2, 4, 8))
    nondet sl = oneOf(Set(1, 4, 8))
    nondet lk = oneOf(Set(1, 2))
    all {
      ssmHeads' = nh,
      headKDim' = kd,
      headVDim' = vd,
      convKernel' = ck,
      schedLen' = sl,
      layerKindCode' = lk,
      unsafeObserved' = if (nh <= 0 or kd <= 0 or vd <= 0 or ck < 2 or sl <= 0 or lk < 1 or lk > 2) true else unsafeObserved,
    }
  }

  action step = validateHybridSsmTypesStep
}
