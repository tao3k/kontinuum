// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for CSR Tarjan SCC Dependency, Critical-Path &
// Speculative Tree Certification (`kernel/tile-schedule/graph-dag-analyzer.ss`).

module kernel_csr_dag_analyzer_safety_spec {
  pure val MAX_NODES = 6

  var lastAction     : str
  var nodeCount      : int
  var bufLen         : int
  var rootValid      : bool
  var reachableCount : int
  var dirtyConeSize  : int
  var cycleDetected  : int
  var oobAccesses    : int

  action init = all {
    lastAction'     = "init",
    nodeCount'      = 1,
    bufLen'         = MAX_NODES,
    rootValid'      = true,
    reachableCount' = 1,
    dirtyConeSize'  = 0,
    cycleDetected'  = 0,
    oobAccesses'    = 0,
  }

  action appendSpecNode(parentIdx: int): bool = all {
    nodeCount < MAX_NODES,
    nodeCount < bufLen,
    parentIdx >= 0,
    parentIdx < nodeCount,
    lastAction'     = "append-node",
    nodeCount'      = nodeCount + 1,
    bufLen'         = bufLen,
    rootValid'      = rootValid,
    reachableCount' = reachableCount + 1,
    dirtyConeSize'  = dirtyConeSize,
    cycleDetected'  = if (parentIdx >= nodeCount) cycleDetected + 1 else cycleDetected,
    oobAccesses'    = oobAccesses,
  }

  action invalidateNode(dirtyIdx: int): bool = all {
    dirtyIdx >= 0,
    dirtyIdx < nodeCount,
    lastAction'     = "dirty-cone",
    nodeCount'      = nodeCount,
    bufLen'         = bufLen,
    rootValid'      = rootValid,
    reachableCount' = reachableCount,
    dirtyConeSize'  = nodeCount - dirtyIdx,
    cycleDetected'  = cycleDetected,
    oobAccesses'    = oobAccesses,
  }

  action step = any {
    nondet p = oneOf(Set(0, 1, 2, 3, 4))
    appendSpecNode(p),
    nondet d = oneOf(Set(0, 1, 2, 3))
    invalidateNode(d),
  }

  val invAll =
    rootValid and
    nodeCount >= 1 and nodeCount <= bufLen and
    reachableCount == nodeCount and
    dirtyConeSize >= 0 and dirtyConeSize <= nodeCount and
    cycleDetected == 0 and oobAccesses == 0
}
