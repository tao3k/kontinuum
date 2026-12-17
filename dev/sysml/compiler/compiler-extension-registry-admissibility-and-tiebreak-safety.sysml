// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CompilerExtensionRegistryAdmissibilityAndTiebreakSafety {
  requirement def R_ExtensionRegistryAdmissibilityAndUniqueIdSafety {
    doc /* compiler/extension-registry/objects.ss must validate manifest and regime
           domains fail-closed, reject duplicate ext-id collisions, enforce Quint
           and 0-ULP determinism admissibility, and tie-break equal costs by ext-id. */
  }
  part def CompilerExtensionRegistryAdmissibilityGate {
    attribute modulePath = "compiler/extension-registry/objects.ss";
    attribute proofFile = "dev/proofs/lean/EmmuCartridgeSafety.lean";
    attribute quintSpec = "dev/proofs/quint/compiler_extension_registry_admissibility_and_tiebreak_safety_spec.qnt";
  }
}
