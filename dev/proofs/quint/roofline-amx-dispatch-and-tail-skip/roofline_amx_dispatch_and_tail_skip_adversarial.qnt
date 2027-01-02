// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutant Regression Suite for `roofline_amx_dispatch_and_tail_skip.qnt` (Stage XVIII-1).

module roofline_amx_dispatch_and_tail_skip_adversarial {
  import roofline_amx_dispatch_and_tail_skip.* from "./roofline_amx_dispatch_and_tail_skip"

  // Mutant 1: Reintroduce the B=9..24 KDT fallback hole (slot=0 at B=10)
  action mutantKdtHoleB10 = all {
    lastSlotId' = 0,
    lastSramBytes' = 0,
    require0ulp' = false,
    kdtHoleObserved' = true,
    auditDowngradeObserved' = auditDowngradeObserved,
    tailRowReadObserved' = tailRowReadObserved,
    windowOverflowObserved' = windowOverflowObserved,
    coldDraftEscalated' = coldDraftEscalated,
  }

  // Mutant 2: Admit FastCommodity slot 137 under Audit0ULP custody
  action mutantAuditDowngrade = all {
    require0ulp' = true,
    lastSlotId' = 137,
    lastSramBytes' = 12288,
    kdtHoleObserved' = kdtHoleObserved,
    auditDowngradeObserved' = true,
    tailRowReadObserved' = tailRowReadObserved,
    windowOverflowObserved' = windowOverflowObserved,
    coldDraftEscalated' = coldDraftEscalated,
  }

  // Mutant 3: Exceed Apple Silicon 32 KiB TG SRAM cap
  action mutantSramOverflow = all {
    lastSlotId' = 138,
    lastSramBytes' = 36864,
    require0ulp' = false,
    kdtHoleObserved' = kdtHoleObserved,
    auditDowngradeObserved' = auditDowngradeObserved,
    tailRowReadObserved' = tailRowReadObserved,
    windowOverflowObserved' = windowOverflowObserved,
    coldDraftEscalated' = coldDraftEscalated,
  }

  // Mutant 4: Rewind reads the uncaptured tail row under ring_capture=2
  action mutantTailRowDereference = all {
    lastSlotId' = lastSlotId,
    lastSramBytes' = lastSramBytes,
    require0ulp' = require0ulp,
    kdtHoleObserved' = kdtHoleObserved,
    auditDowngradeObserved' = auditDowngradeObserved,
    tailRowReadObserved' = true,
    windowOverflowObserved' = windowOverflowObserved,
    coldDraftEscalated' = coldDraftEscalated,
  }

  // Mutant 5: Escalate cold T=1 draft window beyond baseW
  action mutantColdDraftEscalation = all {
    lastSlotId' = lastSlotId,
    lastSramBytes' = lastSramBytes,
    require0ulp' = require0ulp,
    kdtHoleObserved' = kdtHoleObserved,
    auditDowngradeObserved' = auditDowngradeObserved,
    tailRowReadObserved' = tailRowReadObserved,
    windowOverflowObserved' = windowOverflowObserved,
    coldDraftEscalated' = true,
  }

  run mutantKdtHoleB10Test =
    init.then(mutantKdtHoleB10).expect(not(invAll))

  run mutantAuditDowngradeTest =
    init.then(mutantAuditDowngrade).expect(not(invAll))

  run mutantSramOverflowTest =
    init.then(mutantSramOverflow).expect(not(invAll))

  run mutantTailRowDereferenceTest =
    init.then(dispatchFastPtq1(16)).then(mutantTailRowDereference).expect(not(invAll))

  run mutantColdDraftEscalationTest =
    init.then(dispatchFastPtq1(16)).then(mutantColdDraftEscalation).expect(not(invAll))
}
