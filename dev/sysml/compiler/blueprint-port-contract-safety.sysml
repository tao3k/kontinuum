// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package BlueprintPortContractSafety {
  private import ScalarValues::*;

  part def LoweredDagPortContractVerifier {
    attribute zeroSilentCrossTierCopies : Boolean = true;
    attribute zeroDanglingDependencies : Boolean = true;
    attribute linearDpsDispatchConservation : Boolean = true;
  }

  requirement def StrictPortResidencyAndDispatchAccounting {
    doc /* Every lowered DAG node receives deterministic residency tier and
           linear-DPS or COW-state ownership; duplicate node IDs, self or
           dangling dependencies, negative saved dispatches, and silent
           cross-tier edges fail closed. */
  }
}
