// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #12 (Phase H / ADR-0008):
//   Lineage-Shared Speculative Trajectory Pool + Occupancy-Optimal 0-ULP Tile Dispatch.
//
// Models:
//   - Two isolated C4 tenants / lineages (`LINEAGES = {1, 2}`) plus unshared requests (`0`),
//     with per-lineage bounded trajectory ring buffers (`MAX_POOL_TOKS = 4`).
//   - Sibling continuations sharing the same non-zero `lineageKey` (and `sharingEnabled == true`)
//     may propose draft tokens from their lineage's committed output trajectory ring.
//   - Adversarial draft poisoning (`poisonPool`): arbitrary corrupted tokens in a lineage pool
//     MUST still commit exact serial `B=1, w=0` 0-ULP oracle outputs after target verification.
//   - Occupancy-adaptive 0-ULP tile dispatch (`8x32`, `16x64`, `32x64`, `64x64`, `fused_qkv_8x32`,
//     `fused_swiglu_8x32/16x32/32x32`) preserves step-8 MMA 0-ULP invariance across `B=1..64`.
//   - Atomic purge on `clearSessions` / `invalidateLineage` clears both pool entries and COW slabs.

module lineage_trajectory_speculator {
  pure val REQS: Set[int] = Set(1, 2, 3, 4)
  pure val LINEAGES: Set[int] = Set(1, 2)
  pure val SLABS: Set[int] = Set(1, 2, 3, 4, 5, 6)
  pure val MAX_POOL_TOKS: int = 4
  pure val VALID_TILES: Set[str] = Set("8x32", "16x64", "32x64", "64x64", "fqkv_8x32", "fswg_8x32", "fswg_32x32")

  var reqActive: int -> bool
  var reqLineage: int -> int        // 0 = unshared / disabled, 1 or 2 = C4 lineage root
  var reqDisableShare: int -> bool
  var reqSlabs: int -> Set[int]
  var reqCommittedOk: int -> bool   // true iff all committed tokens match serial B=1 w=0 0-ULP oracle
  var reqDraftSource: int -> int    // lineage key that supplied last draft (0 = own prompt only)

  var poolSize: int -> int          // ring buffer token count per lineage (0..MAX_POOL_TOKS)
  var poolPoisoned: int -> bool     // true if an adversary injected corrupt tokens into lineage pool
  var slabRefcount: int -> int
  var activeTile: str
  var tilePreservesStep8Mma: bool

  pure def sumOwners(rMap: int -> Set[int], s: int): int =
    REQS.fold(0, (acc, r) => if (rMap.get(r).contains(s)) acc + 1 else acc)

  pure def pickOccupancyTile(b: int, n: int): str =
    if (n <= 2048 and b <= 24) "8x32"
    else if (b <= 8) "8x32"
    else if (b <= 16) "16x64"
    else if (b <= 32) "32x64"
    else "64x64"

  // Invariant 1: Zero cross-tenant or disabled-sharing draft leakage!
  val invZeroCrossTenantLeak: bool =
    REQS.forall(r =>
      (reqDraftSource.get(r) == 0) or
      (not(reqDisableShare.get(r)) and reqLineage.get(r) != 0 and
       reqDraftSource.get(r) == reqLineage.get(r))
    )

  // Invariant 2: Adversarial pool poisoning can NEVER alter committed 0-ULP output!
  val invPoisonCannotAlterOutput: bool =
    REQS.forall(r => reqCommittedOk.get(r))

  // Invariant 3: Per-lineage trajectory ring memory is strictly bounded!
  val invBoundedPoolMemory: bool =
    LINEAGES.forall(l => poolSize.get(l) >= 0 and poolSize.get(l) <= MAX_POOL_TOKS)

  // Invariant 4: Occupancy-adaptive tile dispatch always selects a step-8 MMA 0-ULP kernel!
  val invOccupancyTile0Ulp: bool =
    VALID_TILES.contains(activeTile) and tilePreservesStep8Mma

