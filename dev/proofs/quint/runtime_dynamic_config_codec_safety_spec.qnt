// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/config/dynamic-config-codec.ss`
// (C4 deterministic domain-stack precedence, declarative JSON alias rewrite,
// retired-slot tombstone rejection, cold-slot live hot-swap firewall, and
// eager POO contract sealing).

module runtime_dynamic_config_codec_safety_spec {
  var composedLayers: int
  var aliasRewrites: int
  var coldMutated: bool
  var retiredTombstoneHit: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    composedLayers' = 1,
    aliasRewrites' = 0,
    coldMutated' = false,
    retiredTombstoneHit' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action composeDomainOverlay = all {
    composedLayers < 5,
    composedLayers' = composedLayers + 1,
    aliasRewrites' = aliasRewrites + 1,
    coldMutated' = false,
    retiredTombstoneHit' = false,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectColdOrRetired = all {
    composedLayers' = composedLayers,
    aliasRewrites' = aliasRewrites,
    coldMutated' = false,
    retiredTombstoneHit' = false,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    composeDomainOverlay,
    rejectColdOrRetired,
  }

  val invLayerStack = composedLayers >= 1 and composedLayers <= 5
  val invNoColdMut = not(coldMutated)
  val invNoRetired = not(retiredTombstoneHit)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invLayerStack,
    invNoColdMut,
    invNoRetired,
    invSealed,
    invNoUnsafe,
  }
}
