// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdSemanticJudgeSafety {
  requirement def StdSemanticJudgeSafetyReq {
    doc /* Std.Testing decoupled semantic judge enforces eager multicore prototype
           materialization, O(1) protocol and assertion-kind LUTs, paired-swap position
           debiasing, and fail-closed config and threshold bounds validation. */
  }
  part def SemanticJudge {
    attribute sourceModule = "std/testing/semantic-judge.ss";
    attribute quintSpec = "dev/proofs/quint/std_semantic_judge_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/Q2tMmapAndPreludeCore0Skip.lean";
    attribute protocolCount = 3;
  }
}
