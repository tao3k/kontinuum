// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CompilerAbiCAuditSafety {
  requirement def CompilerAbiCAuditSafetyReq {
    doc /* Unified C11/MSL/CUDA CST static verifier enforces strict unsigned
           buffer slot uniqueness, static SRAM accounting, Audit0ULP fast-math
           and FP16 accumulator rejection, and bounded CAKE hardware resource
           compliance analysis. */
  }
  part def CAbiStaticAudit {
    attribute sourceModule = "compiler/abi/c/audit.ss";
    attribute quintSpec = "dev/proofs/quint/compiler_abi_c_audit_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/ModelSpecDecoupling.lean";
    attribute fp16TypeCount = 12;
  }
}
