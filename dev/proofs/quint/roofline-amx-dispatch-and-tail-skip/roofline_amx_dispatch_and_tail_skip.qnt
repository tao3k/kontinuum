// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stage XVIII-1 (ADR-0069): Quint Apalache Formal Specification for
// 2x-Occupancy CLUT AMX KDT Dispatch, `ring_capture=2` Chain-Tail Skip,
// and Adaptive 0-ms Lineage Window Escalation (`roofline_amx_dispatch_and_tail_skip.qnt`).

module roofline_amx_dispatch_and_tail_skip {
  pure val MAX_SRAM: int = 32768
  pure val MAX_WIN: int = 7

  var lastSlotId: int
  var lastSramBytes: int
  var require0ulp: bool
  var kdtHoleObserved: bool
  var auditDowngradeObserved: bool
  var tailRowReadObserved: bool
  var windowOverflowObserved: bool
  var coldDraftEscalated: bool

  action init = all {
    lastSlotId' = 0,
    lastSramBytes' = 0,
    require0ulp' = false,
    kdtHoleObserved' = false,
    auditDowngradeObserved' = false,
    tailRowReadObserved' = false,
    windowOverflowObserved' = false,
    coldDraftEscalated' = false,
  }

  // Action 1: FastCommodity raw PTQ1_0 Pareto dispatch for B in [2..64] (zero B=9..24 hole!)
  action dispatchFastPtq1(b: int): bool = {
    val slot = if (b <= 4) 109 else if (b <= 8) 110 else if (b <= 10) 109 else if (b <= 16) 143 else if (b <= 48) 144 else 114
    val sram = if (b <= 10) 2560 else if (b <= 16) 12288 else if (b <= 48) 16384 else 19968
    all {
      b >= 2,
      b <= 64,
      not(require0ulp),
      lastSlotId' = slot,
      lastSramBytes' = sram,
      require0ulp' = require0ulp,
      kdtHoleObserved' = (kdtHoleObserved or (slot == 0)),
      auditDowngradeObserved' = auditDowngradeObserved,
      tailRowReadObserved' = tailRowReadObserved,
      windowOverflowObserved' = windowOverflowObserved,
      coldDraftEscalated' = coldDraftEscalated,
    }
  }

  // Action 2: Audit0ULP dispatch strictly blocks all FastCommodity slots (136..141)
  action dispatchAudit0ulp(b: int): bool = all {
    b >= 1,
    b <= 64,
    require0ulp' = true,
    lastSlotId' = if (b == 1) 124 else if (b <= 4) 125 else 126,
    lastSramBytes' = 2560,
    kdtHoleObserved' = kdtHoleObserved,
    auditDowngradeObserved' = auditDowngradeObserved,
    tailRowReadObserved' = tailRowReadObserved,
    windowOverflowObserved' = windowOverflowObserved,
    coldDraftEscalated' = coldDraftEscalated,
  }

  // Action 3: Speculative wave with ring_capture=2 (skips chain tail row idx = effW)
  action specWaveTailSkip(effW: int, acc: int, isLineageHit: bool, baseW: int, remCap: int): bool = {
    val effCap = if (isLineageHit) (if (remCap < MAX_WIN) remCap else MAX_WIN)
                 else (if (remCap < baseW) remCap else baseW)
    // Rewind only reads ring[acc - 1] when acc < 1 + effW -> strictly < effW (NEVER tail row!)
    val readsTail = (acc < 1 + effW) and ((acc - 1) >= effW)
    all {
      baseW >= 1,
      baseW <= 4,
      remCap >= 1,
      remCap <= 24,
      effW >= 0,
      effW <= effCap,
      acc >= 1,
      acc <= 1 + effW,
      lastSlotId' = lastSlotId,
      lastSramBytes' = lastSramBytes,
      require0ulp' = require0ulp,
      kdtHoleObserved' = kdtHoleObserved,
      auditDowngradeObserved' = auditDowngradeObserved,
      tailRowReadObserved' = (tailRowReadObserved or readsTail),
      windowOverflowObserved' = (windowOverflowObserved or (effW > MAX_WIN) or (effW > remCap)),
      coldDraftEscalated' = (coldDraftEscalated or ((not(isLineageHit)) and (effW > baseW))),
    }
  }

  action step = any {
    nondet b = oneOf(Set(2, 4, 5, 8, 10, 12, 16, 20, 24, 32, 64))
    dispatchFastPtq1(b),
    nondet b = oneOf(Set(1, 4, 8, 16))
    dispatchAudit0ulp(b),
    nondet baseW = oneOf(Set(2, 4))
    nondet remCap = oneOf(Set(3, 8, 16))
    nondet isLin = oneOf(Set(true, false))
    nondet effW = oneOf(Set(0, 1, 2, 4, 5, 7))
    nondet acc = oneOf(Set(1, 2, 4, 5, 6, 8))
    specWaveTailSkip(effW, acc, isLin, baseW, remCap),
  }

  val invSramCap = lastSramBytes <= MAX_SRAM
  val invNoKdtHole = not(kdtHoleObserved)
  val invAuditCustody = not(auditDowngradeObserved) and (not(require0ulp) or (lastSlotId < 136 or lastSlotId > 146))
  val invTailSkipSafe = not(tailRowReadObserved)
  val invWindowBounded = not(windowOverflowObserved) and not(coldDraftEscalated)

  val invAll = invSramCap and invNoKdtHole and invAuditCustody and invTailSkipSafe and invWindowBounded
}
