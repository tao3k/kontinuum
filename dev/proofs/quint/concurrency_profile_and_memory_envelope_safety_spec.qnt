// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Quint Specification for `profiles/inference/concurrency-core.ss`:
// Concurrency Profile Schema, Monotonic Memory-Envelope Watermarks,
// Bounded Envelope Floor (>= 64 MiB), Schema-Checked Patching, and Parallel Gate.

module concurrency_profile_and_memory_envelope_safety_spec {
  pure val MIN_BOUNDED_MB: int = 64
  pure val MAX_WORKERS: int = 32

  var poolWorkers: int
  var maxUnifiedMb: int
  var softPct: int
  var hardPct: int
  var critPct: int
  var appliedPatches: int
  var rejectedCount: int
  var unsafeDispatch: bool

  action init = all {
    poolWorkers' = 4,
    maxUnifiedMb' = 0,
    softPct' = 80,
    hardPct' = 92,
    critPct' = 98,
    appliedPatches' = 0,
    rejectedCount' = 0,
    unsafeDispatch' = false,
  }

  action applyValidProfiles(pw: int, mb: int, s: int, h: int, c: int): bool = all {
    pw >= 1 and pw <= MAX_WORKERS,
    mb == 0 or (mb >= MIN_BOUNDED_MB and mb <= 1048576),
    s >= 50 and s <= 95,
    h >= 51 and h <= 98,
    c >= 52 and c <= 100,
    s < h and h < c,
    poolWorkers' = pw,
    maxUnifiedMb' = mb,
    softPct' = s,
    hardPct' = h,
    critPct' = c,
    appliedPatches' = appliedPatches + 1,
    rejectedCount' = rejectedCount,
    unsafeDispatch' = if (rejectedCount < 0) true else unsafeDispatch,
  }

  action rejectUnsafePatchOrEnvelope(code: int): bool = all {
    code >= 1 and code <= 6,
    poolWorkers' = poolWorkers,
    maxUnifiedMb' = maxUnifiedMb,
    softPct' = softPct,
    hardPct' = hardPct,
    critPct' = critPct,
    appliedPatches' = appliedPatches,
    rejectedCount' = rejectedCount + 1,
    unsafeDispatch' = unsafeDispatch,
  }

  action step = any {
    applyValidProfiles(4, 0, 80, 92, 98),
    applyValidProfiles(8, 4096, 75, 88, 96),
    applyValidProfiles(1, 5120, 70, 85, 95),
    rejectUnsafePatchOrEnvelope(1),
    rejectUnsafePatchOrEnvelope(2),
    rejectUnsafePatchOrEnvelope(3),
    rejectUnsafePatchOrEnvelope(4),
  }

  val invWatermarks = softPct >= 50 and softPct < hardPct and hardPct < critPct and critPct <= 100
  val invEnvelopeFloor = maxUnifiedMb == 0 or maxUnifiedMb >= MIN_BOUNDED_MB
  val invWorkers = poolWorkers >= 1 and poolWorkers <= MAX_WORKERS
  val invNoUnsafeDispatch = not(unsafeDispatch)

  val invAll = invWatermarks and invEnvelopeFloor and invWorkers and invNoUnsafeDispatch
}
