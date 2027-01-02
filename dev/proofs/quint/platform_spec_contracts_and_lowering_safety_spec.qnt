// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `profiles/platforms/platform-spec-contracts.ss`:
// Shared Plane-1 hardware, dispatch-rule, staged-spec, kernel-profile, and
// concurrency lowering safety: non-inverted batch/dim bounds, SSM ring <= pool,
// SRAM ceiling enforcement, Audit0ULP flag integrity, and DFA batch ordering.

module platform_spec_contracts_and_lowering_safety_spec {
  var maxSramBytes: int
  var ruleSramBytes: int
  var ssmPoolMib: int
  var ssmRingMib: int
  var minBatchColdDfa: int
  var minBatchWarmDfa: int
  var auditRuleSafe: bool
  var unsafeObserved: bool

  action init = all {
    maxSramBytes' = 32768,
    ruleSramBytes' = 4096,
    ssmPoolMib' = 4096,
    ssmRingMib' = 512,
    minBatchColdDfa' = 4,
    minBatchWarmDfa' = 64,
    auditRuleSafe' = true,
    unsafeObserved' = false,
  }

  action lowerPlatformStep(sramCap: int, ruleSram: int, poolMib: int, ringMib: int, coldDfa: int, warmDfa: int): bool = all {
    sramCap > 0,
    ruleSram >= 0,
    ruleSram <= sramCap,
    poolMib >= 0,
    ringMib >= 0,
    ringMib <= poolMib,
    coldDfa >= 1,
    warmDfa >= coldDfa,
    all {
      maxSramBytes' = sramCap,
      ruleSramBytes' = ruleSram,
      ssmPoolMib' = poolMib,
      ssmRingMib' = ringMib,
      minBatchColdDfa' = coldDfa,
      minBatchWarmDfa' = warmDfa,
      auditRuleSafe' = true,
      unsafeObserved' = if (sramCap <= 0 or ruleSram < 0 or ruleSram > sramCap or ringMib > poolMib or coldDfa > warmDfa or not(auditRuleSafe)) true else unsafeObserved,
    }
  }

  action step = {
    nondet sramCap = oneOf(Set(32768, 49152))
    nondet ruleSram = oneOf(Set(0, 4096, 16384, 32768))
    nondet poolMib = oneOf(Set(3072, 4096))
    nondet ringMib = oneOf(Set(512, 1024))
    nondet coldDfa = oneOf(Set(4, 8))
    nondet warmDfa = oneOf(Set(64, 128))
    lowerPlatformStep(sramCap, ruleSram, poolMib, ringMib, coldDfa, warmDfa)
  }

  val invSramCap = maxSramBytes > 0 and ruleSramBytes >= 0 and ruleSramBytes <= maxSramBytes
  val invSsmBudget = ssmPoolMib >= 0 and ssmRingMib >= 0 and ssmRingMib <= ssmPoolMib
  val invDfaOrder = minBatchColdDfa >= 1 and minBatchColdDfa <= minBatchWarmDfa
  val invAuditSafe = auditRuleSafe
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invSramCap and invSsmBudget and invDfaOrder and invAuditSafe and invNoUnsafe
}
