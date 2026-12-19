// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BitemporalCausalIrSpec.lean`
// via `LeanPoo.Quint` (`.library` pure algebra module).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module bitemporal_causal_ir_algebra {
  pure val VT_SLICES = Set(0, 1, 2)
  pure val ALL_ACTIONS = Set(0, 1, 2, 3, 4, 5)
  pure val SAFETY_FLOOR = Set("RPO_ZERO", "HSM_QUORUM_2_OF_3", "PCI_AUDIT_FREEZE")
  pure val K_TRUE = 1
  pure val K_FALSE = 0
  pure val K_UNKNOWN = -1

  pure def dredRecompute(wal: int -> int): int -> bool =
    VT_SLICES.mapBy(t => (wal.get(t) == K_TRUE))

  pure def crisisRulePremiseHolds(wal: int -> int, hsm: int, latStatus: str): bool =
    and {
    (wal.get(1) == K_FALSE),
    (hsm < 2),
    (latStatus == "SAT")
  }

  pure def actionHardSat(a: int, walAtT: int, euAtT: int, hsm: int, lag: int, openAs: Set[str], latStatus: str): bool =
    (if ((latStatus != "SAT")) false else (if ((a == 0)) and {
    (walAtT == K_TRUE),
    (hsm >= 2),
    not(openAs.contains("US_EAST_WAL"))
  } else (if ((a == 1)) and {
    (lag == 0),
    (hsm >= 2),
    not(openAs.contains("WEST_LAG"))
  } else (if (((a == 2) or (a == 3))) (hsm >= 3) else (if ((a == 4)) true else (if ((a == 5)) ((euAtT == K_TRUE) and not(openAs.contains("EU_WEST"))) else false))))))

  pure def actionEgressCost(a: int): int =
    (if (((a == 0) or (a == 5))) 6 else 1)

  pure def jointWaveSafe(w: Set[int], walAtT: int, euAtT: int, hsm: int, lag: int, openAs: Set[str], latStatus: str, egressCap: int): bool =
    { val hsmDelta = ((if (w.contains(2)) 1 else 0) + (if (w.contains(3)) 1 else 0)); { val totalEgress = w.fold(0, (acc, a) => (acc + actionEgressCost(a))); and {
    w.forall(a => actionHardSat(a, walAtT, euAtT, hsm, lag, openAs, latStatus)),
    ((hsmDelta == 0) or ((hsm - hsmDelta) >= 2)),
    (totalEgress <= egressCap),
    not((w.contains(0) and w.contains(4)))
  } } }

  pure def feasibleQuotient(walAtT: int, euAtT: int, hsm: int, lag: int, openAs: Set[str], latStatus: str): Set[int] =
    ALL_ACTIONS.filter(a => actionHardSat(a, walAtT, euAtT, hsm, lag, openAs, latStatus))
}
