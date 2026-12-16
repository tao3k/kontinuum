// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ControlOpsPromptAndBarrierSafety {
  private import ScalarValues::*;

  requirement def PromptTokenValidationReq {
    doc /* call-with-control-prompt, abort-to-control-prompt, shift-to-control-prompt, and shift-one-shot-to-control-prompt reject malformed tokens. */
  }

  requirement def UnbypassableCommitBarrierShiftFenceReq {
    doc /* Direct shift and one-shot shift across an active with-commit-barrier fail closed with typed commit-barrier-error while inner prompts succeed. */
  }

  requirement def CleanupBracketingAndDepthRestoreReq {
    doc /* with-cleanup preserves multi-shot transparency, with-cleanup-fast runs exact-once, and barrier depth restores on exit. */
  }

  part def ControlOpsModule {
    attribute sourcePath : String = "std/ops/control-ops.ss";
    attribute runtimeKind : String = "native-control";
  }
}
