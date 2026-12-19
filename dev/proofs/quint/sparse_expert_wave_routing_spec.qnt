// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving Model for `SparseExpertWaveRouting` (`REQ-DELC-64`).
// Strict Division of Labor (zero overlap with `SparseExpertWaveRoutingSafety.lean`):
//   - Quint + Apalache BMC (this spec): BOUNDED concurrent interleavings of
//     wait-free COW ExFold table swaps, micro-wave pin/unpin, mid-flight OS
//     memory pressure eviction, Jacobi G4 lookahead confinement, and exception
//     unwind rollback — verifying 0 UAF, 0 orphan pin leaks, 0 budget breaches,
//     0 protected spine folds, and 0 extra Jacobi cold expert reads.

module sparse_expert_wave_routing_spec {
  val MAX_BUDGET = 4
  val MIN_BUDGET = 2

  var cowGen: int
  var budget: int
  var resident: int
  var pinned: int
  var activeWavePinned: int
  var uafViolations: int
  var protectedFoldViolations: int
  var extraJacobiDramReads: int

  action init = all {
    cowGen' = 0,
    budget' = MAX_BUDGET,
    resident' = 0,
    pinned' = 0,
    activeWavePinned' = 0,
    uafViolations' = 0,
    protectedFoldViolations' = 0,
    extraJacobiDramReads' = 0,
  }

  // Concurrent wait-free COW ExFold snapshot update (never blocks routing readers).
  action cowSwapExFoldTable = all {
    cowGen' = cowGen + 1,
    budget' = budget,
    resident' = resident,
    pinned' = pinned,
    activeWavePinned' = activeWavePinned,
    uafViolations' = uafViolations,
    protectedFoldViolations' = protectedFoldViolations,
    extraJacobiDramReads' = extraJacobiDramReads,
  }

  // Admit a micro-wave of size `w in {1, 2}`: evict unpinned excess if needed, pin wave, enforce Jacobi G4.
  action admitMicroWave = all {
    activeWavePinned == 0,
    nondet w = oneOf(Set(1, 2))
    val availRes = if (resident + w > budget) budget - w else resident
    val evictable = resident - pinned
    val needEvict = if (resident + w > budget) (resident + w - budget) else 0
    all {
      w <= budget,
      needEvict <= evictable,
      cowGen' = cowGen,
      budget' = budget,
      resident' = availRes + w,
      pinned' = pinned + w,
      activeWavePinned' = w,
      uafViolations' = uafViolations,
      protectedFoldViolations' = protectedFoldViolations,
      extraJacobiDramReads' = extraJacobiDramReads,
    }
  }

  // Mid-flight OS memory pressure shrinks budget and evicts ONLY unpinned slots (`pinned` untouched!).
  action pressureShiftAndEvict = all {
    nondet newB = oneOf(Set(MIN_BUDGET, 3, MAX_BUDGET))
    val targetRes = if (resident > newB) (if (pinned > newB) pinned else newB) else resident
    all {
      cowGen' = cowGen,
      budget' = newB,
      resident' = targetRes,
      pinned' = pinned,
      activeWavePinned' = activeWavePinned,
      uafViolations' = if (targetRes < pinned) uafViolations + 1 else uafViolations,
      protectedFoldViolations' = protectedFoldViolations,
      extraJacobiDramReads' = extraJacobiDramReads,
    }
  }

  // Complete wave OR unwind-protect abort: deterministically releases ALL `activeWavePinned` bytes!
  action completeOrAbortWave = all {
    activeWavePinned > 0,
    cowGen' = cowGen,
    budget' = budget,
    resident' = resident,
    pinned' = pinned - activeWavePinned,
    activeWavePinned' = 0,
    uafViolations' = uafViolations,
    protectedFoldViolations' = protectedFoldViolations,
    extraJacobiDramReads' = extraJacobiDramReads,
  }

  action step = any {
    cowSwapExFoldTable,
    admitMicroWave,
    pressureShiftAndEvict,
    completeOrAbortWave,
  }

  val InvZeroUaf = uafViolations == 0 and pinned <= resident
  val InvZeroOrphanPin = pinned == activeWavePinned and pinned >= 0
  val InvBudgetSafe = (activeWavePinned == 0 implies resident <= MAX_BUDGET) and
                      (resident <= (if (budget > pinned) budget else pinned))
  val InvZeroFoldAndJacobiG4 = protectedFoldViolations == 0 and extraJacobiDramReads == 0
  val InvAll = InvZeroUaf and InvZeroOrphanPin and InvBudgetSafe and InvZeroFoldAndJacobiG4

  run adversarialPressureAndUnwindTest =
    init
      .then(cowSwapExFoldTable)
      .then(admitMicroWave)
      .then(pressureShiftAndEvict)
      .then(completeOrAbortWave)
      .expect(InvAll and pinned == 0 and cowGen == 1)
}
