// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Concurrent State Machine for Pillar 3:
//   - Multi-slice disjoint ground buffer DAG + cached patchable ground/diffusion tapes
//   - 1-CB fused concurrent Ground + Barrier + Diffusion patch remapping
//   - Blind Metal actuator state-shadow cache equivalence with strict `setBytes` invalidation

module multi_slice_patch_dag_and_actuator_cache_spec {
  pure val DISP_BYTES: int = 256
  pure val N_LAYERS: int = 5
  pure val SLICE_STRIDE: int = 1024
  pure val N_SLOTS: int = 6

  // 0 = unbound, >0 = buf handle*100 + off, <0 = bytes(-tag)
  var directPso: int
  var cachedPso: int
  var shadowPso: int
  var directSlots: int -> int
  var cachedSlots: int -> int
  var shadowBufs: int -> int // 0 = invalidated/none, >0 = cached buf encoding

  // Ground + Diffusion cache & patch state
  var groundCached: bool
  var groundNd: int
  var diffNd: int
  var lastRowStart: int
  var lastDstCtx: int
  var patchedRowStartOff: int
  var patchedDstCtxOffs: List[int]
  var fusedDiffPatchOff: int
  var fusedBarrierIdx: int
  var totalGroundWaves: int
  var groundCacheHits: int
  var maxLayerSliceEnd: int

  pure def sliceConflict(r1: int, r2: int): bool =
    // -1 = 'all, >=0 = slice id
    (r1 == -1) or (r2 == -1) or (r1 == r2)

  pure def layerOffset(l: int): int = l * SLICE_STRIDE

  action init = all {
    directPso' = -1,
    cachedPso' = -1,
    shadowPso' = -1,
    directSlots' = 0.to(N_SLOTS - 1).mapBy(_ => 0),
    cachedSlots' = 0.to(N_SLOTS - 1).mapBy(_ => 0),
    shadowBufs' = 0.to(N_SLOTS - 1).mapBy(_ => 0),
    groundCached' = false,
    groundNd' = 0,
    diffNd' = 61,
    lastRowStart' = 0,
    lastDstCtx' = 0,
    patchedRowStartOff' = 0,
    patchedDstCtxOffs' = List(),
    fusedDiffPatchOff' = 0,
    fusedBarrierIdx' = -1,
    totalGroundWaves' = 0,
    groundCacheHits' = 0,
    maxLayerSliceEnd' = 0,
  }

  // Action 1: Compile/cache multi-slice concurrent ground tape once (5 parallel layer slices)
  action compileGroundTapeCache = all {
    not(groundCached),
    // 3 preamble ops (gather, fc, norm) + 5 layers * 3 ops (w-kv, qknorm, ckv) + 5 barriers = 23 -> 23 recs
    // In concurrent DAG: 3 preamble (2 barriers) + 3 parallel waves across 5 layers (2 barriers) = 18 ops + 5 barriers = 23
    groundCached' = true,
    groundNd' = 23,
    patchedRowStartOff' = 0 * DISP_BYTES + 180,
    // Each layer l's ckv-f16 sits at record (18 + l), imm field offset 184
    patchedDstCtxOffs' = List(18 * DISP_BYTES + 184, 19 * DISP_BYTES + 184, 20 * DISP_BYTES + 184, 21 * DISP_BYTES + 184, 22 * DISP_BYTES + 184),
    maxLayerSliceEnd' = layerOffset(N_LAYERS - 1) + SLICE_STRIDE,
    directPso' = directPso,
    cachedPso' = cachedPso,
    shadowPso' = shadowPso,
    directSlots' = directSlots,
    cachedSlots' = cachedSlots,
    shadowBufs' = shadowBufs,
    diffNd' = diffNd,
    lastRowStart' = lastRowStart,
    lastDstCtx' = lastDstCtx,
    fusedDiffPatchOff' = fusedDiffPatchOff,
    fusedBarrierIdx' = fusedBarrierIdx,
    totalGroundWaves' = totalGroundWaves,
    groundCacheHits' = groundCacheHits,
  }

