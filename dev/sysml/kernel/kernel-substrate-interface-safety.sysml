// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KernelSubstrateInterfaceSafety {
  requirement def KernelSubstrateInterfaceSealSafety {
    doc /* Kernel.Substrate top-level POO domain declaration enforces eager multicore
           materialization of nested prototypes, exact 39-export / 6-tag O(1) immutable
           LUTs, and fail-closed unknown export/tag rejection. */
  }
  part def KernelSubstrateInterface {
    attribute sourceModule = "kernel/substrate/interface.ss";
    attribute quintSpec = "dev/proofs/quint/kernel_substrate_interface_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/SingleHostAdaptiveSubwakeAndStagingSafety.lean";
    attribute exportCount = 39;
  }
}
