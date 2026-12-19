// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuKvArenaRuntimeSafety {
  requirement def ArenaRuntimeBoundsAndDfaGuardSafety {
    doc /* runtime/emmu-kv/emmu-arena-runtime.ss enforces block-compiled
         * fail-closed arena dimension bounds, non-negative Byte-DFA query and
         * step guards, pre-interned capability IDs, and sealed substrate ops. */
  }

  part def EmmuArenaRuntimeFacade {
    attribute sourcePath : String = "runtime/emmu-kv/emmu-arena-runtime.ss";
    attribute leanProof  : String = "dev/proofs/lean/VocabHeadStreamingAndNormFusedSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/runtime_emmu_kv_arena_runtime_safety_spec.qnt";
  }
}
