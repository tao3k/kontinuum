// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeContinuationControlSyncGovernorSafety {
  requirement def ControlSyncGovernorReq {
    doc /* Lock-free CAS monotonic epoch max, lossless IOR mask, wait-free bounded
         * COW cache, lstat no-follow S-exp I/O, zero raw mutexes, and eager sealing. */
  }
  part def ControlSyncGovernorComponent {
    attribute sourcePath = "runtime/continuation/control-sync-governor.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_continuation_control_sync_governor_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/TailResumptiveWaveConvergenceSafety.lean";
    attribute cowCap     = 4;
  }
}
