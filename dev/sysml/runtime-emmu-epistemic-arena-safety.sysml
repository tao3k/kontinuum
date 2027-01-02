// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuEpistemicArenaSafety {
  requirement def EpistemicArenaReq {
    doc /* Dual-plane seqlock EMMU arena with disjoint Plane-A/Plane-B vectors,
         * 128-bit ghost-resonance scan, firewall quarantine after 2 rollbacks,
         * SRFI-226 capabilities, and eager POO contract sealing. */
  }
  part def EpistemicArenaComponent {
    attribute sourcePath      = "runtime/emmu-kv/epistemic-arena.ss";
    attribute quintSpec       = "dev/proofs/quint/runtime_emmu_epistemic_arena_safety_spec.qnt";
    attribute leanProof       = "dev/proofs/lean/EpistemicMicrokernelGrandLoopSafety.lean";
    attribute ghostMaxHamming = 128;
  }
}
