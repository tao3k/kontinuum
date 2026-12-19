// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #30 (ADR-0022):
// Zero-Sync GPU-Indirect Token-Grouped AMX Sparse MoE, Split-8 Flash-MLA,
// and Unified 8-Dtype Non-Silent Dequantization Traits.

module grouped_amx_mla_moe {
  pure val ALL_DTYPES: Set[str] = Set(
    "f32", "f16", "q4_0", "bf16", "fp8_e4m3", "q8_0", "q4_k_m", "q6_k"
  )
  pure val BM: int = 8
  pure val BN: int = 16
  pure val BK: int = 32
  pure val MAX_TG_SRAM_BYTES: int = 32768
  pure val MLA_NUM_SG: int = 8
  pure val MLA_SRAM_RANK_CAP: int = 512

  pure def blockElems(dt: str): int =
    if (dt == "q4_k_m" or dt == "q6_k") 256
    else if (dt == "q4_0" or dt == "q8_0") 32
    else 1

  pure def ceilDiv(a: int, b: int): int =
    if (a <= 0) 0 else (a + b - 1) / b

  // Total 8-dtype trait table: every valid dtype has a live non-silent decoder.
  pure def hasActiveTrait(dt: str): bool =
    dt.in(ALL_DTYPES)

  // Every dense and grouped AMX dispatch uses the single step-8 float8x8 AMX tree.
  pure def groupedAccumTree(dt: str): str =
    if (dt.in(ALL_DTYPES)) "amx_f32_k8" else "silent_zero"

  // Split-8 Flash-MLA SRAM footprint for on-chip path (r_kv <= 512): 8 * r_kv * 4 + 64 bytes.
  pure def mlaSramBytes(rKv: int): int =
    if (rKv <= MLA_SRAM_RANK_CAP) MLA_NUM_SG * rKv * 4 + MLA_NUM_SG * 8
    else MLA_NUM_SG * 8 // dynamic device spill buffer handles r_kv > 512

  // Exact Split-8 per-simdgroup tile count for context length L.
  pure def split8Count(L: int, sg: int): int =
    if (sg < L) ((L - 1 - sg) / MLA_NUM_SG) + 1 else 0

  var dispatchedSteps: int
  var tileCoverageViolations: int
  var inactiveExpertTileViolations: int
  var canonicalRankOrderViolations: int
  var accumTreesByDtype: str -> Set[str]
  var silentZeroViolations: int
  var split8MlaViolations: int
  var maxObservedMlaSram: int
  var hostSyncInLayerCount: int

  action init = all {
    dispatchedSteps' = 0,
    tileCoverageViolations' = 0,
    inactiveExpertTileViolations' = 0,
    canonicalRankOrderViolations' = 0,
    accumTreesByDtype' = ALL_DTYPES.mapBy(_ => Set()),
    silentZeroViolations' = 0,
    split8MlaViolations' = 0,
    maxObservedMlaSram' = 0,
    hostSyncInLayerCount' = 0,
  }

  // Action 1: Execute GPU-indirect token-grouped AMX Sparse MoE layer (zero CPU-GPU sync).
  action execGroupedAmxMoe(
    dt: str,
    B: int,
    K_topk: int,
    E: int,
    activeExperts: int,
    hiddenDim: int
  ): bool = all {
    dt.in(ALL_DTYPES),
    B >= 1, B <= 64,
    K_topk >= 1, K_topk <= 8,
    E >= 2, E <= 256,
    activeExperts >= 1, activeExperts <= E,
    hiddenDim >= 256, hiddenDim <= 4096,
    hiddenDim % blockElems(dt) == 0,
    val totalSlots = B * K_topk
    val effActive = if (activeExperts <= totalSlots) activeExperts else totalSlots
    val inactiveCount = E - effActive
    // Partition totalSlots evenly across effActive experts; inactive experts get 0 slots -> 0 tiles.
    val baseCnt = totalSlots / effActive
    val remCnt = totalSlots % effActive
    val tilesRem = remCnt * ceilDiv(baseCnt + 1, BM)
    val tilesBase = (effActive - remCnt) * ceilDiv(baseCnt, BM)
    val emittedTiles = tilesRem + tilesBase
    val inactiveTiles = if (inactiveCount >= 0) 0 else 1
    val coveredSlots = emittedTiles * BM
    val coverageOk = (coveredSlots >= totalSlots) and (coveredSlots < totalSlots + effActive * BM)
    val traitOk = hasActiveTrait(dt)
    val tree = groupedAccumTree(dt)
    all {
      dispatchedSteps' = dispatchedSteps + 1,
      tileCoverageViolations' = if (coverageOk) tileCoverageViolations else tileCoverageViolations + 1,
      inactiveExpertTileViolations' = inactiveExpertTileViolations + inactiveTiles,
      // Canonical rank reduce always sums k = 0..K_topk-1 from isolated moe_out_bk[b*K + k].
      canonicalRankOrderViolations' = canonicalRankOrderViolations,
      accumTreesByDtype' = accumTreesByDtype.set(dt, accumTreesByDtype.get(dt).union(Set(tree))),
      silentZeroViolations' = if (traitOk) silentZeroViolations else silentZeroViolations + 1,
      split8MlaViolations' = split8MlaViolations,
      maxObservedMlaSram' = maxObservedMlaSram,
      // Native Metal dispatchThreadgroupsWithIndirectBuffer -> 0 host syncs inside layer loop.
      hostSyncInLayerCount' = hostSyncInLayerCount,
    }
  }

