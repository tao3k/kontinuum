// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CompilerContractDecoderTypesSafety {
  requirement <'REQ-COMPILER-CONTRACT-DECODER-TYPES-01'> ContractDecoderTypesSafety {
    doc /* compiler/contract-decoder/types.ss enforces closed decode-report modes via a load-time immutable O(1) eq-hash set, token conservation (tokens-wasted <= tokens-generated), acceptance coherence with PlanBudgetContract, and single-pass zero-alloc O(N) rollback benchmark alist validation across all four benchmark contracts. */
  }
}
