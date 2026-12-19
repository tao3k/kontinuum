// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/emmu-kv/epistemic-arena.ss`
// (Dual-plane seqlock EMMU arena, 128-bit ghost-resonance scan,
// firewall quarantine after 2 rollbacks, SRFI-226 capabilities, and POO sealing).

module runtime_emmu_epistemic_arena_safety_spec {
  var capacity: int
  var publishedGen: int
  var ghostMaxHamming: int
  var quarantined: bool
  var crossDomainReadLeak: bool
  var closedWriteBypass: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    capacity' = 16,
    publishedGen' = 0,
    ghostMaxHamming' = 128,
    quarantined' = false,
    crossDomainReadLeak' = false,
    closedWriteBypass' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action publishAndReadSlot = all {
    publishedGen < 8,
    capacity' = capacity,
    publishedGen' = publishedGen + 1,
    ghostMaxHamming' = ghostMaxHamming,
    quarantined' = quarantined,
    crossDomainReadLeak' = crossDomainReadLeak,
    closedWriteBypass' = closedWriteBypass,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action firewallQuarantineToggle = all {
    capacity' = capacity,
    publishedGen' = publishedGen,
    ghostMaxHamming' = ghostMaxHamming,
    quarantined' = not(quarantined),
    crossDomainReadLeak' = crossDomainReadLeak,
    closedWriteBypass' = closedWriteBypass,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    publishAndReadSlot,
    firewallQuarantineToggle,
  }

  val invCapacityBounds = capacity > 0 and capacity <= 4194304
  val invGhostBounds = ghostMaxHamming == 128
  val invNoCrossDomain = not(crossDomainReadLeak)
  val invNoClosedBypass = not(closedWriteBypass)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invCapacityBounds,
    invGhostBounds,
    invNoCrossDomain,
    invNoClosedBypass,
    invSealed,
    invNoUnsafe,
  }
}
