// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package AscentSchedulerPlasSlaAdmission {
  private import ScalarValues::*;

  requirement def AntiStarvationAgingDominanceReq {
    doc /* `compiler/ascent-scheduler/admission.ss` MUST strictly prioritize
         * candidates whose wait exceeds the aging floor (`now - enqueue >= aging-ms`)
         * in monotonic `enqueue-seq` order ahead of all non-aged work. */
  }

  requirement def DeterministicPlasSlaTotalOrderReq {
    doc /* Non-aged candidates MUST follow a strict deterministic total order:
         * urgent SLA slack, explicit priority boost, shortest non-negative PLAS
         * effective service, warm prefix locality, and monotonic `enqueue-seq`. */
  }

  part def AscentAdmissionAuthority {
    attribute tier : String = "tier-1-compiler-ascent-scheduler";
    attribute sourceModule : String = "compiler/ascent-scheduler/admission.ss";
    attribute zeroStarvationViolations : Boolean = true;
    attribute zeroOrderViolations : Boolean = true;
  }

  part ascentAdmissionAuthority : AscentAdmissionAuthority;
  requirement antiStarvationAgingDominanceReq : AntiStarvationAgingDominanceReq;
  requirement deterministicPlasSlaTotalOrderReq : DeterministicPlasSlaTotalOrderReq;

  satisfy antiStarvationAgingDominanceReq by ascentAdmissionAuthority;
  satisfy deterministicPlasSlaTotalOrderReq by ascentAdmissionAuthority;
}
