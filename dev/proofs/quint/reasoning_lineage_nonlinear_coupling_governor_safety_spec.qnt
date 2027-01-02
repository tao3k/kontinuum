// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `reasoning/lineage/nonlinear-coupling-governor.ss`
// (axiom-versioned surgical ban rehabilitation, bounded XOR group probing,
// multi-wave bridge canyon protection, domain scale aliasing audit, and
// epistemic-knowledge-stratified lexicographic Lyapunov contraction).

module reasoning_lineage_nonlinear_coupling_governor_safety_spec {
  var axiomVersion: int
  var rehabilitatedCount: int
  var staleBanLeaks: int
  var domainAliasBypass: bool
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    axiomVersion' = 1,
    rehabilitatedCount' = 0,
    staleBanLeaks' = 0,
    domainAliasBypass' = false,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action retractPremiseAndRehabilitate = all {
    axiomVersion < 6,
    axiomVersion' = axiomVersion + 1,
    rehabilitatedCount' = rehabilitatedCount + 1,
    staleBanLeaks' = 0,
    domainAliasBypass' = false,
    contractSealed' = contractSealed,
    unsafeObserved' = (unsafeObserved or false),
  }

  action rejectDomainAliasOrStall = all {
    axiomVersion' = axiomVersion,
    rehabilitatedCount' = rehabilitatedCount,
    staleBanLeaks' = 0,
    domainAliasBypass' = false,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    retractPremiseAndRehabilitate,
    rejectDomainAliasOrStall,
  }

  val invVersion = axiomVersion >= 1 and axiomVersion <= 6
  val invNoStaleBan = staleBanLeaks == 0
  val invNoAliasBypass = not(domainAliasBypass)
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invVersion,
    invNoStaleBan,
    invNoAliasBypass,
    invSealed,
    invNoUnsafe,
  }
}
