// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KernelTileLangTypesSafety {
  requirement <'REQ-KERNEL-TILE-LANG-TYPES-01'> TileLangTypesSafety {
    doc /* kernel/tile-lang/types.ss enforces closed authorized TileLowering backend IDs via a load-time immutable O(1) hash set and power-of-two warp-size/warp-mask alignment, plus zero-alloc O(1) fixnum conservation validators across all six tile geometry POO types (stride, active-threads, MMA grid partition, zero-SRAM register-stream, online-attention register ceiling <= 32, and chunk-recurrent lane register bounds). */
  }
}
