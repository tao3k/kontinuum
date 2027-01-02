// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package QuiescentCatalogCapabilityContractAndDispatchSafety {
  private import ScalarValues::*;

  part def QuiescentCatalogCapContract {
    attribute outcomeCode : Integer;
    attribute admitted : Boolean;
    attribute toolBit : Integer;
    attribute jitterPct : Integer;
    attribute weightsId : Integer;
    attribute kvTokens : Integer;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-STD-QCAP-01'> QuiescentCatalogCapabilityContractAndDispatch {
    doc /* Tier-1 QuiescentCatalogCap enforces non-empty non-unregistered provider
           IDs, procedure-checked 10-handler constructors, slice-typed registry and
           scoped overrides, receipt admitted/outcome polarity consistency, and
           fail-closed domain guards on tool-bit, jitter-pct, weights-id, and kv-tokens. */
  }
}
