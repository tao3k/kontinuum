// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeConfigGuardSafety {
  requirement def ConfigGuardReq {
    doc /* Single-authority configuration path confinement, O(N) lexical cleanup,
         * zero-alloc directory prefix containment, atomic rename persistence,
         * cold-slot immutability, bounded trial metrics, and eager POO sealing. */
  }
  part def ConfigGuardComponent {
    attribute sourcePath = "runtime/config/config-guard.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_config_guard_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/WarmWorkspaceDaemonFastAttachAndCompleteHttpQuerySegmentHardeningSafety.lean";
    attribute maxJitter  = 100;
  }
}
