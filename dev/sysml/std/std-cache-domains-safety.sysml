// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdCacheDomainsSafety {
  requirement def CacheDomainsPreInternAndConfigSafety {
    doc /* std/cache/domains.ss enforces eager concrete domain prototype sealing,
         * zero-alloc single-pass metric prefix validation, pre-interned 7-symbol
         * metric vectors eliminating per-poll string/symbol allocations, and
         * fail-closed cache domain configuration invariants. */
  }

  part def BoundedCacheStoreBase {
    attribute sourcePath : String = "std/cache/domains.ss";
    attribute leanProof  : String = "dev/proofs/lean/PolicyPanel.lean";
    attribute quintSpec  : String = "dev/proofs/quint/std_cache_domains_safety_spec.qnt";
  }
}
