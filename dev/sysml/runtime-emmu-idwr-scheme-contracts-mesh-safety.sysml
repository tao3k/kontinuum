// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuIdwrSchemeContractsMeshSafety {
  requirement def IdwrContractsMeshReq {
    doc /* Pure-Scheme 37-predicate IDWR governance mesh with O(1) LUT dispatch,
         * fail-closed non-u32vector/short-vector rejection, and eager POO sealing. */
  }
  part def IdwrSchemeContractsMeshComponent {
    attribute sourcePath = "runtime/emmu-kv/idwr-scheme-contracts-mesh.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_emmu_idwr_scheme_contracts_mesh_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/ArenaEmmuSimdIdwrExcisionSafety.lean";
    attribute contractCount = 37;
  }
}
