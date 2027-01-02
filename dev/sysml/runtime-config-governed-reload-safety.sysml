// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeConfigGovernedReloadSafety {
  requirement def GovernedReloadReq {
    doc /* Single-authority runtime config governance enforcing cold-slot lock,
         * monotonic generation promotion, zero torn reads, and eager POO sealing. */
  }
  part def GovernedReloadComponent {
    attribute sourcePath = "runtime/config/governed-reload.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_config_governed_reload_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/RouterSecurityAndFederatedSnapshotOverlaysSafety.lean";
    attribute maxGen     = 6;
  }
}
