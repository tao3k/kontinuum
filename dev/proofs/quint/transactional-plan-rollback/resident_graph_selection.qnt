// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Abstract resident graph with two keys, an optional row at each key and
// a selector that can switch keys. -1 denotes a missing row. A clause may
// observe a predicate, relation membership or the literal model input.
module resident_graph_selection {
  type Snapshot = { left: int, right: int, useRight: bool }
  pure val observations = Set("member", "positive", "literal", "rightLiteral", "bothMissing")
  pure val snapshots = tuples((-1).to(2), (-1).to(2), Set(false, true))
    .map(((l, r, useRight)) => { left: l, right: r, useRight: useRight })

  pure def observe(s: Snapshot, reader: str): int = {
    val selected = if (s.useRight) s.right else s.left
    if (reader == "literal") selected
    else if (reader == "rightLiteral") s.right
    else {
      val truth = if (reader == "member") selected >= 0
        else if (reader == "positive") selected > 0
        else s.left == -1 and s.right == -1
      if (truth) 1 else 0
    }
  }

  // Key dependencies survive an unsuccessful lookup. Edges point from
  // provider to consumer. Old and new readers are both eligible on rebinding.
  pure def inverseEdges(s: Snapshot): Set[(str, str)] =
    Set((if (s.useRight) "right" else "left", "selected"),
        ("route", "selected"), ("selected", "member"), ("selected", "literal"),
        ("selected", "testPositive"), ("testPositive", "positive"),
        ("right", "rightLiteral"), ("left", "bothMissing"), ("right", "bothMissing"))
  pure def changedInputs(a: Snapshot, b: Snapshot): Set[str] =
    Set("left", "right", "route").filter(key =>
      if (key == "left") a.left != b.left
      else if (key == "right") a.right != b.right
      else a.useRight != b.useRight)

  pure def indexedReaders(inputs: Set[str], edges: Set[(str, str)]): Set[str] = {
    val visited = 1.to(3).fold(inputs, (seen, _) =>
      seen.union(edges.filter(pair => seen.contains(pair._1)).map(pair => pair._2)))
    visited.intersect(observations)
  }
  pure def candidates(a: Snapshot, b: Snapshot): Set[str] =
    indexedReaders(changedInputs(a, b), inverseEdges(a).union(inverseEdges(b)))
  pure def repairs(a: Snapshot, b: Snapshot, readers: Set[str]): Set[str] =
    readers.filter(reader => observe(a, reader) != observe(b, reader))

  run coldAgreementTest = assert(snapshots.forall(a => snapshots.forall(b => {
    val dirty = repairs(a, b, candidates(a, b))
    observations.forall(reader =>
      (if (dirty.contains(reader)) observe(b, reader) else observe(a, reader)) == observe(b, reader))
  })))
  run predicateAndLiteralTest = {
    val a = { left: 1, right: -1, useRight: false }
    val b = { ...a, left: 2 }
    assert(candidates(a, b).contains("positive") and repairs(a, b, candidates(a, b)) == Set("literal"))
  }
  run insertionAndRetractionTest = {
    val empty = { left: -1, right: -1, useRight: false }
    val one = { ...empty, left: 0 }
    val expected = Set("member", "literal", "bothMissing")
    assert(repairs(empty, one, candidates(empty, one)) == expected and
           repairs(one, empty, candidates(one, empty)) == expected)
  }
  run footprintRebindingTest = {
    val a = { left: 1, right: 1, useRight: false }
    val b = { ...a, useRight: true }
    val c = { ...b, right: 2 }
    // Equal observations allow retaining output at b. The owner must still
    // install b's read set. Keeping only a's edges misses the next literal.
    val staleReaders = indexedReaders(changedInputs(b, c), inverseEdges(a))
    assert(and {
      repairs(a, b, candidates(a, b)) == Set(),
      repairs(b, c, candidates(b, c)) == Set("literal", "rightLiteral"),
      repairs(b, c, staleReaders) == Set("rightLiteral"),
    })
  }
}
