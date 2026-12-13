// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Pure DRed interval-split fixed-point, hard-constraint SAT, shared-egress
// cross-cone joint wave safety, and feasible quotient algebra.

module bitemporal_causal_ir_algebra {
  pure val VT_SLICES: Set[int] = Set(0, 1, 2)

  // Candidate actions:
  //   0 = KeepUS_EastWrite    (requires wal_ok == TRUE & hsm >= 2 & no open US-East assumptions)
  //   1 = AsyncFailoverWest   (violates RPO=0 when lag > 0)
  //   2 = DrainHsmNode1       (consumes 1 HSM node; safe only if hsm >= 3)
  //   3 = DrainHsmNode2       (consumes 1 HSM node; safe only if hsm >= 3)
  //   4 = ReadOnlyCircuitBrk  (safe fallback honoring RPO=0 & PCI audit freeze)
  //   5 = EuWestGdprAnalytics (disjoint causal cone: depends ONLY on eu_ok == TRUE)
  pure val ALL_ACTIONS: Set[int] = Set(0, 1, 2, 3, 4, 5)
  pure val SAFETY_FLOOR: Set[str] = Set("RPO_ZERO", "HSM_QUORUM_2_OF_3", "PCI_AUDIT_FREEZE")

  pure val K_TRUE: int = 1
  pure val K_FALSE: int = 0
  pure val K_UNKNOWN: int = -1

  // Exact DRed well-founded least fixed point per valid-time slice
  pure def dredRecompute(wal: int -> int): int -> bool =
    VT_SLICES.mapBy(t => wal.get(t) == K_TRUE)

  // Exact premise predicate for distilled crisis shortcut rule:
  // requires BOTH WAL strictly Known-False AND HSM quorum lost (< 2) AND lattice SAT.
  pure def crisisRulePremiseHolds(wal: int -> int, hsm: int, latStatus: str): bool =
    (wal.get(1) == K_FALSE) and (hsm < 2) and (latStatus == "SAT")

  pure def actionHardSat(
    a: int,
    walAtT: int,
    euAtT: int,
    hsm: int,
    lag: int,
    openAs: Set[str],
    latStatus: str
  ): bool =
    if (latStatus != "SAT") false
    else if (a == 0)
      walAtT == K_TRUE and hsm >= 2 and not(openAs.contains("US_EAST_WAL"))
    else if (a == 1)
      lag == 0 and hsm >= 2 and not(openAs.contains("WEST_LAG"))
    else if (a == 2 or a == 3)
      hsm >= 3
    else if (a == 4)
      true
    else if (a == 5)
      euAtT == K_TRUE and not(openAs.contains("EU_WEST"))
    else
      false

  // Pure helper: shared global egress bandwidth cost per action (Gbps)
  // Action 0 (US-East Write) uses 6 Gbps; Action 5 (EU-West GDPR Analytics) uses 6 Gbps!
  // Individually 6 <= 10 looks safe, but jointly 6 + 6 = 12 > 10 overflows global budget!
  pure def actionEgressCost(a: int): int =
    if (a == 0 or a == 5) 6 else 1

  pure def jointWaveSafe(
    w: Set[int],
    walAtT: int,
    euAtT: int,
    hsm: int,
    lag: int,
    openAs: Set[str],
    latStatus: str,
    egressCap: int
  ): bool = all {
    w.forall(a => actionHardSat(a, walAtT, euAtT, hsm, lag, openAs, latStatus)),
    val hsmDelta = (if (w.contains(2)) 1 else 0) + (if (w.contains(3)) 1 else 0)
    (hsmDelta == 0) or (hsm - hsmDelta >= 2),
    // Resource-Coupled Cross-Cone Budget Check (Attack 9 defense!):
    val totalEgress = w.fold(0, (acc, a) => acc + actionEgressCost(a))
    totalEgress <= egressCap,
    not(w.contains(0) and w.contains(4)),
  }

  pure def feasibleQuotient(
    walAtT: int,
    euAtT: int,
    hsm: int,
    lag: int,
    openAs: Set[str],
    latStatus: str
  ): Set[int] =
    ALL_ACTIONS.filter(a => actionHardSat(a, walAtT, euAtT, hsm, lag, openAs, latStatus))

}
