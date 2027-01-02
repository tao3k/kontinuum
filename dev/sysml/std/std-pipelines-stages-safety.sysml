// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdPipelinesStagesSafety {
  requirement def StdPipelinesStagesSafetyReq {
    doc /* Std.Pipelines stage composition enforces eager multicore prototype
           materialization, O(1) outcome-status and clause-grammar LUTs, SRFI-226
           short-circuiting, and fail-closed stage/regime/sink validation. */
  }
  part def StdPipelinesStages {
    attribute sourceModule = "std/pipelines/stages.ss";
    attribute quintSpec = "dev/proofs/quint/std_pipelines_stages_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/EmmuVptMegawaveSafety.lean";
    attribute statusCount = 3;
  }
}
