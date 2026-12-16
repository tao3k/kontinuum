// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `models/hybrid-ssm/objects.ss`:
// Gated DeltaNet SSM config geometry validation, 64-byte alignment of snapshot
// and hybrid slab layouts, and fail-closed dtype/schedule/conv-kernel guards.

module hybrid_ssm_config_and_slab_safety_spec {
  pure val ALIGN_BYTES : int = 64

  var ssmLayers : int
  var gqaLayers : int
  var convKernel : int
  var snapshotBytes : int
  var slabBytes : int
  var validConfigs : int
  var rejectedCalls : int
  var unsafeAlloc : bool
  var lastAction : str

  pure def align64(n: int): int =
    if (n <= 0) 0 else ((n + 63) / 64) * 64

  action init = all {
    ssmLayers' = 3,
    gqaLayers' = 1,
    convKernel' = 4,
    snapshotBytes' = 68608,
    slabBytes' = 209920,
    validConfigs' = 0,
    rejectedCalls' = 0,
    unsafeAlloc' = false,
    lastAction' = "init",
  }

  action buildValidHybridSlab(nSsm: int, nGqa: int, dc: int, snapRaw: int, gqaRaw: int): bool = all {
    nSsm >= 1,
    nGqa >= 0,
    dc >= 2,
    snapRaw > 0,
    gqaRaw > 0,
    val sb = align64(snapRaw)
    val gb = align64(gqaRaw)
    all {
      ssmLayers' = nSsm,
      gqaLayers' = nGqa,
      convKernel' = dc,
      snapshotBytes' = sb,
      slabBytes' = nSsm * sb + nGqa * gb,
      validConfigs' = validConfigs + 1,
      rejectedCalls' = rejectedCalls,
      unsafeAlloc' = unsafeAlloc,
      lastAction' = "buildValidHybridSlab",
    }
  }

  action rejectInvalidScheduleOrConv = all {
    ssmLayers' = ssmLayers,
    gqaLayers' = gqaLayers,
    convKernel' = convKernel,
    snapshotBytes' = snapshotBytes,
    slabBytes' = slabBytes,
    validConfigs' = validConfigs,
    rejectedCalls' = rejectedCalls + 1,
    unsafeAlloc' = unsafeAlloc,
    lastAction' = "rejectInvalidScheduleOrConv",
  }

  action rejectUnknownDtypeOrBadKv = all {
    ssmLayers' = ssmLayers,
    gqaLayers' = gqaLayers,
    convKernel' = convKernel,
    snapshotBytes' = snapshotBytes,
    slabBytes' = 0,
    validConfigs' = validConfigs,
    rejectedCalls' = rejectedCalls + 1,
    unsafeAlloc' = if (rejectedCalls < 0) true else unsafeAlloc,
    lastAction' = "rejectUnknownDtypeOrBadKv",
  }

  action step = any {
    nondet ns = oneOf(Set(2, 3, 6))
    nondet ng = oneOf(Set(0, 1, 2))
    nondet dc = oneOf(Set(2, 4))
    buildValidHybridSlab(ns, ng, dc, 68608, 4096),
    rejectInvalidScheduleOrConv,
    rejectUnknownDtypeOrBadKv,
  }

  val invAll =
    not(unsafeAlloc) and
    ssmLayers >= 1 and
    gqaLayers >= 0 and
    convKernel >= 2 and
    snapshotBytes > 0 and
    snapshotBytes % ALIGN_BYTES == 0 and
    slabBytes >= 0 and
    slabBytes % ALIGN_BYTES == 0 and
    validConfigs >= 0 and
    rejectedCalls >= 0
}
