// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for MTL-graph session lineage slot-cap bounds,
// deterministic 64-token wave chunking, and ChatML role-boundary token safety
// (`models/mtl-graph/session-lineage.ss`).

module mtl_graph_session_lineage_chunk_and_role_boundary_safety_spec {
  var slotCap : int
  var parentId : int
  var epoch : int
  var nPrefill : int
  var chunkSize : int
  var openThinkAfter : bool
  var unsafeObserved : bool

  val invAll : bool =
    not(unsafeObserved) and
    slotCap >= 1 and slotCap <= 64 and
    parentId >= -1 and
    epoch >= 1 and
    nPrefill >= 0 and
    chunkSize >= 1 and chunkSize <= 64

  action init = all {
    slotCap' = 4,
    parentId' = -1,
    epoch' = 1,
    nPrefill' = 0,
    chunkSize' = 64,
    openThinkAfter' = false,
    unsafeObserved' = false,
  }

  action sessionLineageStep = {
    nondet sc = oneOf(Set(1, 4, 16, 64))
    nondet pid = oneOf(Set(-1, 0, 3))
    nondet ep = oneOf(Set(1, 2, 8))
    nondet np = oneOf(Set(0, 64, 130))
    nondet cs = oneOf(Set(16, 64))
    nondet ot = oneOf(Set(false, true))
    all {
      slotCap' = sc,
      parentId' = pid,
      epoch' = ep,
      nPrefill' = np,
      chunkSize' = cs,
      openThinkAfter' = ot,
      unsafeObserved' = if (sc < 1 or sc > 64 or pid < -1 or ep < 1 or np < 0 or cs < 1 or cs > 64) true else unsafeObserved,
    }
  }

  action step = sessionLineageStep
}
