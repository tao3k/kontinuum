// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package SiliconCrucibleHelpersAndCapOpSafety {
  part def SiliconCrucibleHelperContract {
    attribute sourceModule = "kernel/tile-crucible/silicon-crucible-helpers.ss";
    attribute quintSpec = "dev/proofs/quint/silicon_crucible_helpers_and_cap_op_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/ActiveWeightProbe.lean";
    attribute q4BlockCols = 32;
    attribute capOpWords = 32;
    attribute capOpMaxBufs = 12;
    attribute capOpMaxImms = 10;
  }

  requirement def CrucibleNanParityAndCapOpBoundsReq {
    doc /* Silicon crucible helpers must prevent xorshift32 zero-state return, enforce 32-aligned Q4_0 seeding, propagate IEEE-754 NaN in max-abs-diff parity, and bound 32-word cap-op buffer/immediate frames. */
  }
}
