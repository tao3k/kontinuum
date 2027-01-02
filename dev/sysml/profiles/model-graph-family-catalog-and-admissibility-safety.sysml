// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ModelGraphFamilyCatalogAndAdmissibilitySafety {
  private import ScalarValues::*;

  part def ModelGraphFamilyContractPart {
    attribute archIdLen : Integer;
    attribute registeredCount : Integer;
    attribute scopedDepth : Integer;
    attribute protoAdmissible : Boolean;
  }

  requirement def <R1> CanonicalArchIdentifierGuard {
    doc /* Reject empty, unspecified, traversal, or non-canonical arch identifiers preventing invisible ghost registrations. */
  }

  requirement def <R2> AdmissibleModelProtoGate {
    doc /* Gate every dynamic and scoped family capability registration on model-graph-contract-admissible? and valid non-empty provider IDs. */
  }

  part modelGraphFamilyCatalog : ModelGraphFamilyContractPart {
    attribute :>> archIdLen = 6;
    attribute :>> registeredCount = 0;
    attribute :>> scopedDepth = 0;
    attribute :>> protoAdmissible = true;
  }
}
