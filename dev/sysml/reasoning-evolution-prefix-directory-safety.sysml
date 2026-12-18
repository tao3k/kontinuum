// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningEvolutionPrefixDirectorySafety {
  requirement def PrefixDirectoryReq {
    doc /* Two-tier local+bridge prefix directory with zero-alloc lookup scan,
         * strict per-tenant isolation, quarantine & defederated-sovereign 0-byte
         * containment, bounded stale eviction, and eager Domain 11 POO sealing. */
  }
  part def PrefixDirectoryComponent {
    attribute sourcePath = "reasoning/evolution/prefix-directory.ss";
    attribute quintSpec  = "dev/proofs/quint/reasoning_evolution_prefix_directory_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/JudgedDagMergeAndHysteresisEffectSafety.lean";
    attribute fanoutCap = 8;
  }
}
