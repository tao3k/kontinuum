// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerWireRouteContractSafety {
  requirement def ServerWireRouteContractSafetyReq {
    doc /* Sealed canonical OpenAI HTTP route and envelope contract enforces
           O(1) 5-route admission, zero-alloc exact decimal query parsing,
           fail-closed single-segment path traversal confinement, and strict
           generate-request payload validation. */
  }
  part def ServerWireRouteContract {
    attribute sourceModule = "server/wire/route-contract.ss";
    attribute quintSpec = "dev/proofs/quint/server_wire_route_contract_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/StructuralDecisionPanel.lean";
    attribute admittedRouteCount = 5;
  }
}