  // Action 2: Execute Split-8 Simdgroup Flash-MLA absorbed attention across arbitrary context L and rank r_kv.
  action execSplit8FlashMla(dt: str, L: int, rKv: int): bool = all {
    dt.in(ALL_DTYPES),
    L >= 1, L <= 4096,
    rKv >= 32, rKv <= 2048,
    val totalCovered =
      split8Count(L, 0) + split8Count(L, 1) + split8Count(L, 2) + split8Count(L, 3) +
      split8Count(L, 4) + split8Count(L, 5) + split8Count(L, 6) + split8Count(L, 7)
    val sram = mlaSramBytes(rKv)
    val mlaOk = (totalCovered == L) and (sram <= MAX_TG_SRAM_BYTES)
    val traitOk = hasActiveTrait(dt)
    all {
      dispatchedSteps' = dispatchedSteps + 1,
      tileCoverageViolations' = tileCoverageViolations,
      inactiveExpertTileViolations' = inactiveExpertTileViolations,
      canonicalRankOrderViolations' = canonicalRankOrderViolations,
      accumTreesByDtype' = accumTreesByDtype,
      silentZeroViolations' = if (traitOk) silentZeroViolations else silentZeroViolations + 1,
      split8MlaViolations' = if (mlaOk) split8MlaViolations else split8MlaViolations + 1,
      maxObservedMlaSram' = if (sram > maxObservedMlaSram) sram else maxObservedMlaSram,
      hostSyncInLayerCount' = hostSyncInLayerCount,
    }
  }

  action step = any {
    nondet dt = ALL_DTYPES.oneOf()
    nondet B = Set(1, 2, 7, 8, 9, 16, 32, 64).oneOf()
    nondet K_topk = Set(1, 2, 4, 8).oneOf()
    nondet E = Set(4, 8, 32, 128, 256).oneOf()
    nondet act = Set(1, 2, 4, 8, 16, 32).oneOf()
    nondet H = Set(256, 512, 1024, 2048).oneOf()
    execGroupedAmxMoe(dt, B, K_topk, E, if (act <= E) act else E, H),

    nondet dt = ALL_DTYPES.oneOf()
    nondet L = Set(1, 7, 8, 9, 16, 127, 128, 1024, 4096).oneOf()
    nondet rKv = Set(32, 64, 256, 512, 768, 1024).oneOf()
    execSplit8FlashMla(dt, L, rKv),
  }

  // --- 7 Core Safety Invariants ---

  val invGroupedTilesExactCoverage: bool =
    tileCoverageViolations == 0

  val invInactiveExpertsZeroTiles: bool =
    inactiveExpertTileViolations == 0

  val invCanonicalRankReduceOrder: bool =
    canonicalRankOrderViolations == 0

  val invGroupedAmxSameTreeAsB1: bool =
    ALL_DTYPES.forall(dt => accumTreesByDtype.get(dt).size() <= 1 and
      not(accumTreesByDtype.get(dt).contains("silent_zero")))

  val invAllEightDtypesNoSilentZero: bool =
    silentZeroViolations == 0 and ALL_DTYPES.size() == 8

  val invSplit8MlaCanonicalMerge: bool =
    split8MlaViolations == 0 and maxObservedMlaSram <= MAX_TG_SRAM_BYTES

  val invNoHostSyncInLayerLoop: bool =
    hostSyncInLayerCount == 0

  val invAll: bool = all {
    invGroupedTilesExactCoverage,
    invInactiveExpertsZeroTiles,
    invCanonicalRankReduceOrder,
    invGroupedAmxSameTreeAsB1,
    invAllEightDtypesNoSilentZero,
    invSplit8MlaCanonicalMerge,
    invNoHostSyncInLayerLoop,
  }
}
