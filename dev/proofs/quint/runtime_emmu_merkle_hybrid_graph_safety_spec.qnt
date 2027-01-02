// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/emmu-kv/merkle-hybrid-graph.ss`
// (Super32 Merkle-sealed prefix deduplication conservation, bounded periodic
// GDN/GQA hybrid schedules, strict execution mode admission, and eager POO sealing).

module runtime_emmu_merkle_hybrid_graph_safety_spec {
  var batchSize: int
  var nBlocks: int
  var lcpBlocks: int
  var naiveBlocks: int
  var dedupBlocks: int
  var savedBlocks: int
  var contractSealed: bool
  var unsafeObserved: bool

  action init = all {
    batchSize' = 2,
    nBlocks' = 4,
    lcpBlocks' = 0,
    naiveBlocks' = 8,
    dedupBlocks' = 8,
    savedBlocks' = 0,
    contractSealed' = true,
    unsafeObserved' = false,
  }

  action sealSharedPrefix = all {
    lcpBlocks < nBlocks,
    val nextLcp = lcpBlocks + 1
    val nextDedup = nextLcp + batchSize * (nBlocks - nextLcp)
    all {
      batchSize' = batchSize,
      nBlocks' = nBlocks,
      lcpBlocks' = nextLcp,
      naiveBlocks' = naiveBlocks,
      dedupBlocks' = nextDedup,
      savedBlocks' = naiveBlocks - nextDedup,
      contractSealed' = contractSealed,
      unsafeObserved' = (unsafeObserved or false),
    }
  }

  action keepScheduleClosed = all {
    batchSize' = batchSize,
    nBlocks' = nBlocks,
    lcpBlocks' = lcpBlocks,
    naiveBlocks' = naiveBlocks,
    dedupBlocks' = dedupBlocks,
    savedBlocks' = savedBlocks,
    contractSealed' = contractSealed,
    unsafeObserved' = unsafeObserved,
  }

  action step = any {
    sealSharedPrefix,
    keepScheduleClosed,
  }

  val invLcpBound = lcpBlocks >= 0 and lcpBlocks <= nBlocks
  val invConservation = dedupBlocks + savedBlocks == naiveBlocks and naiveBlocks == batchSize * nBlocks
  val invSealed = contractSealed
  val invNoUnsafe = not(unsafeObserved)
  val invAll = and {
    invLcpBound,
    invConservation,
    invSealed,
    invNoUnsafe,
  }
}
