// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `profiles/inference/runtime-core.ss`:
// Band-5 monotonic governance floor, Audit0ULP -> FP32 SSM latching,
// spine SSM slot cap bounded by `max(0, poolSlots - reservedActive)`,
// SRAM dispatch custody, and non-negative monotonic generation.

module inference_runtime_core_config_and_kv_safety_spec {
  var generation: int
  var poolSlots: int
  var reservedActive: int
  var spineCap: int
  var requirePoo: bool
  var requireAudit0Ulp: bool
  var ssmStateF32: bool
  var unsafeObserved: bool

  action init = all {
    generation' = 1,
    poolSlots' = 16,
    reservedActive' = 4,
    spineCap' = 12,
    requirePoo' = true,
    requireAudit0Ulp' = false,
    ssmStateF32' = false,
    unsafeObserved' = false,
  }

  action composeStep(nextPool: int, nextRes: int, req0UlpPatch: bool, reqSsmF32: bool): bool = all {
    generation < 16,
    nextPool >= 0,
    nextPool <= 64,
    nextRes >= 1,
    nextRes <= 16,
    val nextGen = generation + 1
    val next0Ulp = requireAudit0Ulp or req0UlpPatch
    val nextF32 = if (next0Ulp) true else reqSsmF32
    val nextCap = if (nextPool <= nextRes) 0 else nextPool - nextRes
    all {
      generation' = nextGen,
      poolSlots' = nextPool,
      reservedActive' = nextRes,
      spineCap' = nextCap,
      requirePoo' = requirePoo,
      requireAudit0Ulp' = next0Ulp,
      ssmStateF32' = nextF32,
      unsafeObserved' = if (not(requirePoo) or nextCap > nextPool or (nextPool >= nextRes and nextCap > nextPool - nextRes) or (next0Ulp and not(nextF32))) true else unsafeObserved,
    }
  }

  action step = {
    nondet nextPool = oneOf(Set(0, 4, 12, 32, 64))
    nondet nextRes = oneOf(Set(1, 4, 8, 16))
    nondet req0UlpPatch = oneOf(Set(false, true))
    nondet reqSsmF32 = oneOf(Set(false, true))
    composeStep(nextPool, nextRes, req0UlpPatch, reqSsmF32)
  }

  val invPooFloor = requirePoo
  val invGenPos = generation >= 1
  val invAuditForcesF32 = (not(requireAudit0Ulp) or ssmStateF32)
  val invSpineCapBounded = spineCap >= 0 and spineCap <= poolSlots and (poolSlots < reservedActive or spineCap <= poolSlots - reservedActive)
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invPooFloor and invGenPos and invAuditForcesF32 and invSpineCapBounded and invNoUnsafe
}