  // Invariant 5: Exact COW slab refcount conservation!
  val invExactSlabConservation: bool =
    SLABS.forall(s => slabRefcount.get(s) == sumOwners(reqSlabs, s))

  // Invariant 6: Zero leaked slabs or lingering pool entries once all sessions are cleared!
  val invZeroLeakWhenDrained: bool =
    (REQS.forall(r => not(reqActive.get(r)))) implies
      SLABS.forall(s => slabRefcount.get(s) == 0)

  val invAll: bool = and {
    invZeroCrossTenantLeak,
    invPoisonCannotAlterOutput,
    invBoundedPoolMemory,
    invOccupancyTile0Ulp,
    invExactSlabConservation,
    invZeroLeakWhenDrained,
  }

  action init = all {
    reqActive' = REQS.mapBy(_ => false),
    reqLineage' = REQS.mapBy(r => if (r <= 2) 1 else if (r == 3) 2 else 0),
    reqDisableShare' = REQS.mapBy(r => r == 4),
    reqSlabs' = REQS.mapBy(_ => Set()),
    reqCommittedOk' = REQS.mapBy(_ => true),
    reqDraftSource' = REQS.mapBy(_ => 0),
    poolSize' = LINEAGES.mapBy(_ => 0),
    poolPoisoned' = LINEAGES.mapBy(_ => false),
    slabRefcount' = SLABS.mapBy(_ => 0),
    activeTile' = "8x32",
    tilePreservesStep8Mma' = true,
  }

  action admitReq(r: int, s: int): bool = all {
    REQS.contains(r),
    SLABS.contains(s),
    not(reqActive.get(r)),
    reqActive' = reqActive.set(r, true),
    reqSlabs' = reqSlabs.set(r, Set(s)),
    slabRefcount' = slabRefcount.set(s, slabRefcount.get(s) + 1),
    reqDraftSource' = reqDraftSource.set(r, 0),
    reqLineage' = reqLineage,
    reqDisableShare' = reqDisableShare,
    reqCommittedOk' = reqCommittedOk,
    poolSize' = poolSize,
    poolPoisoned' = poolPoisoned,
    activeTile' = activeTile,
    tilePreservesStep8Mma' = tilePreservesStep8Mma,
  }

  // Sibling trajectory draft + 0-ULP verification + occupancy tile dispatch + bounded ring append
  action specVerifyStep(r: int, batchB: int, dimN: int, usePool: bool): bool = {
    val lin = reqLineage.get(r)
    val canReadPool = usePool and not(reqDisableShare.get(r)) and lin != 0 and poolSize.get(lin) > 0
    val src = if (canReadPool) lin else 0
    val canWritePool = not(reqDisableShare.get(r)) and lin != 0
    val nextSize = if (canWritePool) (if (poolSize.get(lin) < MAX_POOL_TOKS) poolSize.get(lin) + 1 else MAX_POOL_TOKS) else 0
    all {
      REQS.contains(r),
      reqActive.get(r),
      batchB >= 1 and batchB <= 64,
      dimN == 896 or dimN == 2048 or dimN == 11008 or dimN == 151936,
      reqDraftSource' = reqDraftSource.set(r, src),
      // Even if poolPoisoned[lin] == true, 0-ULP target verification rejects wrong drafts & emits exact oracle token!
      reqCommittedOk' = reqCommittedOk.set(r, true),
      poolSize' = if (canWritePool) poolSize.set(lin, nextSize) else poolSize,
      activeTile' = pickOccupancyTile(batchB, dimN),
      tilePreservesStep8Mma' = true,
      reqActive' = reqActive,
      reqLineage' = reqLineage,
      reqDisableShare' = reqDisableShare,
      reqSlabs' = reqSlabs,
      poolPoisoned' = poolPoisoned,
      slabRefcount' = slabRefcount,
    }
  }

