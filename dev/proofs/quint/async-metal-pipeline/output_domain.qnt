// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module output_domain {
  // Immutable ModelSpec/loader evidence. Ranges can be disjoint. Control
  // outcomes have their own policy; this head selects ordinary content.
  type Domain = { rows: int, mapped: Set[(int,int)], controls: Set[int] }
  pure def hasId(d: Domain, t: int): bool = d.mapped.exists(r => r._1 <= t and t <= r._2)
  pure def valid(d: Domain): bool =
    d.rows > 0 and d.mapped != Set() and
    d.mapped.forall(r => 0 <= r._1 and r._1 <= r._2 and r._2 < d.rows) and
    d.controls.forall(t => hasId(d,t))
  pure def content(d: Domain,t: int): bool =
    0 <= t and t < d.rows and hasId(d,t) and not(d.controls.contains(t))
  pure def words(d: Domain): int = (d.rows+63)/64
  pure def wordsPerShard(d: Domain, workers: int): int = (words(d)+workers-1)/workers
}
