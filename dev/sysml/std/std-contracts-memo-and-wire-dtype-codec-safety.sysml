// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdContractsMemoAndWireDtypeCodecSafety {
  requirement <'REQ-STD-CONTRACTS-OBJECTS-01'> ContractsMemoAndWireDtypeCodecSafety {
    doc /* std/contracts/objects.ss enforces private-sentinel falsy caching in SpinlockMemoizedMixin, bijective O(1) LUT/hash GGML wire-dtype codec with strict fail-closed entrypoints, and positive O(1)-cached quant block geometry. */
  }
}
