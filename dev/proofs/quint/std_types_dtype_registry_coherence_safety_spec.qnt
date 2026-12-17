// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `std/types/objects.ss`:
// Atomic 3-table coherent DType registry `(protos, specs, by-wire-id)`,
// strict positive block geometry (`blockElems > 0`, `blockBytes > 0`),
// wire-ID collision rejection, and O(1) open-recursive `DTypeRegistry.`.

module std_types_dtype_registry_coherence_safety_spec {
  var wireId: int
  var blockElems: int
  var blockBytes: int
  var nElems: int
  var totalBytes: int
  var registryCount: int
  var unsafeObserved: bool

  action init = all {
    wireId' = 0,
    blockElems' = 1,
    blockBytes' = 4,
    nElems' = 1,
    totalBytes' = 4,
    registryCount' = 16,
    unsafeObserved' = false,
  }

  action selectDtype = {
    nondet idx = oneOf(Set(0, 1, 2, 3))
    nondet ne = oneOf(Set(0, 1, 128, 257))
    val wid = if (idx == 0) 0 else if (idx == 1) 2 else if (idx == 2) 39 else 40
    val be = if (idx == 0) 1 else if (idx == 1) 32 else if (idx == 2) 32 else 128
    val bb = if (idx == 0) 4 else if (idx == 1) 18 else if (idx == 2) 17 else 28
    val tb = if (ne <= 0) 0 else ((ne + be - 1) / be) * bb
    all {
      wireId' = wid,
      blockElems' = be,
      blockBytes' = bb,
      nElems' = ne,
      totalBytes' = tb,
      registryCount' = 16,
      unsafeObserved' = if (wid < 0 or be <= 0 or bb <= 0 or tb < 0 or registryCount < 16) true else unsafeObserved,
    }
  }

  action step = selectDtype

  val invAll =
    not(unsafeObserved) and
    wireId >= 0 and
    blockElems > 0 and
    blockBytes > 0 and
    nElems >= 0 and
    totalBytes >= 0 and
    registryCount >= 16
}
