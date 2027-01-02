// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Negative-Mutant Verification for:
//   1. Hardware-Blind Decode Actuator Dispatch & Non-Swallowing Capability Probing
//   2. Single-Authority Device-Agnostic Jacobi Lookahead Driver
//   3. Lossless 6-Counter Holographic MoE Silicon Telemetry Contract

module device_agnostic_decode_actuator_and_jacobi_driver_negative_mutants {
  // Vendors: 0=Metal, 1=CUDA, 2=ROCm, 3=Ascend, 4=Vulkan, 5=CPU-SIMD
  val VENDORS: Set[int] = Set(0, 1, 2, 3, 4, 5)

  var vendor: int
  var requireZeroUlp: bool
  var hasCap: bool
  var faultInjected: bool
  var faultSwallowed: bool
  var prunerActivated: bool
  var engineImportsMetalWrapper: bool
  var jacobiLegacyAliasCount: int
  var slcRingKeptHw: int
  var slcRingWritesHw: int
  var slcRingKeptReported: int
  var slcRingWritesReported: int

  val InvNoSwallowedActuatorFault: bool = not(faultSwallowed)

  val InvUniversalZeroUlpPrunerGovernance: bool =
    (requireZeroUlp and hasCap and not(faultInjected)) implies prunerActivated

  val InvDecodeEngineHardwareBlind: bool =
    not(engineImportsMetalWrapper)

  val InvSingleAuthorityJacobiSurface: bool =
    jacobiLegacyAliasCount == 0

  val InvLosslessSixCounterTelemetry: bool =
    (slcRingKeptReported == slcRingKeptHw) and (slcRingWritesReported == slcRingWritesHw)

  val InvSafe: bool =
    InvNoSwallowedActuatorFault and
    InvUniversalZeroUlpPrunerGovernance and
    InvDecodeEngineHardwareBlind and
    InvSingleAuthorityJacobiSurface and
    InvLosslessSixCounterTelemetry

  action init = all {
    vendor' = 0,
    requireZeroUlp' = false,
    hasCap' = false,
    faultInjected' = false,
    faultSwallowed' = false,
    prunerActivated' = false,
    engineImportsMetalWrapper' = false,
    jacobiLegacyAliasCount' = 0,
    slcRingKeptHw' = 0,
    slcRingWritesHw' = 0,
    slcRingKeptReported' = 0,
    slcRingWritesReported' = 0,
  }

  // Honest transition: explicit POO .has? check, fail-closed fault propagation,
  // universal vendor-independent pruner init, zero Metal wrappers/aliases,
  // lossless 6-counter hardware telemetry read.
  action stepHonest = {
    nondet v = oneOf(VENDORS)
    nondet req = oneOf(Set(false, true))
    nondet cap = oneOf(Set(false, true))
    nondet flt = oneOf(Set(false, true))
    nondet slc = oneOf(Set(0, 3, 12))
    nondet swr = oneOf(Set(0, 1, 7))
    all {
      vendor' = v,
      requireZeroUlp' = req,
      hasCap' = cap,
      faultInjected' = flt,
      faultSwallowed' = false,
      prunerActivated' = (req and cap and not(flt)),
      engineImportsMetalWrapper' = false,
      jacobiLegacyAliasCount' = 0,
      slcRingKeptHw' = slc,
      slcRingWritesHw' = swr,
      slcRingKeptReported' = slc,
      slcRingWritesReported' = swr,
    }
  }

  // NEGATIVE MUTANT 1: Silent exception swallowing (`with-catch void`) on actuator fault.
  action stepMut1 = any {
    stepHonest,
    all {
      vendor' = 1,
      requireZeroUlp' = true,
      hasCap' = true,
      faultInjected' = true,
      faultSwallowed' = true,
      prunerActivated' = false,
      engineImportsMetalWrapper' = false,
      jacobiLegacyAliasCount' = 0,
      slcRingKeptHw' = slcRingKeptHw,
      slcRingWritesHw' = slcRingWritesHw,
      slcRingKeptReported' = slcRingKeptHw,
      slcRingWritesReported' = slcRingWritesHw,
    },
  }

  // NEGATIVE MUTANT 2: Gating `require-0ulp?` pruner init on Metal-only wrapper (misses CUDA/ROCm/Ascend).
  action stepMut2 = any {
    stepHonest,
    all {
      vendor' = 1,
      requireZeroUlp' = true,
      hasCap' = true,
      faultInjected' = false,
      faultSwallowed' = false,
      prunerActivated' = false,
      engineImportsMetalWrapper' = false,
      jacobiLegacyAliasCount' = 0,
      slcRingKeptHw' = slcRingKeptHw,
      slcRingWritesHw' = slcRingWritesHw,
      slcRingKeptReported' = slcRingKeptHw,
      slcRingWritesReported' = slcRingWritesHw,
    },
  }

  // NEGATIVE MUTANT 3: Reintroducing concrete Metal wrapper import inside DecodeEngine.
  action stepMut3 = any {
    stepHonest,
    all {
      vendor' = 0,
      requireZeroUlp' = false,
      hasCap' = true,
      faultInjected' = false,
      faultSwallowed' = false,
      prunerActivated' = false,
      engineImportsMetalWrapper' = true,
      jacobiLegacyAliasCount' = 0,
      slcRingKeptHw' = slcRingKeptHw,
      slcRingWritesHw' = slcRingWritesHw,
      slcRingKeptReported' = slcRingKeptHw,
      slcRingWritesReported' = slcRingWritesHw,
    },
  }

  // NEGATIVE MUTANT 4: Reintroducing `jacobi-metal-*` / `JacobiMetalDriver.` compatibility aliases.
  action stepMut4 = any {
    stepHonest,
    all {
      vendor' = 0,
      requireZeroUlp' = false,
      hasCap' = true,
      faultInjected' = false,
      faultSwallowed' = false,
      prunerActivated' = false,
      engineImportsMetalWrapper' = false,
      jacobiLegacyAliasCount' = 9,
      slcRingKeptHw' = slcRingKeptHw,
      slcRingWritesHw' = slcRingWritesHw,
      slcRingKeptReported' = slcRingKeptHw,
      slcRingWritesReported' = slcRingWritesHw,
    },
  }

  // NEGATIVE MUTANT 5: Reintroducing 4-value truncating silicon stats reader dropping SLC-ring counters.
  action stepMut5 = any {
    stepHonest,
    all {
      vendor' = 0,
      requireZeroUlp' = false,
      hasCap' = true,
      faultInjected' = false,
      faultSwallowed' = false,
      prunerActivated' = false,
      engineImportsMetalWrapper' = false,
      jacobiLegacyAliasCount' = 0,
      slcRingKeptHw' = 12,
      slcRingWritesHw' = 7,
      slcRingKeptReported' = 0,
      slcRingWritesReported' = 0,
    },
  }
}