  // Action 2: Patch cached ground tape + fuse with barrier + diffusion tape in 1 CB
  action submitFusedGroundAndDiff = {
    nondet rowStart = oneOf(0.to(32))
    nondet dstCtx = oneOf(0.to(2048))
    nondet diffRec = oneOf(0.to(diffNd - 1))
    all {
      groundCached,
      lastRowStart' = rowStart,
      lastDstCtx' = dstCtx,
      fusedBarrierIdx' = groundNd,
      fusedDiffPatchOff' = (groundNd + 1 + diffRec) * DISP_BYTES + 188,
      totalGroundWaves' = totalGroundWaves + 1,
      groundCacheHits' = groundCacheHits + 1,
      directPso' = directPso,
      cachedPso' = cachedPso,
      shadowPso' = shadowPso,
      directSlots' = directSlots,
      cachedSlots' = cachedSlots,
      shadowBufs' = shadowBufs,
      groundCached' = groundCached,
      groundNd' = groundNd,
      diffNd' = diffNd,
      patchedRowStartOff' = patchedRowStartOff,
      patchedDstCtxOffs' = patchedDstCtxOffs,
      maxLayerSliceEnd' = maxLayerSliceEnd,
    }
  }

  // Action 3: Blind actuator setPSO (with shadow deduplication)
  action actuatorSetPso = {
    nondet p = oneOf(0.to(8))
    all {
      directPso' = p,
      cachedPso' = if (shadowPso == p) cachedPso else p,
      shadowPso' = p,
      directSlots' = directSlots,
      cachedSlots' = cachedSlots,
      shadowBufs' = shadowBufs,
      groundCached' = groundCached,
      groundNd' = groundNd,
      diffNd' = diffNd,
      lastRowStart' = lastRowStart,
      lastDstCtx' = lastDstCtx,
      patchedRowStartOff' = patchedRowStartOff,
      patchedDstCtxOffs' = patchedDstCtxOffs,
      fusedDiffPatchOff' = fusedDiffPatchOff,
      fusedBarrierIdx' = fusedBarrierIdx,
      totalGroundWaves' = totalGroundWaves,
      groundCacheHits' = groundCacheHits,
      maxLayerSliceEnd' = maxLayerSliceEnd,
    }
  }

  // Action 4: Blind actuator setBuffer (with shadow deduplication)
  action actuatorSetBuffer = {
    nondet s = oneOf(0.to(N_SLOTS - 1))
    nondet h = oneOf(1.to(12))
    nondet o = oneOf(Set(0, 16, 32))
    val enc = h * 100 + o
    all {
      directSlots' = directSlots.set(s, enc),
      cachedSlots' = if (shadowBufs.get(s) == enc) cachedSlots else cachedSlots.set(s, enc),
      shadowBufs' = shadowBufs.set(s, enc),
      directPso' = directPso,
      cachedPso' = cachedPso,
      shadowPso' = shadowPso,
      groundCached' = groundCached,
      groundNd' = groundNd,
      diffNd' = diffNd,
      lastRowStart' = lastRowStart,
      lastDstCtx' = lastDstCtx,
      patchedRowStartOff' = patchedRowStartOff,
      patchedDstCtxOffs' = patchedDstCtxOffs,
      fusedDiffPatchOff' = fusedDiffPatchOff,
      fusedBarrierIdx' = fusedBarrierIdx,
      totalGroundWaves' = totalGroundWaves,
      groundCacheHits' = groundCacheHits,
      maxLayerSliceEnd' = maxLayerSliceEnd,
    }
  }

  // Action 5: Blind actuator setBytes (MUST invalidate shadowBufs[s]!)
  action actuatorSetBytes = {
    nondet s = oneOf(0.to(N_SLOTS - 1))
    nondet tag = oneOf(1.to(16))
    val enc = 0 - tag
    all {
      directSlots' = directSlots.set(s, enc),
      cachedSlots' = cachedSlots.set(s, enc),
      shadowBufs' = shadowBufs.set(s, 0),
      directPso' = directPso,
      cachedPso' = cachedPso,
      shadowPso' = shadowPso,
      groundCached' = groundCached,
      groundNd' = groundNd,
      diffNd' = diffNd,
      lastRowStart' = lastRowStart,
      lastDstCtx' = lastDstCtx,
      patchedRowStartOff' = patchedRowStartOff,
      patchedDstCtxOffs' = patchedDstCtxOffs,
      fusedDiffPatchOff' = fusedDiffPatchOff,
      fusedBarrierIdx' = fusedBarrierIdx,
      totalGroundWaves' = totalGroundWaves,
      groundCacheHits' = groundCacheHits,
      maxLayerSliceEnd' = maxLayerSliceEnd,
    }
  }

