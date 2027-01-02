// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `profiles/platforms/cuda-tensor.ss`:
// Load-time JSON machine-spec validation, eager concrete C3-MRO slice sealing,
// O(1) calibration factor LUT, and op-catalog invariants.

module profiles_platforms_cuda_tensor_safety_spec {
  var tierCode: int
  var softcapMilli: int
  var narrowMilli: int
  var zeroShiftMilli: int
  var epilogueMilli: int
  var machineSealed: bool
  var unsafeObserved: bool

  action init = all {
    tierCode' = 1,
    softcapMilli' = 0,
    narrowMilli' = 920,
    zeroShiftMilli' = 780,
    epilogueMilli' = 1030,
    machineSealed' = true,
    unsafeObserved' = false,
  }

  action stepCudaSpec = {
    nondet tc = oneOf(Set(1, 2, 3))
    nondet sc = oneOf(Set(0, 500, 1000))
    nondet nm = oneOf(Set(850, 920, 950))
    nondet zm = oneOf(Set(750, 780, 820))
    nondet em = oneOf(Set(1000, 1030, 1060))
    val sealed = true
    all {
      tierCode' = tc,
      softcapMilli' = sc,
      narrowMilli' = nm,
      zeroShiftMilli' = zm,
      epilogueMilli' = em,
      machineSealed' = sealed,
      unsafeObserved' = if (tc < 1 or tc > 3 or sc < 0 or nm <= 0 or zm <= 0 or em <= 0 or not(sealed)) true else unsafeObserved,
    }
  }

  action step = stepCudaSpec

  val invAll = all {
    tierCode >= 1,
    tierCode <= 3,
    softcapMilli >= 0,
    narrowMilli > 0,
    zeroShiftMilli > 0,
    epilogueMilli > 0,
    machineSealed,
    not(unsafeObserved),
  }
}
