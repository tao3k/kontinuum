// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package TileCrucibleCatalogPersistenceAndRecoverySafety {
  private import ScalarValues::*;

  part def CatalogPersistenceBundleContract {
    attribute epochCount : Integer;
    attribute uniqueOps : Integer;
    attribute bundleSealed : Boolean;
    attribute pathSafe : Boolean;
    attribute tornReads : Integer;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-CAT-PERSIST-01'> TileCrucibleCatalogPersistenceAndRecovery {
    doc /* Crystallized operator catalog persistence enforces single-segment
           path safety, FNV-64 manifest and module seals including epoch and
           file bindings, unique content keys, cold-boot machine parity, and
           zero-tear quiescent hot recovery. */
  }
}