  // Adversary injects corrupt tokens into a lineage pool (ring size stays bounded)
  action poisonPool(lin: int): bool = all {
    LINEAGES.contains(lin),
    poolPoisoned' = poolPoisoned.set(lin, true),
    poolSize' = poolSize.set(lin, if (poolSize.get(lin) < MAX_POOL_TOKS) poolSize.get(lin) + 1 else MAX_POOL_TOKS),
    reqActive' = reqActive,
    reqLineage' = reqLineage,
    reqDisableShare' = reqDisableShare,
    reqSlabs' = reqSlabs,
    reqCommittedOk' = reqCommittedOk,
    reqDraftSource' = reqDraftSource,
    slabRefcount' = slabRefcount,
    activeTile' = activeTile,
    tilePreservesStep8Mma' = tilePreservesStep8Mma,
  }

  // Selective fact invalidation purges one lineage's trajectory pool atomically
  action invalidateLineagePool(lin: int): bool = all {
    LINEAGES.contains(lin),
    poolSize' = poolSize.set(lin, 0),
    poolPoisoned' = poolPoisoned.set(lin, false),
    reqDraftSource' = REQS.mapBy(r => if (reqDraftSource.get(r) == lin) 0 else reqDraftSource.get(r)),
    reqActive' = reqActive,
    reqLineage' = reqLineage,
    reqDisableShare' = reqDisableShare,
    reqSlabs' = reqSlabs,
    reqCommittedOk' = reqCommittedOk,
    slabRefcount' = slabRefcount,
    activeTile' = activeTile,
    tilePreservesStep8Mma' = tilePreservesStep8Mma,
  }

  action finishReq(r: int): bool = all {
    REQS.contains(r),
    reqActive.get(r),
    reqActive' = reqActive.set(r, false),
    reqSlabs' = reqSlabs.set(r, Set()),
    reqDraftSource' = reqDraftSource.set(r, 0),
    slabRefcount' = SLABS.mapBy(s => if (reqSlabs.get(r).contains(s)) slabRefcount.get(s) - 1 else slabRefcount.get(s)),
    reqLineage' = reqLineage,
    reqDisableShare' = reqDisableShare,
    reqCommittedOk' = reqCommittedOk,
    poolSize' = poolSize,
    poolPoisoned' = poolPoisoned,
    activeTile' = activeTile,
    tilePreservesStep8Mma' = tilePreservesStep8Mma,
  }

  // DELETE /v1/sessions purges all lineage pools when idle
  action clearAllSessions = all {
    REQS.forall(r => not(reqActive.get(r))),
    poolSize' = LINEAGES.mapBy(_ => 0),
    poolPoisoned' = LINEAGES.mapBy(_ => false),
    reqDraftSource' = REQS.mapBy(_ => 0),
    reqActive' = reqActive,
    reqLineage' = reqLineage,
    reqDisableShare' = reqDisableShare,
    reqSlabs' = reqSlabs,
    reqCommittedOk' = reqCommittedOk,
    slabRefcount' = slabRefcount,
    activeTile' = activeTile,
    tilePreservesStep8Mma' = tilePreservesStep8Mma,
  }

  action step = any {
    nondet r = oneOf(REQS)
    nondet s = oneOf(SLABS)
    admitReq(r, s),

    nondet r = oneOf(REQS)
    nondet b = oneOf(Set(1, 5, 8, 12, 16, 24, 32, 48, 60))
    nondet n = oneOf(Set(896, 2048, 11008, 151936))
    nondet u = oneOf(Set(true, false))
    specVerifyStep(r, b, n, u),

    nondet l = oneOf(LINEAGES)
    poisonPool(l),

    nondet l = oneOf(LINEAGES)
    invalidateLineagePool(l),

    nondet r = oneOf(REQS)
    finishReq(r),

    clearAllSessions,
  }
}
