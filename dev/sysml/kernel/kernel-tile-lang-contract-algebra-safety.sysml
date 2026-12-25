// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KernelTileLangContractAlgebraSafety {
  requirement <'REQ-KERNEL-TILE-LANG-CONTRACT-ALGEBRA-01'> TileLangContractAlgebraSafety {
    doc /* kernel/tile-lang/contract.ss backs TileOperatorSymbol, TileFamilySymbol, BatchCoverageModeSymbol, and RecurrentCommitPolicySymbol with load-time O(1) eq? sets, guards compute-tile-sram-bytes and compute-live-mma-accumulators against negative SRAM and division-by-zero, enforces algebraic coherence in make-checked-algebraic-tile-descriptor, and eagerly forces all POO contract types. */
  }
}
