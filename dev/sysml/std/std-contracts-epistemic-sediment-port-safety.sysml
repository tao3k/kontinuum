// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdContractsEpistemicSedimentPortSafety {
  requirement <'REQ-STD-EPISTEMIC-SEDIMENT-PORT-01'> EpistemicSedimentPortSafety {
    doc /* std/contracts/epistemic-sediment-port-capability.ss eliminates scoped #f global-box leakage via a unique private sentinel, replaces per-call C4 prototype-instance? walks on active-* hot paths with O(1) zero-alloc eq? sentinel checks, enforces non-empty non-reserved port IDs and CLOS contract-and admissibility on scoped overrides, and provides wait-free atomic CAS registration. */
  }
}
