// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ProfilesInferenceModelSpecContractsSafety {
  requirement <'REQ-PROFILES-MODEL-SPEC-CONTRACTS-01'> ModelSpecContractsSafety {
    doc /* profiles/inference/model-spec-contracts.ss couples ModelFamilySpecContract, SpecPolicyContract, and WeightBindingEntryContract with load-time immutable O(1) eq-hash domain sets, zero-alloc cross-field GQA/MoE/SSM/QSA and speculation-window validators, and a single-pass O(N) duplicate-rejecting weight-binding indexer. */
  }
}