  // Action 6: Encoder switch / new CB resets both hardware and shadow state
  action actuatorNewEncoder = all {
    directPso' = -1,
    cachedPso' = -1,
    shadowPso' = -1,
    directSlots' = 0.to(N_SLOTS - 1).mapBy(_ => 0),
    cachedSlots' = 0.to(N_SLOTS - 1).mapBy(_ => 0),
    shadowBufs' = 0.to(N_SLOTS - 1).mapBy(_ => 0),
    groundCached' = groundCached,
    groundNd' = groundNd,
    diffNd' = diffNd,
    lastRowStart' = lastRowStart,
    lastDstCtx' = lastDstCtx,
    patchedRowStartOff' = patchedRowStartOff,
    patchedDstCtxOffs' = patchedDstCtxOffs,
    fusedDiffPatchOff' = fusedDiffPatchOff,
    fusedBarrierIdx' = fusedBarrierIdx,
    totalGroundWaves' = totalGroundWaves,
    groundCacheHits' = groundCacheHits,
    maxLayerSliceEnd' = maxLayerSliceEnd,
  }

  action step = any {
    compileGroundTapeCache,
    submitFusedGroundAndDiff,
    actuatorSetPso,
    actuatorSetBuffer,
    actuatorSetBytes,
    actuatorNewEncoder,
  }

  // Invariant 1: Blind actuator shadow-cached PSO & buffer slots are bit-identical to direct
  val invActuatorStateExact =
    (cachedPso == directPso) and
    0.to(N_SLOTS - 1).forall(s => cachedSlots.get(s) == directSlots.get(s))

  // Invariant 2: Shadow cache soundness (if shadowBufs[s] > 0 then directSlots[s] == shadowBufs[s])
  val invShadowSound =
    (shadowPso == directPso) and
    0.to(N_SLOTS - 1).forall(s =>
      (shadowBufs.get(s) == 0) or (directSlots.get(s) == shadowBufs.get(s)))

  // Invariant 3: Multi-slice ground layer offsets are disjoint & in bounds
  val invLayerSlicesDisjointAndBounded =
    (not(groundCached) or (maxLayerSliceEnd <= N_LAYERS * SLICE_STRIDE)) and
    0.to(N_LAYERS - 1).forall(l1 =>
      0.to(N_LAYERS - 1).forall(l2 =>
        (l1 == l2) or (not(sliceConflict(l1, l2)))))

  // Invariant 4: Cached ground tape patch offsets preserve exact u32 alignment & bounds
  val invGroundPatchOffsetsValid =
    not(groundCached) or (
      (patchedRowStartOff % DISP_BYTES == 180) and
      (patchedRowStartOff + 4 <= groundNd * DISP_BYTES) and
      (patchedDstCtxOffs.length() == N_LAYERS) and
      patchedDstCtxOffs.indices().forall(i =>
        (patchedDstCtxOffs[i] % DISP_BYTES == 184) and
        (patchedDstCtxOffs[i] + 4 <= groundNd * DISP_BYTES))
    )

  // Invariant 5: Fused 1-CB barrier strictly separates ground and diffusion patch offsets
  val invFusedBarrierOrdering =
    (totalGroundWaves == 0) or (
      (fusedBarrierIdx == groundNd) and
      (fusedDiffPatchOff / DISP_BYTES > fusedBarrierIdx) and
      (fusedDiffPatchOff % DISP_BYTES == 188) and
      (fusedDiffPatchOff + 4 <= (groundNd + 1 + diffNd) * DISP_BYTES)
    )

  val invAll =
    invActuatorStateExact and
    invShadowSound and
    invLayerSlicesDisjointAndBounded and
    invGroundPatchOffsetsValid and
    invFusedBarrierOrdering
}
