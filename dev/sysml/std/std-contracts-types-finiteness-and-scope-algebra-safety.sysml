// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdContractsTypesFinitenessAndScopeAlgebraSafety {
  requirement def R_StdContractsTypesFinitenessAndScopeSafety {
    doc /* std/contracts/types.ss must reject NaN and infinite reals in
           PositiveReal/NonNegativeReal/UnitIntervalReal, enforce non-empty
           symbols in make-feature-scope-contract, preserve Record/.mix
           algebraic subtyping, and eagerly force all POO contract types. */
  }
  part def FoundationalYuanxuContractTypes {
    attribute modulePath = "std/contracts/types.ss";
    attribute proofFile = "dev/proofs/lean/CowDramDedupTiering.lean";
    attribute quintSpec = "dev/proofs/quint/std_contracts_types_finiteness_and_scope_algebra_safety_spec.qnt";
  }
}
