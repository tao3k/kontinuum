// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GrammarCatalogConfigDomainSafety {
  private import ScalarValues::*;

  requirement def CanonicalGrammarIdAndBoundsReq {
    doc /* GrammarCatalog enforces traversal-free canonical profile-id and active grammar IDs (unique, <= 64, default included) plus bounded LR states [16, 4096], productions [8, 2048], compile ms [1, 50], min-seen [2, 64], and step us [1, 50]. */
  }

  requirement def PromotionFirewallAndZeroIpcReq {
    doc /* SpecComplete R1-hard promotion firewall, BPE roundtrip exactness, immutable turn snapshot pinning, and zero-hot-path-IPC invariants must remain strictly true. */
  }

  part def GrammarCatalogModule {
    attribute sourcePath : String = "profiles/config/grammar-catalog.ss";
    attribute maxLrStates : Integer = 4096;
    attribute maxProductions : Integer = 2048;
  }
}
