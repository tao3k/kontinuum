// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeConfigDynamicConfigCoupledSafety {
  requirement def DynamicConfigCoupledReq {
    doc /* Cross-domain coupled dynamic config obligations (A..G), canonical
         * SHA-256 bundle digest invariance, single-pass atomic snapshot export,
         * and eager POO contract sealing. */
  }
  part def DynamicConfigCoupledComponent {
    attribute sourcePath = "runtime/config/dynamic-config-coupled.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_config_dynamic_config_coupled_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/RootBuildUnificationSoleCodecAndSecurityAuditClosureSafety.lean";
    attribute denseVsyncCeiling = 12000;
  }
}
