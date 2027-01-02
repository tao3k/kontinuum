// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdProtocolsTypesAndEpochSafety {
  requirement <'REQ-STD-PROTOCOLS-TYPES-01'> ProtocolsTypesAndEpochSafety {
    doc /* std/protocols/types.ss enforces fail-closed EpistemicStageHandleType interface checks without arbitrary struct bypass, zero-allocation O(1) read-only clos-current-epoch queries, monotonic lock-free clos-bump-epoch!, and eager force-object realization. */
  }
}
