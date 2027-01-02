// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KernelSubstrateTypesAndTelemetrySafety {
  requirement <'REQ-KERNEL-SUBSTRATE-TYPES-01'> SubstrateTypesAndTelemetrySafety {
    doc /* kernel/substrate/types.ss enforces closed 6-backend symbol validation and single-pass zero-allocation bitmask alist validators for benchmark metrics, hardware topology (power-of-two cacheline, core-count consistency), and arena COW stats (peak >= live, positive bytes when blocks > 0). */
  }
}
