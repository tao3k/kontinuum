// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ProfilesConfigTypesAndDomainSafety {
  requirement <'REQ-PROFILES-CONFIG-TYPES-DOMAIN-01'> ProfilesConfigTypesAndDomainSafety {
    doc /* profiles/config/types.ss classifies domain kinds in O(1) via +config-domain-kind-set+, rejects self-aliases, aliases targeting retired slots, invalid schema versions, and unnamed concrete aliases or tombstones at construction and type-check boundaries. */
  }
}
