// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CompilerAbiCAstSafety {
  requirement def CompilerAbiCAstSafetyReq {
    doc /* Unified C11/Metal MSL/CUDA CST lowerer enforces O(1) immutable LUT dispatch,
           linear-time statement flattening and macro joining, and fail-closed validation
           of finite floats, unsigned literals, binary arity, positive array/unroll bounds,
           and closed barrier scopes. */
  }
  part def CompilerAbiCAst {
    attribute sourceModule = "compiler/abi/c-ast.ss";
    attribute quintSpec = "dev/proofs/quint/compiler_abi_c_ast_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/DecoupledDecisionStreamSafety.lean";
    attribute lutCount = 5;
  }
}
