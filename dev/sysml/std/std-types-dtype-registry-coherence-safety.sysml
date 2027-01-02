// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdTypesDtypeRegistryCoherenceSafety {
  requirement <'REQ-STD-TYPES-OBJECTS-01'> DtypeRegistryCoherenceSafety {
    doc /* std/types/objects.ss enforces atomic 3-table registry coherence (protos, specs, by-wire-id), positive block geometry validation, wire-ID collision rejection, CLOS-MOP cold-start pre-warming, and O(1) open-recursive DTypeRegistry. lookup without linear scans or stale snapshots. */
  }
}
