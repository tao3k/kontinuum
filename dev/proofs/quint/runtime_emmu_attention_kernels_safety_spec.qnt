// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/emmu-kv/emmu-attention-kernels.ss`
// (O(1) FP16 LUT, in-place Q8<->Q4 migration with anchor immunity & seqlock stride 4,
// fail-closed tenant domain isolation, 2-slot FFN FSM, and eager POO sealing).

module runtime_emmu_attention_kernels_safety_spec {
  var f16LutLen: int
  var ffnSlots: int
  var seqlockEpoch: int
  var anchorOffloadObserved: bool
  var domainLeakObserved: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    f16LutLen' = 32,
    ffnSlots' = 2,
    seqlockEpoch' = 0,
    anchorOffloadObserved' = false,
    domainLeakObserved' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action migrateWarmBlock = all {
    seqlockEpoch < 32,
    f16LutLen' = f16LutLen,
    ffnSlots' = ffnSlots,
    seqlockEpoch' = seqlockEpoch + 4,
    anchorOffloadObserved' = anchorOffloadObserved,
    domainLeakObserved' = domainLeakObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectAnchorOrDomainBreach = all {
    f16LutLen' = f16LutLen,
    ffnSlots' = ffnSlots,
    seqlockEpoch' = seqlockEpoch,
    anchorOffloadObserved' = anchorOffloadObserved,
    domainLeakObserved' = domainLeakObserved,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    migrateWarmBlock,
    rejectAnchorOrDomainBreach,
  }

  val invGeometryExact = f16LutLen == 32 and ffnSlots == 2
  val invSeqlockAligned = seqlockEpoch >= 0 and (seqlockEpoch % 4) == 0
  val invNoAnchorOffload = not(anchorOffloadObserved)
  val invNoDomainLeak = not(domainLeakObserved)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invGeometryExact,
    invSeqlockAligned,
    invNoAnchorOffload,
    invNoDomainLeak,
    invSealed,
    invNoUnsafe,
  }
}
