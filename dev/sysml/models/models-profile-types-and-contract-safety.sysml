// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ModelsProfileTypesAndContractSafety {
  private import ScalarValues::*;

  part def ModelProfileTypeContract {
    attribute profileIdLen : Integer;
    attribute bindingCount : Integer;
    attribute ffnCode : Integer;
    attribute backendCode : Integer;
    attribute regimeCode : Integer;
    attribute patternsSafe : Boolean;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-MOD-PROF-01'> ModelsProfileTypesAndContract {
    doc /* ModelProfileContract and sealed POO scope types enforce non-empty
           profile-id symbols, closed FFN/backend/regime enumerations, safe
           non-empty bounded weight-binding entries without path-traversal or
           control-character smuggling, and eagerly forced POO contracts. */
  }
}
