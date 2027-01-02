// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-crucible/wave-boundary.ss`
// (Target: `tile-crucible-wave-boundary-and-drift-safety`).

module tile_crucible_wave_boundary_and_drift_safety_spec {
  var edgeCount: int
  var fusedEdges: int
  var migrationEdges: int
  var silentCrossTier: int
  var lnZDriftMilli: int
  var riskMilliNats: int
  var mConeEffectiveRows: int
  var unsafeObserved: bool

  action init = all {
    edgeCount' = 1,
    fusedEdges' = 1,
    migrationEdges' = 0,
    silentCrossTier' = 0,
    lnZDriftMilli' = 8,
    riskMilliNats' = 40,
    mConeEffectiveRows' = 16,
    unsafeObserved' = false,
  }

  action admitBoundaryCut(isCrossTier: bool, newDrift: int, newRisk: int, holes: int): bool = all {
    edgeCount < 4,
    newDrift >= 0,
    newDrift <= 20,
    newRisk >= 0,
    newRisk <= 105,
    holes >= 1,
    holes <= 4,
    edgeCount' = edgeCount + 1,
    fusedEdges' = if (isCrossTier) fusedEdges else fusedEdges + 1,
    migrationEdges' = if (isCrossTier) migrationEdges + 1 else migrationEdges,
    silentCrossTier' = 0,
    lnZDriftMilli' = newDrift,
    riskMilliNats' = newRisk,
    mConeEffectiveRows' = holes * 8,
    unsafeObserved' = if (newDrift > 20 or newRisk > 105) true else unsafeObserved,
  }

  action step = any {
    nondet isCross = oneOf(Set(false, true))
    nondet d = oneOf(Set(4, 12, 20))
    nondet r = oneOf(Set(25, 70, 105))
    nondet h = oneOf(Set(1, 2, 3))
    admitBoundaryCut(isCross, d, r, h),
  }

  val invAll =
    edgeCount >= 1 and
    fusedEdges >= 0 and
    migrationEdges >= 0 and
    fusedEdges + migrationEdges == edgeCount and
    silentCrossTier == 0 and
    lnZDriftMilli >= 0 and lnZDriftMilli <= 20 and
    riskMilliNats >= 0 and riskMilliNats <= 105 and
    mConeEffectiveRows >= 8 and
    not(unsafeObserved)
}
