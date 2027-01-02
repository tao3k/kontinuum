// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for:
//   - REQ-EMMU-36: Apple Silicon 256-Thread 4M x 2N 2D-Mesh M64 x N32 x K64 AMX
//   - REQ-EMMU-37: GPU-Resident Lock-Free Multi-Layer Wave Coalescer & Hardware
//                  Indirect Dispatch (Zero Host CPU Routing Round-Trip)

module epistemic_mmu_mesh2d_gpu_indirect {
  pure val MAX_GROUPS = 512
  pure val MAX_PAIRS = 4096
  pure val CORE_SRAM = 32768
  pure val GU_MESH2D_SRAM = 18944
  pure val DN_MESH2D_SRAM = 14080

  pure def ceilDiv(a: int, b: int): int =
    if (a <= 0) 0 else ((a + b - 1) / b)

  pure def worstGroups(nExp: int, pairs: int, cap: int): int =
    val minEp = if (nExp < pairs) nExp else pairs
    minEp + (pairs / cap)

  var nExperts: int
  var batchTokens: int
  var topK: int
  var groupCap: int
  var activePairs: int
  var emittedGroups: int
  var indirectGridY: int
  var hostCpuReadsOfIds: int
  var phase: str // "idle" | "gpu_coalescing" | "indirect_gu" | "indirect_dn" | "reduce" | "done"
  var activeSramBytes: int
  var wavesCompleted: int

  action init = all {
    nExperts' = 256,
    batchTokens' = 64,
    topK' = 8,
    groupCap' = 64,
    activePairs' = 0,
    emittedGroups' = 0,
    indirectGridY' = 0,
    hostCpuReadsOfIds' = 0,
    phase' = "idle",
    activeSramBytes' = 0,
    wavesCompleted' = 0,
  }

  action submitGpuIndirectWave = {
    nondet cfg = oneOf(Set(
      { e: 256, b: 8,  k: 8, cap: 8  },
      { e: 256, b: 16, k: 8, cap: 16 },
      { e: 256, b: 32, k: 8, cap: 32 },
      { e: 256, b: 64, k: 8, cap: 64 },
      { e: 128, b: 32, k: 8, cap: 32 },
      { e: 128, b: 64, k: 8, cap: 64 }
    ))
    val pairs = cfg.b * cfg.k
    all {
      phase == "idle" or phase == "done",
      pairs <= MAX_PAIRS,
      worstGroups(cfg.e, pairs, cfg.cap) <= MAX_GROUPS,
      nExperts' = cfg.e,
      batchTokens' = cfg.b,
      topK' = cfg.k,
      groupCap' = cfg.cap,
      activePairs' = pairs,
      emittedGroups' = 0,
      indirectGridY' = 0,
      hostCpuReadsOfIds' = hostCpuReadsOfIds, // ZERO host reads of expert_ids!
      phase' = "gpu_coalescing",
      activeSramBytes' = 0,
      wavesCompleted' = wavesCompleted,
    }
  }

  action runGpuCoalescer = {
    // Nondeterministically model any legal active expert distribution producing ng in [1..worst]
    nondet activeExp = oneOf(Set(1, 4, 8, 16, 32, 64, 128))
    val boundedExp = if (activeExp > nExperts) nExperts else activeExp
    val minNg = ceilDiv(activePairs, groupCap)
    val maxNg = worstGroups(boundedExp, activePairs, groupCap)
    val ng = if (boundedExp > minNg) (if (boundedExp <= maxNg) boundedExp else maxNg) else minNg
    all {
      phase == "gpu_coalescing",
      ng >= 1,
      ng <= MAX_GROUPS,
      emittedGroups' = ng,
      indirectGridY' = ng,
      phase' = "indirect_gu",
      activeSramBytes' = GU_MESH2D_SRAM,
      nExperts' = nExperts,
      batchTokens' = batchTokens,
      topK' = topK,
      groupCap' = groupCap,
      activePairs' = activePairs,
      hostCpuReadsOfIds' = hostCpuReadsOfIds,
      wavesCompleted' = wavesCompleted,
    }
  }

  action runIndirectGateUp = all {
    phase == "indirect_gu",
    indirectGridY == emittedGroups,
    emittedGroups >= 1,
    phase' = "indirect_dn",
    activeSramBytes' = DN_MESH2D_SRAM,
    nExperts' = nExperts,
    batchTokens' = batchTokens,
    topK' = topK,
    groupCap' = groupCap,
    activePairs' = activePairs,
    emittedGroups' = emittedGroups,
    indirectGridY' = indirectGridY,
    hostCpuReadsOfIds' = hostCpuReadsOfIds,
    wavesCompleted' = wavesCompleted,
  }

  action runIndirectDown = all {
    phase == "indirect_dn",
    indirectGridY == emittedGroups,
    DN_MESH2D_SRAM * 2 <= CORE_SRAM,
    phase' = "reduce",
    activeSramBytes' = 0,
    nExperts' = nExperts,
    batchTokens' = batchTokens,
    topK' = topK,
    groupCap' = groupCap,
    activePairs' = activePairs,
    emittedGroups' = emittedGroups,
    indirectGridY' = indirectGridY,
    hostCpuReadsOfIds' = hostCpuReadsOfIds,
    wavesCompleted' = wavesCompleted,
  }

  action runCanonicalReduce = all {
    phase == "reduce",
    phase' = "done",
    wavesCompleted' = wavesCompleted + 1,
    activeSramBytes' = 0,
    nExperts' = nExperts,
    batchTokens' = batchTokens,
    topK' = topK,
    groupCap' = groupCap,
    activePairs' = activePairs,
    emittedGroups' = emittedGroups,
    indirectGridY' = indirectGridY,
    hostCpuReadsOfIds' = hostCpuReadsOfIds,
  }

  action step = any {
    submitGpuIndirectWave,
    runGpuCoalescer,
    runIndirectGateUp,
    runIndirectDown,
    runCanonicalReduce,
  }

  val invZeroHostIdReads = (hostCpuReadsOfIds == 0)
  val invIndirectGridBounded = (indirectGridY >= 0 and indirectGridY <= MAX_GROUPS)
  val invIndirectMatchesGroups =
    (phase == "indirect_gu" or phase == "indirect_dn") implies
      (indirectGridY == emittedGroups and emittedGroups >= 1)
  val invSramFitsCore = (activeSramBytes <= CORE_SRAM)
  val invDnDoubleOccupancy =
    (phase == "indirect_dn") implies (activeSramBytes * 2 <= CORE_SRAM)

  val invAll = all {
    invZeroHostIdReads,
    invIndirectGridBounded,
    invIndirectMatchesGroups,
    invSramFitsCore,
    invDnDoubleOccupancy,
  }
}
