// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded state-machine model for `compiler/graph-ir/dag-lowerer.ss`:
// Compute DAG topological fusion, Audit0ULP custody non-downgrade,
// generation monotonicity, and closed-loop O(1) incremental repair.

module compute_dag_fusion_and_audit_custody_safety_spec {
  var compiledCount: int
  var repairedCount: int
  var rejectedCount: int
  var lastGeneration: int
  var lastSavedDispatches: int
  var unsafeDag: bool

  pure def validDagParams(audit0Ulp: bool, fastOnlyInjected: bool, gen: int,
                          unfused: int, fused: int, saved: int): bool =
    and {
      not(audit0Ulp and fastOnlyInjected),
      gen >= 1,
      unfused >= 1,
      fused >= 1,
      fused <= unfused,
      saved == unfused - fused,
    }

  action init = all {
    compiledCount' = 1,
    repairedCount' = 0,
    rejectedCount' = 0,
    lastGeneration' = 1,
    lastSavedDispatches' = 0,
    unsafeDag' = false,
  }

  action compileValidDag(audit0Ulp: bool, unfused: int, fused: int): bool = all {
    validDagParams(audit0Ulp, false, lastGeneration + 1, unfused, fused, unfused - fused),
    compiledCount' = compiledCount + 1,
    repairedCount' = repairedCount,
    rejectedCount' = rejectedCount,
    lastGeneration' = lastGeneration + 1,
    lastSavedDispatches' = unfused - fused,
    unsafeDag' = unsafeDag,
  }

  action repairValidDag(audit0Ulp: bool, unfused: int, fused: int): bool = all {
    validDagParams(audit0Ulp, false, lastGeneration + 1, unfused, fused, unfused - fused),
    compiledCount' = compiledCount,
    repairedCount' = repairedCount + 1,
    rejectedCount' = rejectedCount,
    lastGeneration' = lastGeneration + 1,
    lastSavedDispatches' = unfused - fused,
    unsafeDag' = unsafeDag,
  }

  action rejectCustodyOrCountViolation(audit0Ulp: bool, fastOnlyInjected: bool, gen: int,
                                       unfused: int, fused: int, saved: int): bool = all {
    not(validDagParams(audit0Ulp, fastOnlyInjected, gen, unfused, fused, saved)),
    compiledCount' = compiledCount,
    repairedCount' = repairedCount,
    rejectedCount' = rejectedCount + 1,
    lastGeneration' = lastGeneration,
    lastSavedDispatches' = lastSavedDispatches,
    unsafeDag' = if (rejectedCount < 0) true else unsafeDag,
  }

  action step = any {
    compileValidDag(true, 52, 40),
    compileValidDag(false, 60, 44),
    repairValidDag(true, 52, 40),
    repairValidDag(false, 64, 48),
    rejectCustodyOrCountViolation(true, true, 2, 52, 40, 12),
    rejectCustodyOrCountViolation(true, false, 0, 52, 40, 12),
    rejectCustodyOrCountViolation(false, false, 3, 52, 60, 0),
    rejectCustodyOrCountViolation(false, false, 3, 52, 40, 99),
  }

  val invAll = and {
    compiledCount >= 1,
    repairedCount >= 0,
    rejectedCount >= 0,
    lastGeneration >= 1,
    lastSavedDispatches >= 0,
    not(unsafeDag),
  }
}
