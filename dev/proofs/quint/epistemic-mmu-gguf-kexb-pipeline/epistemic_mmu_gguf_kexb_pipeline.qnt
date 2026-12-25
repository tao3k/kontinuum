// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Checking Specification for:
//   - REQ-EMMU-23: Windowed Zero-Copy Metal Prim Executor
//   - REQ-EMMU-24: Native Multi-Shard GGUF Streaming Open-Strata `KEXB1` Compiler
//   - REQ-EMMU-25: Plane-2 <-> Plane-3 Boundary Contract & Open Composable Mesh

module epistemic_mmu_gguf_kexb_pipeline {
  pure val NUM_LAYERS = 4
  pure val NUM_EXPERTS = 4
  pure val MAX_OPEN_STRATA = 8
  pure val MAX_BUILD_RSS = 16

  var openStrataCount : int
  var curLayer : int
  var compiledSlots : int
  var activeBuildRss : int
  var sourceEvictedLayers : int
  var finalized : bool
  var primZeroCopyReady : bool
  var plane2CommandsAdmitted : int
  var plane3SchemeCallbacks : int

  action init = all {
    openStrataCount' = 1, // starts with 1 stratum, openly composable up to MAX_OPEN_STRATA!
    curLayer' = 0,
    compiledSlots' = 0,
    activeBuildRss' = 0,
    sourceEvictedLayers' = 0,
    finalized' = false,
    primZeroCopyReady' = false,
    plane2CommandsAdmitted' = 0,
    plane3SchemeCallbacks' = 0,
  }

  // Plane-2 composes another open residency stratum dynamically (never locked to 2 or 3!)
  action composeStratum: bool = all {
    openStrataCount < MAX_OPEN_STRATA,
    openStrataCount' = openStrataCount + 1,
    plane2CommandsAdmitted' = plane2CommandsAdmitted + 1,
    curLayer' = curLayer,
    compiledSlots' = compiledSlots,
    activeBuildRss' = activeBuildRss,
    sourceEvictedLayers' = sourceEvictedLayers,
    finalized' = finalized,
    primZeroCopyReady' = primZeroCopyReady,
    plane3SchemeCallbacks' = plane3SchemeCallbacks,
  }

  // Plane-2 lowers a streaming layer compile command to Plane-3 with valid stratumId < openStrataCount
  action streamNextLayer(stratumId: int): bool = all {
    not(finalized),
    curLayer < NUM_LAYERS,
    0 <= stratumId and stratumId < openStrataCount,
    activeBuildRss == 0,
    curLayer' = curLayer + 1,
    compiledSlots' = compiledSlots + NUM_EXPERTS,
    activeBuildRss' = 0,
    sourceEvictedLayers' = sourceEvictedLayers + 1,
    plane2CommandsAdmitted' = plane2CommandsAdmitted + 1,
    openStrataCount' = openStrataCount,
    finalized' = finalized,
    primZeroCopyReady' = primZeroCopyReady,
    plane3SchemeCallbacks' = plane3SchemeCallbacks,
  }

  // Finalize KEXB1 CRC32C and bind zero-copy to Metal Prim Executor
  action finalizeAndBindMetalPrim: bool = all {
    not(finalized),
    curLayer == NUM_LAYERS,
    compiledSlots == NUM_LAYERS * NUM_EXPERTS,
    finalized' = true,
    primZeroCopyReady' = true,
    plane2CommandsAdmitted' = plane2CommandsAdmitted + 1,
    openStrataCount' = openStrataCount,
    curLayer' = curLayer,
    compiledSlots' = compiledSlots,
    activeBuildRss' = activeBuildRss,
    sourceEvictedLayers' = sourceEvictedLayers,
    plane3SchemeCallbacks' = plane3SchemeCallbacks,
  }

  action step = any {
    composeStratum,
    nondet sid = 0.to(MAX_OPEN_STRATA - 1).oneOf()
    streamNextLayer(sid),
    finalizeAndBindMetalPrim,
  }

  // --- Safety Invariants ---
  val invOpenStrataRange: bool =
    openStrataCount >= 1 and openStrataCount <= MAX_OPEN_STRATA

  val invBoundedBuildRss: bool =
    activeBuildRss <= MAX_BUILD_RSS and
    sourceEvictedLayers == curLayer and
    compiledSlots == curLayer * NUM_EXPERTS

  val invStrictPlaneBoundary: bool =
    plane3SchemeCallbacks == 0 and
    (not(primZeroCopyReady) or (finalized and compiledSlots == NUM_LAYERS * NUM_EXPERTS))

  val invAll: bool = all {
    invOpenStrataRange,
    invBoundedBuildRss,
    invStrictPlaneBoundary,
  }
}
