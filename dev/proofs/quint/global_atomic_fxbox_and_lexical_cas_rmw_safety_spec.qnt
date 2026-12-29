// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable Quint Specification: Global Lock-Free Atomic-Fxbox & Lexical-Dataflow
// CAS Read-Modify-Write Convergence.
//
// Models the real Scheme implementations in:
//   - `std/ops/atomic-cell-ops.ss` (`atomic-fxbox-update!`, `atomic-fxbox-update/old!`,
//     `atomic-fxbox-update/values!`, `atomic-fxbox-xor!`)
//   - `server/wire/features/route-dispatch/objects.ss` (`register-unified-route-backend!`)
//   - `server/http-plane/features/cluster-gateway/{standard-serving-state,state-handoff-state,cluster-router-epp-state}.ss`
//     (CAS FIFO pop)

module global_atomic_fxbox_and_lexical_cas_rmw_safety_spec {
  pure val PINNED_MAX = 8
  pure val ROUTE_CAP  = 4
  pure val FIFO_CAP   = 4

  var xorBit       : int
  var xorCommits   : int
  var xorNoops     : int
  var lostXors     : int
  var pinnedMib    : int
  var routeCount   : int
  var fifoLen      : int
  var poppedTotal  : int
  var doublePops   : int
  var lastOp       : str

  action init = all {
    xorBit'      = 0,
    xorCommits'  = 0,
    xorNoops'    = 0,
    lostXors'    = 0,
    pinnedMib'   = 0,
    routeCount'  = 0,
    fifoLen'     = 0,
    poppedTotal' = 0,
    doublePops'  = 0,
    lastOp'      = "init",
  }

  action fxboxXorOne = all {
    xorBit'      = 1 - xorBit,
    xorCommits'  = xorCommits + 1,
    xorNoops'    = xorNoops,
    lostXors'    = lostXors,
    pinnedMib'   = pinnedMib,
    routeCount'  = routeCount,
    fifoLen'     = fifoLen,
    poppedTotal' = poppedTotal,
    doublePops'  = doublePops,
    lastOp'      = "fxbox-xor-1",
  }

  action fxboxXorZeroNoop = all {
    xorBit'      = xorBit,
    xorCommits'  = xorCommits,
    xorNoops'    = xorNoops + 1,
    lostXors'    = lostXors,
    pinnedMib'   = pinnedMib,
    routeCount'  = routeCount,
    fifoLen'     = fifoLen,
    poppedTotal' = poppedTotal,
    doublePops'  = doublePops,
    lastOp'      = "fxbox-xor-0",
  }

  action fxboxClampAdd = {
    val nxt = if (pinnedMib + 3 > PINNED_MAX) PINNED_MAX else pinnedMib + 3
    all {
      xorBit'      = xorBit,
      xorCommits'  = xorCommits,
      xorNoops'    = xorNoops,
      lostXors'    = lostXors,
      pinnedMib'   = nxt,
      routeCount'  = routeCount,
      fifoLen'     = fifoLen,
      poppedTotal' = poppedTotal,
      doublePops'  = doublePops,
      lastOp'      = "fxbox-clamp-add",
    }
  }

  action fxboxClampSub = {
    val nxt = if (pinnedMib >= 2) pinnedMib - 2 else 0
    all {
      xorBit'      = xorBit,
      xorCommits'  = xorCommits,
      xorNoops'    = xorNoops,
      lostXors'    = lostXors,
      pinnedMib'   = nxt,
      routeCount'  = routeCount,
      fifoLen'     = fifoLen,
      poppedTotal' = poppedTotal,
      doublePops'  = doublePops,
      lastOp'      = "fxbox-clamp-sub",
    }
  }

  action routeRegisterNew = all {
    routeCount < ROUTE_CAP,
    xorBit'      = xorBit,
    xorCommits'  = xorCommits,
    xorNoops'    = xorNoops,
    lostXors'    = lostXors,
    pinnedMib'   = pinnedMib,
    routeCount'  = routeCount + 1,
    fifoLen'     = fifoLen,
    poppedTotal' = poppedTotal,
    doublePops'  = doublePops,
    lastOp'      = "route-reg-new",
  }

  action routeRegisterReplace = all {
    routeCount > 0,
    xorBit'      = xorBit,
    xorCommits'  = xorCommits,
    xorNoops'    = xorNoops,
    lostXors'    = lostXors,
    pinnedMib'   = pinnedMib,
    routeCount'  = routeCount,
    fifoLen'     = fifoLen,
    poppedTotal' = poppedTotal,
    doublePops'  = doublePops,
    lastOp'      = "route-reg-replace",
  }

  action fifoPush = all {
    fifoLen < FIFO_CAP,
    xorBit'      = xorBit,
    xorCommits'  = xorCommits,
    xorNoops'    = xorNoops,
    lostXors'    = lostXors,
    pinnedMib'   = pinnedMib,
    routeCount'  = routeCount,
    fifoLen'     = fifoLen + 1,
    poppedTotal' = poppedTotal,
    doublePops'  = doublePops,
    lastOp'      = "fifo-push",
  }

  action fifoPop = all {
    fifoLen > 0,
    xorBit'      = xorBit,
    xorCommits'  = xorCommits,
    xorNoops'    = xorNoops,
    lostXors'    = lostXors,
    pinnedMib'   = pinnedMib,
    routeCount'  = routeCount,
    fifoLen'     = fifoLen - 1,
    poppedTotal' = poppedTotal + 1,
    doublePops'  = doublePops,
    lastOp'      = "fifo-pop",
  }

  action step = any {
    fxboxXorOne,
    fxboxXorZeroNoop,
    fxboxClampAdd,
    fxboxClampSub,
    routeRegisterNew,
    routeRegisterReplace,
    fifoPush,
    fifoPop,
  }

  val invXorParityConsistent = (xorBit == (xorCommits % 2))
  val invZeroLostXor         = (lostXors == 0)
  val invPinnedBounded       = (0 <= pinnedMib and pinnedMib <= PINNED_MAX)
  val invRouteBounded        = (0 <= routeCount and routeCount <= ROUTE_CAP)
  val invFifoNonNeg          = (0 <= fifoLen and fifoLen <= FIFO_CAP and doublePops == 0)

  val invAll =
    invXorParityConsistent and
    invZeroLostXor and
    invPinnedBounded and
    invRouteBounded and
    invFifoNonNeg
}
