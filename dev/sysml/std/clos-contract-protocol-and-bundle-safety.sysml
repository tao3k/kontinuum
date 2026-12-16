// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ClosContractProtocolAndBundleSafety {
  private import ScalarValues::*;

  requirement def FailClosedMethodCombinationAndLensReq {
    doc /* CLOS-MOP contract-and and epistemic-lifecycle fail closed on guard rejection, while functional slot-lens derivation and causal-cone tracking validate POO targets, non-empty symbol keys, and proper lists. */
  }

  requirement def IdempotentBundleActivationReq {
    doc /* activate-contract-bundle-once! rejects empty bundle IDs or false bindings and activates each distinct bundle at most once under concurrent 8-thread contention via atomic CLH completion gating. */
  }

  part def ClosContractProtocolsModule {
    attribute sourcePath : String = "std/contracts/protocols.ss";
    attribute mopProtocolVersion : Integer = 1;
  }
}
