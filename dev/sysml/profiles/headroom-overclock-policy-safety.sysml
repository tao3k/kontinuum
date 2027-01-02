// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package HeadroomOverclockPolicySafety {
  private import ScalarValues::*;

  requirement def BudgetConservationAndPercentBoundReq {
    doc /* HeadroomOverclockEngine enforces 1 <= usable_ram_pct <= 100 and sum of 5 lane allocations <= headroom_mib. */
  }

  requirement def ValidModelGeometryFloorReq {
    doc /* estimate-model-emergent-floor-mib rejects non-positive geometry or negative rolling_window_layers fail-closed. */
  }

  requirement def ValidatedActuatorPlanReq {
    doc /* derive-overclock-actuator-plan validates descriptor conservation and rejects non-positive expert or KV slab bytes. */
  }

  part def HeadroomOverclockModule {
    attribute sourcePath : String = "profiles/inference/headroom-overclock.ss";
    attribute specWMin : Integer = 4;
    attribute specWMax : Integer = 63;
    attribute lookaheadMax : Integer = 64;
  }
}
