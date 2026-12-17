// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeThinkTrapGovernorSafety {
  requirement def RuntimeThinkTrapGovernorSafetyReq {
    doc /* Runtime think-trap governor enforces bounded telemetry slots [0, 8],
           six-guard Marlin causal-bypass receipt verification, triple-barrier
           convergence gating, and eager multicore prototype materialization. */
  }
  part def RuntimeThinkTrapGovernor {
    attribute sourceModule = "runtime/continuation/features/think-trap/governor.ss";
    attribute quintSpec = "dev/proofs/quint/runtime_think_trap_governor_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/StrictGateUpFusion.lean";
    attribute slotCount = 9;
  }
}
