// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for Graph-IR Blueprint Port-Residency & Linear-DPS
// Contract (`compiler/graph-ir/blueprint-port-contract.ss`).

module blueprint_port_contract_safety_spec {
  pure val MAX_NODES : int = 6

  var nodeCount : int
  var unfusedNodes : int
  var fusedNodes : int
  var savedDispatches : int
  var cowStateNodes : int
  var dpsOutputNodes : int
  var explicitMigrations : int
  var silentCrossTier : int
  var invalidRejects : int
  var lastAction : str

  action init = all {
    nodeCount' = 1,
    unfusedNodes' = 1,
    fusedNodes' = 1,
    savedDispatches' = 0,
    cowStateNodes' = 0,
    dpsOutputNodes' = 1,
    explicitMigrations' = 0,
    silentCrossTier' = 0,
    invalidRejects' = 0,
    lastAction' = "init",
  }

  action addDpsFusedNode: bool = all {
    nodeCount < MAX_NODES,
    nodeCount' = nodeCount + 1,
    unfusedNodes' = unfusedNodes + 2,
    fusedNodes' = fusedNodes + 1,
    savedDispatches' = savedDispatches + 1,
    cowStateNodes' = cowStateNodes,
    dpsOutputNodes' = dpsOutputNodes + 1,
    explicitMigrations' = explicitMigrations,
    silentCrossTier' = if (unfusedNodes + 2 < fusedNodes + 1) silentCrossTier + 1 else silentCrossTier,
    invalidRejects' = invalidRejects,
    lastAction' = "add_dps_fused_node",
  }

  action addCowMigratedNode: bool = all {
    nodeCount < MAX_NODES,
    nodeCount' = nodeCount + 1,
    unfusedNodes' = unfusedNodes + 1,
    fusedNodes' = fusedNodes + 1,
    savedDispatches' = savedDispatches,
    cowStateNodes' = cowStateNodes + 1,
    dpsOutputNodes' = dpsOutputNodes,
    explicitMigrations' = explicitMigrations + 1,
    silentCrossTier' = silentCrossTier,
    invalidRejects' = invalidRejects,
    lastAction' = "add_cow_migrated_node",
  }

  action rejectSilentOrNegativeDispatch: bool = all {
    nodeCount' = nodeCount,
    unfusedNodes' = unfusedNodes,
    fusedNodes' = fusedNodes,
    savedDispatches' = savedDispatches,
    cowStateNodes' = cowStateNodes,
    dpsOutputNodes' = dpsOutputNodes,
    explicitMigrations' = explicitMigrations,
    silentCrossTier' = silentCrossTier,
    invalidRejects' = invalidRejects + 1,
    lastAction' = "reject_silent_or_negative_dispatch",
  }

  action step = any {
    addDpsFusedNode,
    addCowMigratedNode,
    rejectSilentOrNegativeDispatch,
  }

  val invDispatchAccounting : bool =
    unfusedNodes >= fusedNodes and
    savedDispatches == unfusedNodes - fusedNodes and
    savedDispatches >= 0

  val invPortOwnershipPartition : bool =
    cowStateNodes + dpsOutputNodes == nodeCount

  val invZeroSilentCrossTier : bool =
    silentCrossTier == 0

  val invAll : bool =
    invDispatchAccounting and invPortOwnershipPartition and invZeroSilentCrossTier
}
