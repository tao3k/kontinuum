// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package TileDescriptorCatalogRangeAndIndexSafety {
  requirement <'REQ-KERNEL-TILE-CATALOG-01'> TileDescriptorCatalogRangeAndIndexSafety {
    doc /* kernel/tile-schedule/tile-descriptor-catalog.ss elides empty inverted batch windows, enforces strictly increasing batch specs, positive tile geometry with stripe-n <= tile-n, pack-free Q4 GPU compute ops, and O(1) PSO and (op-kind, weight-dtype) catalog indexes. */
  }
}
