// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdContractsDecisionHeadDeviceCapSafety {
  requirement def DecisionHeadDeviceCapabilitySafety {
    doc /* std/contracts/decision-head-device-capability.ss enforces eager
         * concrete CLOS-MOP capability prototype sealing for multicore safety,
         * O(1) op-arity LUT introspection, fail-closed unregistered predicate
         * and imperative dispatch guards, and strict argument validation. */
  }

  part def DecisionHeadDeviceCapabilities {
    attribute sourcePath : String = "std/contracts/decision-head-device-capability.ss";
    attribute leanProof  : String = "dev/proofs/lean/SingleHostBarrierAndBatchGraftSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/std_contracts_decision_head_device_cap_safety_spec.qnt";
  }
}
