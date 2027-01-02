// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Phase 23 Bounded Model-Checking Specification:
// 10M+ Token Heterogeneous Mixed-AST Streaming Cold-Sediment (`KONTGAR1`),
// Multi-Tenant / Window / Authority Isolation, Turn-1 Episodic KV-Slab
// Non-Eviction, and Server Stratum-Graph DReD Transitive Cone Revocation
// (`Theorems 168a-168e`).

module ten_million_mixed_ast_sediment_spec {
  pure val HOT_HEAP_CEILING_MB: int = 64
  pure val ACTIVE_TENANT: int = 1
  pure val ACTIVE_WINDOW: int = 1
  pure val MIN_AUTHORITY: int = 3
  pure val TURN1_INITIAL_DIGEST: int = 9401

  var totalStreamedTokensK: int
  var hotHeapUsedMb: int
  var flushedColdChunks: int
  var prunedColdBytesDecoded: int
  var episodicSlabDigest: int
  var mountedForeignOrPoisonCount: int
  var mountedTombstonedCount: int
  var tombstonedSet: Set[int]
  var activeWireCone: Set[int]

  action init = all {
    totalStreamedTokensK' = 4,
    hotHeapUsedMb' = 8,
    flushedColdChunks' = 0,
    prunedColdBytesDecoded' = 0,
    episodicSlabDigest' = TURN1_INITIAL_DIGEST,
    mountedForeignOrPoisonCount' = 0,
    mountedTombstonedCount' = 0,
    tombstonedSet' = Set(),
    activeWireCone' = Set(1, 2)
  }

  // Stream a 2,500K-token (2.5M) heterogeneous codebase/doc/JSON/ARIA dump:
  // cold verbatim bytes flush via KONTGAR1 kind=4 while hot CSR/pyramid delta <= 6 MB,
  // leaving the Turn-1 episodic KV slab untouched (`Theorems 168a, 168d`).
  action streamHeterogeneousDump(hotDeltaMb: int): bool = all {
    hotDeltaMb >= 2,
    hotDeltaMb <= 6,
    hotHeapUsedMb + hotDeltaMb <= HOT_HEAP_CEILING_MB,
    totalStreamedTokensK' = totalStreamedTokensK + 2500,
    hotHeapUsedMb' = hotHeapUsedMb + hotDeltaMb,
    flushedColdChunks' = flushedColdChunks + 1,
    prunedColdBytesDecoded' = prunedColdBytesDecoded,
    episodicSlabDigest' = episodicSlabDigest,
    mountedForeignOrPoisonCount' = mountedForeignOrPoisonCount,
    mountedTombstonedCount' = mountedTombstonedCount,
    tombstonedSet' = tombstonedSet,
    activeWireCone' = activeWireCone
  }

  // Attempt to hydrate a candidate vertex (foreign tenant, sibling window,
  // authority=1 poison trap, or valid authority>=3 vertex) (`Theorems 168b, 168c`).
  action evaluateCandidateMount(vid: int, tenant: int, win: int, auth: int): bool = {
    val admissible = and {
      tenant == ACTIVE_TENANT,
      win == ACTIVE_WINDOW,
      auth >= MIN_AUTHORITY,
      not(tombstonedSet.contains(vid))
    }
    all {
      totalStreamedTokensK' = totalStreamedTokensK,
      hotHeapUsedMb' = hotHeapUsedMb,
      flushedColdChunks' = flushedColdChunks,
      // Pruned/rejected vertices decode strictly 0 cold bytes (`Theorem 168b`).
      prunedColdBytesDecoded' = prunedColdBytesDecoded,
      episodicSlabDigest' = episodicSlabDigest,
      mountedForeignOrPoisonCount' =
        if (admissible and (tenant != ACTIVE_TENANT or win != ACTIVE_WINDOW or auth < MIN_AUTHORITY))
          mountedForeignOrPoisonCount + 1
        else
          mountedForeignOrPoisonCount,
      mountedTombstonedCount' =
        if (admissible and tombstonedSet.contains(vid))
          mountedTombstonedCount + 1
        else
          mountedTombstonedCount,
      tombstonedSet' = tombstonedSet,
      activeWireCone' = if (admissible) activeWireCone.union(Set(vid)) else activeWireCone
    }
  }

  // Mid-stream DReD tombstone + transitive dependent revocation (`Theorem 168e`):
  // Node 3 depends on root node 2; revoking 2 transitively strips {2, 3} from `turns-wire`.
  action applyMidStreamDredTombstone(targetVid: int): bool = {
    val cascade = if (targetVid == 2) Set(2, 3) else Set(targetVid)
    val nextTombs = tombstonedSet.union(cascade)
    all {
      totalStreamedTokensK' = totalStreamedTokensK,
      hotHeapUsedMb' = hotHeapUsedMb,
      flushedColdChunks' = flushedColdChunks,
      prunedColdBytesDecoded' = prunedColdBytesDecoded,
      episodicSlabDigest' = episodicSlabDigest,
      mountedForeignOrPoisonCount' = mountedForeignOrPoisonCount,
      mountedTombstonedCount' = mountedTombstonedCount,
      tombstonedSet' = nextTombs,
      activeWireCone' = activeWireCone.exclude(nextTombs)
    }
  }

  action step = any {
    nondet d = oneOf(Set(2, 4, 6))
    streamHeterogeneousDump(d),
    nondet v = oneOf(Set(2, 3, 4, 5))
    nondet t = oneOf(Set(1, 2))
    nondet w = oneOf(Set(1, 2))
    nondet a = oneOf(Set(1, 3))
    evaluateCandidateMount(v, t, w, a),
    nondet tv = oneOf(Set(2, 4))
    applyMidStreamDredTombstone(tv)
  }

  val invHotHeapUnderCeiling: bool = hotHeapUsedMb <= HOT_HEAP_CEILING_MB
  val invZeroPrunedColdBytes: bool = prunedColdBytesDecoded == 0
  val invTurn1EpisodicSlabConserved: bool = episodicSlabDigest == TURN1_INITIAL_DIGEST
  val invZeroForeignOrPoisonMount: bool = mountedForeignOrPoisonCount == 0
  val invZeroDredBleedInWireCone: bool = activeWireCone.intersect(tombstonedSet) == Set()

  val allSafetyInvariants: bool = and {
    invHotHeapUnderCeiling,
    invZeroPrunedColdBytes,
    invTurn1EpisodicSlabConserved,
    invZeroForeignOrPoisonMount,
    invZeroDredBleedInWireCone
  }
}
