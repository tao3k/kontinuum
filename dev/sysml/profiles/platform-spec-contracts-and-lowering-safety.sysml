// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package PlatformSpecContractsAndLoweringSafety {
  private import ScalarValues::*;

  part def PlatformSpecLoweringContract {
    attribute maxSramBytes : Integer;
    attribute ruleSramBytes : Integer;
    attribute ssmPoolMib : Integer;
    attribute ssmRingMib : Integer;
    attribute minBatchColdDfa : Integer;
    attribute minBatchWarmDfa : Integer;
    attribute auditRuleSafe : Boolean;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-PLAT-LOWER-01'> PlatformSpecContractsAndLowering {
    doc /* Shared Plane-1 platform contracts and lowering helpers enforce
           positive SRAM/RAM/worker budgets, ssm-ring <= ssm-pool, rule SRAM
           ceilings, non-inverted batch/dim/DFA ranges, staged dim alignment,
           and mandatory audit-zero-ulp-ok=#t for audit regime dispatch rules. */
  }
}
